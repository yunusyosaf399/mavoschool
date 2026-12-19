#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <filesystem>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  const auto args = GetCommandLineArguments();
  if (args.size() == 1 && args.front() == "--pdf-render-smoke-test") {
    return SchoolPdfRendererSmokeTest();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // Resolve the complete data bundle relative to the executable, not the
  // working directory of a shortcut, terminal, installer or launcher.
  wchar_t executable[32768] = {};
  const DWORD length = GetModuleFileNameW(nullptr, executable, 32768);
  if (length == 0 || length >= 32768) {
    MessageBoxW(nullptr, L"Cannot locate the school application bundle.",
                L"Suffah High School", MB_OK | MB_ICONERROR);
    CoUninitialize();
    return EXIT_FAILURE;
  }
  const auto data = std::filesystem::path(executable).parent_path() / L"data";
  std::error_code ec;
  if (!std::filesystem::exists(data / L"icudtl.dat", ec) ||
      !std::filesystem::exists(data / L"flutter_assets", ec)) {
    MessageBoxW(nullptr, L"Application files are missing. Extract the entire Windows release ZIP and run the EXE from the extracted folder.",
                L"Suffah High School", MB_OK | MB_ICONERROR);
    CoUninitialize();
    return EXIT_FAILURE;
  }
  flutter::DartProject project(data.wstring());

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  const bool startup_smoke = args.size() == 1 && args.front() == "--startup-smoke-test";
  FlutterWindow window(project, startup_smoke);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Suffah High School", origin, size)) {
    if (!startup_smoke) MessageBoxW(nullptr, L"The Windows Flutter engine could not initialize. Reinstall the complete release or check graphics drivers.", L"Suffah High School", MB_OK | MB_ICONERROR);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg{};
  BOOL status;
  while ((status = ::GetMessage(&msg, nullptr, 0, 0)) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // Dispose native plugins and Flutter before ending the COM apartment.
  window.Destroy();
  ::CoUninitialize();
  return status == -1 ? EXIT_FAILURE : static_cast<int>(msg.wParam);
}
