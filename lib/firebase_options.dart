import 'package:firebase_core/firebase_core.dart';

// Shared Firebase project configuration used by all three role-specific APKs.
// Firebase client configuration is public app metadata, not an authentication secret.
class DefaultFirebaseOptions {
  static const FirebaseOptions currentPlatform = FirebaseOptions(
    apiKey: 'AIzaSyBHz10TvPDuN4zwJkA5Q03swNEKXzmMy5M',
    appId: '1:653583196167:android:d60a1bf3c3feb1b5974aa2',
    messagingSenderId: '653583196167',
    projectId: 'great-football-apk',
    storageBucket: 'great-football-apk.firebasestorage.app',
  );
}
