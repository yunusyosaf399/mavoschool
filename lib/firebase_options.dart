// Temporary configuration for the independent MavoSchool app.
// Run flutterfire configure against a NEW project to replace this file.
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform => _notConfigured();
  static FirebaseOptions get android => _notConfigured();
  static FirebaseOptions get windows => _notConfigured();

  static Never _notConfigured() => throw StateError(
    'MavoSchool Firebase is not configured. Run flutterfire configure '
    'with a separate MavoSchool Firebase project.',
  );
}
