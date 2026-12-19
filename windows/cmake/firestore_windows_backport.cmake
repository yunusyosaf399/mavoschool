# Backport FlutterFire PR #18884 (4f2b11cba67e26c441efcb34de1b047d78fbad02)
# to cloud_firestore 6.10.2, which supports Dart 3.10.
# Use a build-local copy; never edit the shared pub cache.
# Upstream BSD license: flutterfire-windows-LICENSE.txt.
function(suffah_patch_exact variable old new)
  string(FIND "${${variable}}" "${old}" position)
  if(position EQUAL -1)
    message(FATAL_ERROR "Firestore Windows backport: expected source hunk not found. Check cloud_firestore version.")
  endif()
  string(REPLACE "${old}" "${new}" patched "${${variable}}")
  set(${variable} "${patched}" PARENT_SCOPE)
endfunction()

set(firestore_original "${CMAKE_CURRENT_SOURCE_DIR}/flutter/ephemeral/.plugin_symlinks/cloud_firestore")
set(firestore_patched "${CMAKE_CURRENT_BINARY_DIR}/suffah_firestore_6_10_2")
file(STRINGS "${firestore_original}/pubspec.yaml" firestore_version REGEX "^version:")
if(NOT firestore_version STREQUAL "version: 6.10.2")
  message(FATAL_ERROR "Firestore Windows backport expects cloud_firestore 6.10.2, found ${firestore_version}.")
endif()
file(MAKE_DIRECTORY "${firestore_patched}")
configure_file("${firestore_original}/pubspec.yaml" "${firestore_patched}/pubspec.yaml" COPYONLY)
file(COPY "${firestore_original}/windows" DESTINATION "${firestore_patched}"
  PATTERN "cloud_firestore_plugin.cpp" EXCLUDE
  PATTERN "cloud_firestore_plugin.h" EXCLUDE)

file(READ "${firestore_original}/windows/cloud_firestore_plugin.cpp" source)
string(REPLACE "\r\n" "\n" source "${source}")
suffah_patch_exact(source [====[#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <condition_variable>
#include <functional>
#include <future>]====] [====[#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <functional>
#include <future>]====])
suffah_patch_exact(source [====[    stream_handlers_;
std::map<std::string, flutter::StreamHandler<flutter::EncodableValue>*>
    cloud_firestore_windows::CloudFirestorePlugin::transaction_handlers_;
std::map<std::string, std::shared_ptr<firebase::firestore::Transaction>>
    cloud_firestore_windows::CloudFirestorePlugin::transactions_;
std::map<std::string, std::unique_ptr<firebase::firestore::Firestore>>
    cloud_firestore_windows::CloudFirestorePlugin::firestoreInstances_;
]====] [====[    stream_handlers_;
std::map<std::string, flutter::StreamHandler<flutter::EncodableValue>*>
    cloud_firestore_windows::CloudFirestorePlugin::transaction_handlers_;
std::map<std::string, std::shared_ptr<CloudFirestorePlugin::TransactionEntry>>
    cloud_firestore_windows::CloudFirestorePlugin::transactions_;
std::mutex cloud_firestore_windows::CloudFirestorePlugin::transactions_mutex_;
std::map<std::string, std::unique_ptr<firebase::firestore::Firestore>>
    cloud_firestore_windows::CloudFirestorePlugin::firestoreInstances_;
]====])
suffah_patch_exact(source [====[        ->RunTransaction(
            options,
            [this](Transaction& transaction, std::string& str) -> Error {
              auto noopDeleter = [](Transaction*) {};
              std::shared_ptr<Transaction> ptr(&transaction, noopDeleter);
              CloudFirestorePlugin::transactions_[transactionId_] =
                  std::move(ptr);

              flutter::EncodableMap map;
              map.emplace("appName", firestore_->app()->name());]====] [====[        ->RunTransaction(
            options,
            [this](Transaction& transaction, std::string& str) -> Error {
              {
                auto entry =
                    std::make_shared<CloudFirestorePlugin::TransactionEntry>();
                {
                  std::lock_guard<std::mutex> entry_lock(entry->mutex);
                  entry->transaction = &transaction;
                }
                std::lock_guard<std::mutex> lock(
                    CloudFirestorePlugin::transactions_mutex_);
                CloudFirestorePlugin::transactions_[transactionId_] =
                    std::move(entry);
              }

              flutter::EncodableMap map;
              map.emplace("appName", firestore_->app()->name());]====])
suffah_patch_exact(source [====[
              InternalTransactionResult resultType;
              std::vector<InternalTransactionCommand> commands;
              switch (response_.WaitFor(std::chrono::milliseconds(timeout_),
                                        resultType, commands)) {
                case TransactionResponseStatus::kTimedOut:
                  SendErrorOnPlatformThread(events_state_, "Timeout",
                                            "Transaction timed out.",
                                            flutter::EncodableValue(), true);
                  return Error::kErrorDeadlineExceeded;
                case TransactionResponseStatus::kCancelled:
                  return Error::kErrorCancelled;
                case TransactionResponseStatus::kReceived:]====] [====[
              InternalTransactionResult resultType;
              std::vector<InternalTransactionCommand> commands;
              const TransactionResponseStatus status = response_.WaitFor(
                  std::chrono::milliseconds(timeout_), resultType, commands);
              ReleaseTransaction();

              switch (status) {
                case TransactionResponseStatus::kTimedOut:
                  reported_deadline_.store(true);
                  SendDeadlineExceeded();
                  // deadline-exceeded is retryable, so the SDK would try again.
                  return Error::kErrorOutOfRange;
                case TransactionResponseStatus::kCancelled:
                  return Error::kErrorCancelled;
                case TransactionResponseStatus::kReceived:]====])
suffah_patch_exact(source [====[              return Error::kErrorOk;
            })
        .OnCompletion([this](const Future<void>& completed_future) {
          flutter::EncodableMap result;
          if (completed_future.error() == firebase::firestore::kErrorOk) {
            result.insert(std::make_pair(flutter::EncodableValue("complete"),]====] [====[              return Error::kErrorOk;
            })
        .OnCompletion([this](const Future<void>& completed_future) {
          if (reported_deadline_.load()) {
            EndStreamOnPlatformThread(events_state_);
            return;
          }
          flutter::EncodableMap result;
          if (completed_future.error() == firebase::firestore::kErrorOk) {
            result.insert(std::make_pair(flutter::EncodableValue("complete"),]====])
suffah_patch_exact(source [====[  }

 private:
  Firestore* firestore_;
  long timeout_;
  int maxAttempts_;
  std::string transactionId_;
  TransactionResponse response_;
  std::shared_ptr<EventSinkState> events_state_;
};

void CloudFirestorePlugin::TransactionCreate(]====] [====[  }

 private:
  void ReleaseTransaction() {
    std::shared_ptr<CloudFirestorePlugin::TransactionEntry> entry;
    {
      std::lock_guard<std::mutex> lock(
          CloudFirestorePlugin::transactions_mutex_);
      const auto it = CloudFirestorePlugin::transactions_.find(transactionId_);
      if (it == CloudFirestorePlugin::transactions_.end()) {
        return;
      }
      entry = it->second;
      CloudFirestorePlugin::transactions_.erase(it);
    }
    if (entry) {
      std::lock_guard<std::mutex> lock(entry->mutex);
      entry->transaction = nullptr;
    }
  }

  void SendDeadlineExceeded() {
    EncodableMap error;
    error[EncodableValue("code")] = EncodableValue("deadline-exceeded");
    error[EncodableValue("message")] = EncodableValue("Transaction timed out.");
    EncodableMap result;
    result[EncodableValue("error")] = EncodableValue(error);
    SendSuccessOnPlatformThread(events_state_, flutter::EncodableValue(result));
  }

  Firestore* firestore_;
  long timeout_;
  int maxAttempts_;
  std::string transactionId_;
  TransactionResponse response_;
  std::shared_ptr<EventSinkState> events_state_;
  std::atomic<bool> reported_deadline_{false};
};

void CloudFirestorePlugin::TransactionCreate(]====])
suffah_patch_exact(source [====[  Firestore* firestore = GetFirestoreFromPigeon(app);
  DocumentReference reference = firestore->Document(path);

  std::shared_ptr<Transaction> transaction = transactions_[transaction_id];
  Error error_code;
  std::string error_message;

  // Call the Get function
  DocumentSnapshot snapshot =
      transaction->Get(reference, &error_code, &error_message);

  if (error_code != Error::kErrorOk) {]====] [====[  Firestore* firestore = GetFirestoreFromPigeon(app);
  DocumentReference reference = firestore->Document(path);

  Error error_code = Error::kErrorOk;
  std::string error_message;
  DocumentSnapshot snapshot;
  bool missing = false;
  std::shared_ptr<TransactionEntry> entry;
  {
    std::lock_guard<std::mutex> lock(transactions_mutex_);
    const auto it = transactions_.find(transaction_id);
    if (it != transactions_.end()) {
      entry = it->second;
    }
  }
  if (!entry) {
    missing = true;
  } else {
    // The update callback nulls the pointer under this mutex before it
    // returns, and the SDK destroys the transaction on that return.
    std::lock_guard<std::mutex> lock(entry->mutex);
    if (entry->transaction == nullptr) {
      missing = true;
    } else {
      snapshot =
          entry->transaction->Get(reference, &error_code, &error_message);
    }
  }
  if (missing) {
    result(FlutterError(
        "missing-transaction",
        "An error occurred while getting the native transaction. It could "
        "be caused by a timeout in a preceding transaction operation."));
    return;
  }

  if (error_code != Error::kErrorOk) {]====])
set(destination "${firestore_patched}/windows/cloud_firestore_plugin.cpp")
set(existing "")
if(EXISTS "${destination}")
  file(READ "${destination}" existing)
endif()
if(NOT existing STREQUAL source)
  file(WRITE "${destination}" "${source}")
endif()

file(READ "${firestore_original}/windows/cloud_firestore_plugin.h" source)
string(REPLACE "\r\n" "\n" source "${source}")
suffah_patch_exact(source [====[  static std::map<std::string, std::unique_ptr<flutter::StreamHandler<>>>
      stream_handlers_;
  static std::map<std::string, flutter::StreamHandler<>*> transaction_handlers_;
  static std::map<std::string,
                  std::shared_ptr<firebase::firestore::Transaction>>
      transactions_;
  static std::map<std::string, std::unique_ptr<firebase::firestore::Firestore>>
      firestoreInstances_;
};]====] [====[  static std::map<std::string, std::unique_ptr<flutter::StreamHandler<>>>
      stream_handlers_;
  static std::map<std::string, flutter::StreamHandler<>*> transaction_handlers_;
  // `mutex` guards `transaction`. `transactions_mutex_` only guards the map.
  struct TransactionEntry {
    firebase::firestore::Transaction* transaction = nullptr;
    std::mutex mutex;
  };
  static std::map<std::string, std::shared_ptr<TransactionEntry>> transactions_;
  static std::mutex transactions_mutex_;
  static std::map<std::string, std::unique_ptr<firebase::firestore::Firestore>>
      firestoreInstances_;
};]====])
set(destination "${firestore_patched}/windows/cloud_firestore_plugin.h")
set(existing "")
if(EXISTS "${destination}")
  file(READ "${destination}" existing)
endif()
if(NOT existing STREQUAL source)
  file(WRITE "${destination}" "${source}")
endif()

# Preserve the generated plugin lists, replacing only the source directory
# used for cloud_firestore. Other Flutter and FFI plugins remain untouched.
set(generated_plugins "${CMAKE_CURRENT_SOURCE_DIR}/flutter/generated_plugins.cmake")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${generated_plugins}")
file(READ "${generated_plugins}" plugin_rules)
set(original_line [=[add_subdirectory(flutter/ephemeral/.plugin_symlinks/${plugin}/windows plugins/${plugin})]=])
set(replacement [=[if(plugin STREQUAL "cloud_firestore")
    add_subdirectory("${firestore_patched}/windows" plugins/${plugin})
  else()
    add_subdirectory(flutter/ephemeral/.plugin_symlinks/${plugin}/windows plugins/${plugin})
  endif()]=])
suffah_patch_exact(plugin_rules "${original_line}" "${replacement}")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/suffah_generated_plugins.cmake" "${plugin_rules}")
message(STATUS "Suffah: applying FlutterFire Windows transaction-lifetime fix #18884 (6.10.2)")
include("${CMAKE_CURRENT_BINARY_DIR}/suffah_generated_plugins.cmake")
