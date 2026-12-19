#ifndef RUNNER_SCHOOL_PDF_RENDERER_H_
#define RUNNER_SCHOOL_PDF_RENDERER_H_
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>
#include <memory>

// Windows Runtime PDF rasterization. Workers never touch the Flutter messenger;
// start/poll are handled by the platform thread, including all result delivery.
class SchoolPdfRenderer {
 public:
  explicit SchoolPdfRenderer(flutter::BinaryMessenger* messenger);
  ~SchoolPdfRenderer();
 private:
  struct Job;
  std::shared_ptr<Job> job_;
  int next_id_ = 0;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
};
int SchoolPdfRendererSmokeTest();
#endif
