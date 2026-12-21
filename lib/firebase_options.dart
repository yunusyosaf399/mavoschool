// MavoSchool client configuration supplied through --dart-define.
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;

class DefaultFirebaseOptions {
  static const _project = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const _sender = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
  static const _bucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) throw UnsupportedError('Web is not configured.');
    switch (defaultTargetPlatform) {
      case TargetPlatform.android: return android;
      case TargetPlatform.windows: return windows;
      default: throw UnsupportedError('Firebase platform is not configured.');
    }
  }
  static FirebaseOptions get android => _options(
    const String.fromEnvironment('FIREBASE_ANDROID_API_KEY'),
    const String.fromEnvironment('FIREBASE_ANDROID_APP_ID'),
  );
  static FirebaseOptions get windows => _options(
    const String.fromEnvironment('FIREBASE_WINDOWS_API_KEY'),
    const String.fromEnvironment('FIREBASE_WINDOWS_APP_ID'),
    authDomain: const String.fromEnvironment('FIREBASE_AUTH_DOMAIN'),
  );
  static FirebaseOptions _options(String key, String appId, {String? authDomain}) {
    if (_project != 'mavoschool-c37c3' || _sender.isEmpty ||
        key.isEmpty || !appId.startsWith('1:$_sender:')) {
      throw StateError('Missing or invalid MavoSchool Firebase build configuration.');
    }
    return FirebaseOptions(apiKey: key, appId: appId,
      messagingSenderId: _sender, projectId: _project,
      storageBucket: _bucket.isEmpty ? null : _bucket, authDomain: authDomain);
  }
}
