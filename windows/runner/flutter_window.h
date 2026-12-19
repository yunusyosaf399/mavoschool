#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>

#include "win32_window.h"
#include "school_printer.h"
#include "school_pdf_renderer.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project, bool startup_smoke = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> call_audio_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> school_cache_channel_;
  std::unique_ptr<SchoolPrinter> school_printer_;
  std::unique_ptr<SchoolPdfRenderer> pdf_renderer_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> startup_channel_;
  bool startup_smoke_ = false;
  bool dart_ui_ready_ = false;
  bool native_frame_ready_ = false;
  unsigned startup_ticks_ = 0;
  void FinishStartupFrame();
  bool startup_finished_ = false;
  bool shutting_down_ = false;
  bool mci_ringtone_open_ = false;
  void StopCallRing();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
