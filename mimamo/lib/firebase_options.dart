/// Firebase 設定ファイル。
///
/// `flutterfire configure` で生成される `firebase_options.dart` のスタブ。
/// 実際にFirebaseプロジェクトへ接続する際は以下を実行して上書きすること:
///   flutterfire configure
///
/// ⚠️ このファイルの値は開発用プレースホルダーです。
///    本番環境では必ず `flutterfire configure` で生成した値を使用すること。
library;

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

/// [DefaultFirebaseOptions] はプラットフォームごとの Firebase 設定を提供する。
///
/// 使い方:
/// ```dart
/// await Firebase.initializeApp(
///   options: DefaultFirebaseOptions.currentPlatform,
/// );
/// ```
class DefaultFirebaseOptions {
  /// 現在のプラットフォームに対応する [FirebaseOptions] を返す。
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return macos;
      case TargetPlatform.windows:
        return windows;
      case TargetPlatform.linux:
        throw UnsupportedError(
          'Linux プラットフォームは現在サポートされていません。',
        );
      default:
        throw UnsupportedError(
          '未知のプラットフォームです: $defaultTargetPlatform',
        );
    }
  }

  // ---------------------------------------------------------------------------
  // ⚠️ 以下の値は `flutterfire configure` 実行後に自動的に上書きされます。
  //    Firebase Console でプロジェクトを作成し、
  //    `flutterfire configure` を実行してこのファイルを再生成してください。
  // ---------------------------------------------------------------------------

  /// Android 用 Firebase 設定。

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyAkRo_Z2GPbSxjDaY47ibUfMlP2g4qHSek',
    appId: '1:663785984198:android:f471c556851fda72a307c7',
    messagingSenderId: '663785984198',
    projectId: 'mimamo-app-20261102',
    storageBucket: 'mimamo-app-20261102.firebasestorage.app',
  );
  /// iOS 用 Firebase 設定。

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyDqLKpNvfX6BAqkv_gXcF9Pp4RFMiN7kH0',
    appId: '1:663785984198:ios:1c844a4e160c097ca307c7',
    messagingSenderId: '663785984198',
    projectId: 'mimamo-app-20261102',
    storageBucket: 'mimamo-app-20261102.firebasestorage.app',
    iosBundleId: 'com.example.mimamo',
  );
  /// macOS 用 Firebase 設定。
  static const FirebaseOptions macos = FirebaseOptions(
    apiKey: 'REPLACE_WITH_MACOS_API_KEY',
    appId: 'REPLACE_WITH_MACOS_APP_ID',
    messagingSenderId: 'REPLACE_WITH_MESSAGING_SENDER_ID',
    projectId: 'REPLACE_WITH_PROJECT_ID',
    storageBucket: 'REPLACE_WITH_STORAGE_BUCKET',
    iosBundleId: 'com.example.mimamo',
  );

  /// Web 用 Firebase 設定。

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyDCtf6BulDYgru6w4MiqmCtg_rr5PzhwOg',
    appId: '1:663785984198:web:476e30810d8417f2a307c7',
    messagingSenderId: '663785984198',
    projectId: 'mimamo-app-20261102',
    authDomain: 'mimamo-app-20261102.firebaseapp.com',
    storageBucket: 'mimamo-app-20261102.firebasestorage.app',
  );
  /// Windows 用 Firebase 設定。
  static const FirebaseOptions windows = FirebaseOptions(
    apiKey: 'REPLACE_WITH_WINDOWS_API_KEY',
    appId: 'REPLACE_WITH_WINDOWS_APP_ID',
    messagingSenderId: 'REPLACE_WITH_MESSAGING_SENDER_ID',
    projectId: 'REPLACE_WITH_PROJECT_ID',
    storageBucket: 'REPLACE_WITH_STORAGE_BUCKET',
  );
}
