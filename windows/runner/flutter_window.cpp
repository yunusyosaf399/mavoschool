#include "flutter_window.h"

#include <optional>
#include <filesystem>
#include <fstream>
#include <mmsystem.h>
#include <flutter/standard_method_codec.h>
#include <string>
#include <vector>
#include <wincrypt.h>
#pragma comment(lib, "Crypt32.lib")

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr UINT kStartupFrame = WM_APP + 41;
constexpr UINT_PTR kStartupTimer = 41;
constexpr UINT_PTR kSmokeCloseTimer = 42;

// Fixed technical stage names only; never log credentials or school data.
void StartupTrace(const char* stage, bool reset = false) noexcept {
  try {
    wchar_t root[32768] = {};
    const DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", root, 32768);
    if (length == 0 || length >= 32768) return;
    const auto folder = std::filesystem::path(root) / L"SuffahHighSchool";
    std::error_code ec;
    std::filesystem::create_directories(folder, ec);
    if (ec) return;
    std::ofstream stream(folder / L"startup.log",
        reset ? std::ios::out | std::ios::trunc : std::ios::out | std::ios::app);
    SYSTEMTIME now{};
    GetLocalTime(&now);
    stream << now.wHour << ':' << now.wMinute << ':' << now.wSecond
           << " " << stage << '\n';
  } catch (...) {
    // Diagnostics must never block the startup path.
  }
}
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool startup_smoke)
    : project_(project), startup_smoke_(startup_smoke) {}

FlutterWindow::~FlutterWindow() { Destroy(); }

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // Create() calls virtual Destroy() before constructing the new window.
  // Reset the teardown guard for this new engine instance.
  shutting_down_ = false;
  startup_finished_ = false;
  dart_ui_ready_ = false;
  native_frame_ready_ = false;
  startup_ticks_ = 0;
  StartupTrace("native: creating Flutter engine", true);
  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  StartupTrace("native: engine and view created");
  StartupTrace("native: registering plugins");
  RegisterPlugins(flutter_controller_->engine());
  StartupTrace("native: plugins registered");
  StartupTrace("native: registering school channels");
  school_printer_ = std::make_unique<SchoolPrinter>(flutter_controller_->engine()->messenger());
  pdf_renderer_ = std::make_unique<SchoolPdfRenderer>(flutter_controller_->engine()->messenger());
  call_audio_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "suffah/call_audio",
      &flutter::StandardMethodCodec::GetInstance());
  call_audio_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() == "stopRing") {
          StopCallRing();
          result->Success();
          return;
        }
        if (call.method_name() == "repeatRing") {
          if (mci_ringtone_open_) {
            wchar_t mode[32] = {};
            if (mciSendStringW(L"status suffah_ring mode", mode, 32, nullptr) == 0 &&
                std::wstring(mode) == L"stopped") {
              mciSendStringW(L"play suffah_ring from 0", nullptr, 0, nullptr);
            }
          }
          result->Success();
          return;
        }
        if (call.method_name() != "ringFile") {
          result->NotImplemented();
          return;
        }
        StopCallRing();
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        if (!args) { result->Success(flutter::EncodableValue(false)); return; }
        const auto it = args->find(flutter::EncodableValue("path"));
        const auto* path = it == args->end() ? nullptr : std::get_if<std::string>(&it->second);
        if (!path || path->empty() || path->size() > 4096) {
          result->Success(flutter::EncodableValue(false)); return;
        }
        const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path->data(),
            static_cast<int>(path->size()), nullptr, 0);
        if (count <= 0) { result->Success(flutter::EncodableValue(false)); return; }
        std::wstring file(count, L'\0');
        MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path->data(),
            static_cast<int>(path->size()), file.data(), count);
        if (file.find(L'"') != std::wstring::npos || file.find(L'\0') != std::wstring::npos) {
          result->Success(flutter::EncodableValue(false)); return;
        }
        if (file.size() >= 4 && _wcsicmp(file.c_str() + file.size() - 4, L".wav") == 0) {
          result->Success(flutter::EncodableValue(
            PlaySoundW(file.c_str(), nullptr, SND_FILENAME | SND_ASYNC | SND_LOOP | SND_NODEFAULT) != FALSE));
          return;
        }
        // Windows codecs determine which compressed ringtone formats work.
        const auto command = L"open \"" + file + L"\" alias suffah_ring";
        if (mciSendStringW(command.c_str(), nullptr, 0, nullptr) == 0) {
          mci_ringtone_open_ = true;
          if (mciSendStringW(L"play suffah_ring from 0", nullptr, 0, nullptr) == 0) {
            result->Success(flutter::EncodableValue(true)); return;
          }
          StopCallRing();
        }
        result->Success(flutter::EncodableValue(false));
      });
  // Protect general school snapshots under the current Windows user account.
  // Never write plaintext to disk or use machine-wide DPAPI encryption.
  school_cache_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "suffah/school_cache_crypto",
      &flutter::StandardMethodCodec::GetInstance());
  school_cache_channel_->SetMethodCallHandler(
      [](const auto& call, auto result) {
        const bool encrypt = call.method_name() == "protect";
        if (!encrypt && call.method_name() != "unprotect") {
          result->NotImplemented(); return;
        }
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        if (!args) { result->Error("cache", "Invalid cache arguments"); return; }
        const auto bytes_it = args->find(flutter::EncodableValue("bytes"));
        const auto context_it = args->find(flutter::EncodableValue("context"));
        const auto* bytes = bytes_it == args->end() ? nullptr :
            std::get_if<std::vector<uint8_t>>(&bytes_it->second);
        const auto* context = context_it == args->end() ? nullptr :
            std::get_if<std::string>(&context_it->second);
        if (!bytes || bytes->empty() || bytes->size() > 5 * 1024 * 1024 ||
            !context || context->empty() || context->size() > 512) {
          result->Error("cache", "Invalid cache size or scope"); return;
        }
        DATA_BLOB input{static_cast<DWORD>(bytes->size()),
            const_cast<BYTE*>(bytes->data())};
        DATA_BLOB entropy{static_cast<DWORD>(context->size()),
            reinterpret_cast<BYTE*>(const_cast<char*>(context->data()))};
        DATA_BLOB output{};
        const BOOL ok = encrypt
            ? CryptProtectData(&input, L"Suffah school downloads", &entropy,
                nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &output)
            : CryptUnprotectData(&input, nullptr, &entropy,
                nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &output);
        if (!ok) {
          result->Error("cache", "Windows cache encryption unavailable"); return;
        }
        std::vector<uint8_t> value(output.pbData, output.pbData + output.cbData);
        SecureZeroMemory(output.pbData, output.cbData);
        LocalFree(output.pbData);
        result->Success(flutter::EncodableValue(std::move(value)));
      });
  startup_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "suffah/startup",
      &flutter::StandardMethodCodec::GetInstance());
  startup_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "uiReady") {
      dart_ui_ready_ = true;
      StartupTrace("dart: first UI build acknowledged");
      result->Success();
      FinishStartupFrame();
    } else if (call.method_name() == "phase") {
      const auto* phase = std::get_if<std::string>(call.arguments());
      if (phase && (*phase == "firebase" || *phase == "preferences" ||
          *phase == "theme" || *phase == "ready" || *phase == "failed")) {
        StartupTrace(phase->c_str());
      }
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
  // Keep Flutter as the sole child of the host. Extra native overlay
  // windows and nested resize dispatch must not compete with its surface.
  const HWND child = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(child);
  StartupTrace("native: Flutter child attached");
  const HWND host = GetHandle();
  flutter_controller_->engine()->SetNextFrameCallback([host]() {
    PostMessageW(host, kStartupFrame, 0, 0);
  });
  SetWindowTextW(host, L"Suffah High School - Starting...");
  SetTimer(host, kStartupTimer, 1000, nullptr);
  Show();
  ShowWindow(child, SW_SHOW);
  flutter_controller_->ForceRedraw();
  StartupTrace("native: window and child shown");
  return true;
}

void FlutterWindow::FinishStartupFrame() {
  if (startup_finished_ || shutting_down_ || !native_frame_ready_ || !dart_ui_ready_) return;
  startup_finished_ = true;
  KillTimer(GetHandle(), kStartupTimer);
  SetWindowTextW(GetHandle(), L"Suffah High School");
  StartupTrace("native: Flutter frame and Dart UI ready");
  // Never destroy the engine from inside a Flutter platform-channel
  // callback. Let the callback return and close on a later native timer.
  if (startup_smoke_) SetTimer(GetHandle(), kSmokeCloseTimer, 1000, nullptr);
}

void FlutterWindow::StopCallRing() {
  PlaySoundW(nullptr, nullptr, 0);
  if (mci_ringtone_open_) {
    mciSendStringW(L"stop suffah_ring", nullptr, 0, nullptr);
    mciSendStringW(L"close suffah_ring", nullptr, 0, nullptr);
    mci_ringtone_open_ = false;
  }
}

void FlutterWindow::OnDestroy() {
  if (shutting_down_ || !flutter_controller_) return;
  shutting_down_ = true;
  if (GetHandle()) {
    KillTimer(GetHandle(), kStartupTimer);
    KillTimer(GetHandle(), kSmokeCloseTimer);
  }
  SetChildContent(nullptr);
  StartupTrace("native: destroying school channels");
  startup_channel_.reset();
  StopCallRing();
  call_audio_channel_.reset();
  school_cache_channel_.reset();
  pdf_renderer_.reset();
  school_printer_.reset();
  if (flutter_controller_) {
    StartupTrace("native: destroying Flutter controller");
    // Move out before destruction so reentrant Win32 messages never call
    // HandleTopLevelWindowProc on a partially destroyed controller.
    auto controller = std::move(flutter_controller_);
    controller.reset();
  }
  StartupTrace("native: controller destroyed");
  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kStartupFrame) {
    native_frame_ready_ = true;
    StartupTrace("native: first Flutter frame received");
    FinishStartupFrame();
    return 0;
  }
  if (message == WM_TIMER && wparam == kSmokeCloseTimer) {
    KillTimer(hwnd, kSmokeCloseTimer);
    StartupTrace("native: startup smoke verified; closing normally");
    PostMessageW(hwnd, WM_CLOSE, 0, 0);
    return 0;
  }
  if (message == WM_TIMER && wparam == kStartupTimer) {
    ++startup_ticks_;
    if (startup_ticks_ >= 30) {
      StartupTrace(dart_ui_ready_ ? "timeout: native renderer" : "timeout: Dart UI not acknowledged");
      SetWindowTextW(hwnd, dart_ui_ready_
        ? L"Suffah High School - Rendering timeout (see startup.log)"
        : L"Suffah High School - Dart startup timeout (see startup.log)");
      KillTimer(hwnd, kStartupTimer);
      if (startup_smoke_) PostQuitMessage(2);
    }
    return 0;
  }
  if (message == WM_CLOSE) {
    Destroy();
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_ && !shutting_down_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
