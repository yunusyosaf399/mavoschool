#include "school_printer.h"
#include <winspool.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cwctype>
#include <string>
#include <vector>
namespace {
using flutter::EncodableValue;
using flutter::EncodableMap;
using flutter::EncodableList;
template <typename T>
const T* Arg(const EncodableMap* args, const char* name) {
  if (!args) return nullptr;
  auto it = args->find(EncodableValue(name));
  return it == args->end() ? nullptr : std::get_if<T>(&it->second);
}
std::wstring Wide(const std::string& text) {
  if (text.empty() || text.size() > 4096) return {};
  int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
                             static_cast<int>(text.size()), nullptr, 0);
  if (n <= 0) return {};
  std::wstring out(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
                     static_cast<int>(text.size()), out.data(), n);
  return out;
}
std::string Utf8(const wchar_t* text) {
  if (!text || !*text) return {};
  const int n = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (n <= 1) return {};
  std::string out(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, out.data(), n, nullptr, nullptr);
  out.pop_back();
  return out;
}
bool FilePort(const wchar_t* port) {
  std::wstring p = port ? port : L"";
  for (auto& ch : p) ch = static_cast<wchar_t>(std::towupper(ch));
  return p.find(L"FILE:") != std::wstring::npos ||
         p.find(L"PORTPROMPT:") != std::wstring::npos;
}
EncodableList Printers() {
  DWORD needed = 0, count = 0;
  const DWORD flags = PRINTER_ENUM_LOCAL | PRINTER_ENUM_CONNECTIONS;
  // Level 4 uses cached printer names and avoids contacting every remote driver.
  EnumPrintersW(flags, nullptr, 4, nullptr, 0, &needed, &count);
  if (!needed) return {};
  std::vector<BYTE> buffer(needed);
  if (!EnumPrintersW(flags, nullptr, 4, buffer.data(), needed, &needed, &count)) return {};
  DWORD default_size = 0;
  GetDefaultPrinterW(nullptr, &default_size);
  std::vector<wchar_t> default_name(default_size ? default_size : 1, L'\0');
  if (default_size) GetDefaultPrinterW(default_name.data(), &default_size);
  auto* printers = reinterpret_cast<PRINTER_INFO_4W*>(buffer.data());
  EncodableList list;
  for (DWORD i = 0; i < count; ++i) {
    const auto& p = printers[i];
    if (!p.pPrinterName) continue;
    std::wstring label(p.pPrinterName);
    for (auto& ch : label) ch = static_cast<wchar_t>(std::towupper(ch));
    if (label.find(L"PRINT TO PDF") != std::wstring::npos ||
        label.find(L"XPS DOCUMENT WRITER") != std::wstring::npos ||
        label.find(L"ONENOTE") != std::wstring::npos || label == L"FAX") continue;
    list.emplace_back(EncodableMap{
      {EncodableValue("name"), EncodableValue(Utf8(p.pPrinterName))},
      {EncodableValue("default"), EncodableValue(std::wstring(p.pPrinterName) == default_name.data())}
    });
  }
  return list;
}
}
SchoolPrinter::SchoolPrinter(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "suffah/print", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    Handle(call, std::move(result));
  });
}
SchoolPrinter::~SchoolPrinter() { channel_->SetMethodCallHandler(nullptr); Abort(); }
void SchoolPrinter::Abort() {
  if (dc_) { AbortDoc(dc_); DeleteDC(dc_); dc_ = nullptr; }
}
void SchoolPrinter::Handle(const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto* args = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
  const auto& method = call.method_name();
  if (method == "printers") { result->Success(EncodableValue(Printers())); return; }
  if (method == "abort") { Abort(); result->Success(); return; }
  if (method == "begin") {
    if (dc_) { result->Error("busy", "Another print job is active."); return; }
    const auto* printer = Arg<std::string>(args, "printer");
    const auto* name = Arg<std::string>(args, "name");
    const auto* id_layout = Arg<std::string>(args, "idCardLayout");
    const auto* id_flip = Arg<std::string>(args, "idCardFlip");
    id_card_job_ = id_layout && (*id_layout == "a4" || *id_layout == "individual");
    id_card_sheet_ = id_card_job_ && *id_layout == "a4";
    const short duplex = id_flip && *id_flip == "short" ? DMDUP_HORIZONTAL : DMDUP_VERTICAL;
    if (!printer || !name) { result->Error("argument", "Select a printer."); return; }
    bool found = false;
    for (const auto& item : Printers()) {
      const auto* value = Arg<std::string>(std::get_if<EncodableMap>(&item), "name");
      if (value && *value == *printer) { found = true; break; }
    }
    if (!found) { result->Error("printer", "Printer unavailable or requires a file dialog."); return; }
    auto device = Wide(*printer);
    auto title = Wide(*name);
    HANDLE handle = nullptr;
    if (device.empty() || !OpenPrinterW(device.data(), &handle, nullptr)) {
      result->Error("printer", "Cannot open selected printer."); return;
    }
    // Validate only the selected queue's port at print time, not during preview.
    DWORD info_bytes = 0;
    GetPrinterW(handle, 2, nullptr, 0, &info_bytes);
    if (!info_bytes) {
      ClosePrinter(handle); result->Error("printer", "Cannot read selected printer details."); return;
    }
    std::vector<BYTE> printer_info(info_bytes);
    if (!GetPrinterW(handle, 2, printer_info.data(), info_bytes, &info_bytes)) {
      ClosePrinter(handle); result->Error("printer", "Cannot read selected printer details."); return;
    }
    const auto* queue = reinterpret_cast<const PRINTER_INFO_2W*>(printer_info.data());
    if (FilePort(queue->pPortName)) {
      ClosePrinter(handle); result->Error("printer", "This printer requires a file dialog. Use Save PDF instead."); return;
    }
    LONG bytes = DocumentPropertiesW(nullptr, handle, device.data(), nullptr, nullptr, 0);
    if (bytes < static_cast<LONG>(sizeof(DEVMODEW))) {
      ClosePrinter(handle); result->Error("settings", "Cannot read printer settings."); return;
    }
    std::vector<BYTE> settings(static_cast<size_t>(bytes));
    auto* mode = reinterpret_cast<DEVMODEW*>(settings.data());
    LONG rc = DocumentPropertiesW(nullptr, handle, device.data(), mode, nullptr, DM_OUT_BUFFER);
    if (rc == IDOK) {
      mode->dmFields &= ~(DM_PAPERLENGTH | DM_PAPERWIDTH);
      mode->dmFields |= DM_PAPERSIZE | DM_ORIENTATION | DM_COPIES;
      mode->dmPaperSize = DMPAPER_A4;
      const auto* landscape = Arg<bool>(args, "landscape");
      mode->dmOrientation = landscape && *landscape ? DMORIENT_LANDSCAPE : DMORIENT_PORTRAIT;
      mode->dmCopies = 1;
      if (id_card_job_) {
        if (DeviceCapabilitiesW(device.data(), queue->pPortName, DC_DUPLEX, nullptr, mode) != 1) {
          ClosePrinter(handle); result->Error("duplex", "Printer does not support automatic duplex. Save PDF and print paired sheets manually."); return;
        }
        mode->dmFields |= DM_DUPLEX | DM_SCALE;
        mode->dmDuplex = duplex;
        mode->dmScale = 100;
      }
      rc = DocumentPropertiesW(nullptr, handle, device.data(), mode, mode, DM_IN_BUFFER | DM_OUT_BUFFER);
    }
    ClosePrinter(handle);
    if (rc != IDOK) { result->Error("settings", "Printer rejected A4 settings."); return; }
    if (id_card_job_ && (!(mode->dmFields & DM_DUPLEX) || mode->dmDuplex != duplex || mode->dmPaperSize != DMPAPER_A4)) {
      result->Error("duplex", "Printer did not accept the requested duplex/A4 settings. Save PDF and use the printer's own settings."); return;
    }
    dc_ = CreateDCW(L"WINSPOOL", device.c_str(), nullptr, mode);
    if (!dc_) { result->Error("printer", "Cannot create printer job."); return; }
    DOCINFOW info{};
    info.cbSize = sizeof(info);
    info.lpszDocName = title.c_str();
    if (StartDocW(dc_, &info) <= 0) {
      DeleteDC(dc_); dc_ = nullptr;
      result->Error("spooler", "Windows could not start print job."); return;
    }
    result->Success(); return;
  }
  if (method == "page") {
    const auto* w = Arg<int32_t>(args, "width");
    const auto* h = Arg<int32_t>(args, "height");
    const auto* pw = Arg<double>(args, "pointsWidth");
    const auto* ph = Arg<double>(args, "pointsHeight");
    const auto* data = Arg<std::vector<uint8_t>>(args, "pixels");
    if (!dc_ || !w || !h || !pw || !ph || !data || *w <= 0 || *h <= 0 ||
        *w > 6000 || *h > 6000 || !std::isfinite(*pw) || !std::isfinite(*ph) ||
        *pw <= 0 || *ph <= 0 ||
        data->size() != static_cast<size_t>(*w) * static_cast<size_t>(*h) * 4) {
      Abort(); result->Error("page", "Invalid print page."); return;
    }
    const int available_w = GetDeviceCaps(dc_, HORZRES);
    const int available_h = GetDeviceCaps(dc_, VERTRES);
    const double target_w = *pw * GetDeviceCaps(dc_, LOGPIXELSX) / 72.0;
    const double target_h = *ph * GetDeviceCaps(dc_, LOGPIXELSY) / 72.0;
    if (available_w <= 0 || available_h <= 0 || target_w <= 0 || target_h <= 0) {
      Abort(); result->Error("paper", "Printer has no printable area."); return;
    }
    const double scale = id_card_job_ ? 1.0 : std::min({1.0, available_w / target_w, available_h / target_h});
    const int width = std::max(1, static_cast<int>(std::lround(target_w * scale)));
    const int height = std::max(1, static_cast<int>(std::lround(target_h * scale)));
    int left = (available_w - width) / 2, top = (available_h - height) / 2;
    if (id_card_job_) {
      const int physical_w = GetDeviceCaps(dc_, PHYSICALWIDTH), physical_h = GetDeviceCaps(dc_, PHYSICALHEIGHT);
      const int offset_x = GetDeviceCaps(dc_, PHYSICALOFFSETX), offset_y = GetDeviceCaps(dc_, PHYSICALOFFSETY);
      const double dx = GetDeviceCaps(dc_, LOGPIXELSX) / 25.4, dy = GetDeviceCaps(dc_, LOGPIXELSY) / 25.4;
      if (dx <= 0 || dy <= 0 || std::abs(physical_w / dx - 210) > 3 || std::abs(physical_h / dy - 297) > 3) {
        Abort(); result->Error("paper", "Use A4 portrait paper at actual size for ID printing."); return;
      }
      // Center on physical paper, not on asymmetric printable margins.
      left = (physical_w - width) / 2 - offset_x;
      top = (physical_h - height) / 2 - offset_y;
      const int margin_x = id_card_sheet_ ? static_cast<int>(45 * dx) : 0;
      const int margin_y = id_card_sheet_ ? static_cast<int>(14 * dy) : 0;
      if (left + margin_x < 0 || top + margin_y < 0 ||
          left + width - margin_x > available_w || top + height - margin_y > available_h) {
        Abort(); result->Error("paper", "Printable margins would clip the ID cards. Save the PDF and select a suitable printer."); return;
      }
    }
    BITMAPINFO bitmap{};
    bitmap.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bitmap.bmiHeader.biWidth = *w;
    bitmap.bmiHeader.biHeight = -*h;
    bitmap.bmiHeader.biPlanes = 1;
    bitmap.bmiHeader.biBitCount = 32;
    bitmap.bmiHeader.biCompression = BI_RGB;
    if (StartPage(dc_) <= 0) {
      Abort(); result->Error("spooler", "Cannot start print page."); return;
    }
    SetStretchBltMode(dc_, HALFTONE);
    SetBrushOrgEx(dc_, 0, 0, nullptr);
    const int rendered = StretchDIBits(dc_, left,
        top, width, height, 0, 0, *w, *h,
        data->data(), &bitmap, DIB_RGB_COLORS, SRCCOPY);
    if (rendered == 0 || rendered == static_cast<int>(GDI_ERROR) || EndPage(dc_) <= 0) {
      Abort(); result->Error("spooler", "Cannot send print page."); return;
    }
    result->Success(); return;
  }
  if (method == "finish") {
    if (!dc_) { result->Error("spooler", "No active print job."); return; }
    const int rc = EndDoc(dc_);
    if (rc <= 0) AbortDoc(dc_);
    DeleteDC(dc_); dc_ = nullptr;
    if (rc <= 0) result->Error("spooler", "Print job could not be completed.");
    else result->Success();
    return;
  }
  result->NotImplemented();
}
