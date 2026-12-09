/// アプリ全体のRiverpod Providerを定義する。
///
/// 全サービス・リポジトリのProviderをここで定義し、
/// アプリエントリポイントから正しく初期化されるようにする。
///
/// 参照要件: Requirements 1.1, 8.1
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../repositories/local_cache_repository.dart';
import '../services/activity_monitor_service.dart';
import '../services/auth_service.dart';
import '../services/notification_service.dart';
import '../services/pairing_service.dart';
import '../services/region_service.dart';

// ---------------------------------------------------------------------------
// Firebase インスタンス
// ---------------------------------------------------------------------------

final firestoreProvider = Provider<FirebaseFirestore>((_) => FirebaseFirestore.instance);
final firebaseAuthProvider = Provider<FirebaseAuth>((_) => FirebaseAuth.instance);
final firebaseMessagingProvider = Provider<FirebaseMessaging>((_) => FirebaseMessaging.instance);

// ---------------------------------------------------------------------------
// サービス Providers
// ---------------------------------------------------------------------------

final authServiceProvider = Provider<AuthService>((ref) => AuthService(
      auth: ref.read(firebaseAuthProvider),
      firestore: ref.read(firestoreProvider),
    ));

final pairingServiceProvider = Provider<PairingService>((ref) => PairingService(
      firestore: ref.read(firestoreProvider),
    ));

final regionServiceProvider = Provider<RegionService>((ref) => RegionService(
      firestore: ref.read(firestoreProvider),
    ));

final activityMonitorProvider = Provider<ActivityMonitorService>((ref) =>
    ActivityMonitorServiceImpl(
      firestore: ref.read(firestoreProvider),
      localCache: ref.read(localCacheProvider),
    ));

// ---------------------------------------------------------------------------
// NotificationService Provider
// ---------------------------------------------------------------------------

final notificationServiceProvider =
    Provider<NotificationServiceImpl>((ref) => NotificationServiceImpl(
          messaging: ref.read(firebaseMessagingProvider),
          firestore: ref.read(firestoreProvider),
          auth: ref.read(firebaseAuthProvider),
          localNotifications: FlutterLocalNotificationsPlugin(),
        ));

// ---------------------------------------------------------------------------
// LocalCacheRepository Provider
// ---------------------------------------------------------------------------

final localCacheProvider = Provider<HiveLocalCacheRepository>((_) => HiveLocalCacheRepository());

// ---------------------------------------------------------------------------
// Firebase Auth 状態ストリーム
// ---------------------------------------------------------------------------

/// Firebase Auth の現在ユーザーを提供する StreamProvider。
final currentUserProvider = StreamProvider<User?>(
  (ref) => ref.watch(firebaseAuthProvider).authStateChanges(),
);

// ---------------------------------------------------------------------------
// ネットワーク接続状態
// ---------------------------------------------------------------------------

/// ネットワーク接続状態をリアルタイムで提供する StreamProvider。
///
/// connectivity_plus 6.x 以降は `List<ConnectivityResult>` を返す。
/// いずれかの結果が `ConnectivityResult.none` 以外であればオンラインとみなす。
final connectivityProvider = StreamProvider<bool>((ref) {
  return Connectivity()
      .onConnectivityChanged
      .map((results) => results.any((r) => r != ConnectivityResult.none));
});
