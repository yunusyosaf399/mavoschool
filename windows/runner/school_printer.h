#ifndef RUNNER_SCHOOL_PRINTER_H_
#define RUNNER_SCHOOL_PRINTER_H_
#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <memory>
class SchoolPrinter {
 public:
  explicit SchoolPrinter(flutter::BinaryMessenger* messenger);
  ~SchoolPrinter();
 private:
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void Abort();
  HDC dc_ = nullptr;
  bool id_card_job_ = false;
  bool id_card_sheet_ = false;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};
#endif
