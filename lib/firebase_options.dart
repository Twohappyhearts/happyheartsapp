// Firebase app settings for Firebase.initializeApp: the same values as
// ios/Runner/GoogleService-Info.plist (what `flutterfire configure` generates).
// These identify the app to Firebase; they are not secrets (the server key is the
// service account, kept only in the Edge Function secret FIREBASE_SERVICE_ACCOUNT).
//
// Android is not set up yet: add the Android app in the Firebase console (after
// changing applicationId from com.example.happyhearts) and add its options here.

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) return ios;
    throw UnsupportedError(
      'Firebase is not configured for this platform ($defaultTargetPlatform).',
    );
  }

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyBi8iyRZmZM9gNsEb_5g0bH-OIdklO9r5Q',
    appId: '1:347306748847:ios:3bc523cbdac5f2fa59dd5a',
    messagingSenderId: '347306748847',
    projectId: 'happy-heart-4f7a2',
    storageBucket: 'happy-heart-4f7a2.firebasestorage.app',
    iosBundleId: 'edu.uci.happyhearts',
  );
}
