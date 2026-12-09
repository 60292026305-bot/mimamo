/// FCMトークン管理とローカル通知を担うサービス。
///
/// - FCMトークン取得・Firestoreへの登録（重複なし）
/// - フォアグラウンド時のローカル通知表示（flutter_local_notifications）
/// - 通知タップによるディープリンク（`Stream<AlertPayload>`）
/// - バックグラウンドメッセージハンドラ（top-level関数）
///
/// 参照要件: Requirements 1.3, 5.4, 6.4
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../models/alert_payload.dart';
import '../models/alert_type.dart';

// ---------------------------------------------------------------------------
// バックグラウンドハンドラ（top-level 関数）
// ---------------------------------------------------------------------------

/// FCM バックグラウンドメッセージを処理する top-level ハンドラ。
///
/// `FirebaseMessaging.onBackgroundMessage` に登録する必要がある。
/// この関数はアプリが終了状態でも Isolate として呼び出されるため、
/// Flutter エンジンの初期化が必要な処理は行わない。
///
/// 参照要件: Requirements 1.3
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // バックグラウンド処理の最小限の処理のみ実施
  // （Flutter エンジン未初期化のため UI 操作・Riverpod は使用不可）
  debugPrint(
    '[NotificationService] バックグラウンドメッセージ受信: '
    'messageId=${message.messageId}, data=${message.data}',
  );
}

/// バックグラウンドハンドラを `FirebaseMessaging` に登録するセットアップ関数。
///
/// `main()` の先頭 (`WidgetsFlutterBinding.ensureInitialized()` 直後、
/// `runApp` の前) で呼び出してください。
void setupBackgroundHandler() {
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
}

// ---------------------------------------------------------------------------
// 通知チャンネル定数
// ---------------------------------------------------------------------------

/// Android 通知チャンネル ID。
const _kChannelId = 'safety_alerts';

/// Android 通知チャンネル名（表示用）。
const _kChannelName = '安全アラート';

/// Android 通知チャンネルの説明。
const _kChannelDescription = '見守り相手の安否アラートを通知します。';

// ---------------------------------------------------------------------------
// NotificationService
// ---------------------------------------------------------------------------

/// FCMトークン管理とローカル通知を抽象化したサービスインターフェース。
///
/// 参照要件: Requirements 1.3, 5.4, 6.4
abstract class NotificationService {
  /// FCMトークンを取得し、Firestore `users/{uid}.fcmTokens` に登録する。
  ///
  /// トークン更新時（`onTokenRefresh`）も自動的に Firestore を更新する。
  Future<void> registerToken();

  /// フォアグラウンド時にローカル通知を表示する。
  ///
  /// Android では通知チャンネル "safety_alerts"（重要度: HIGH）を使用する。
  /// iOS では事前に `requestPermission` を呼び出す必要がある。
  Future<void> showLocalNotification(AlertPayload payload);

  /// 通知タップ時に [AlertPayload] を emit するストリーム。
  ///
  /// FCM バックグラウンド通知タップ (`getInitialMessage` / `onMessageOpenedApp`)
  /// にも対応する。
  Stream<AlertPayload> get onNotificationTap;
}

// ---------------------------------------------------------------------------
// NotificationServiceImpl
// ---------------------------------------------------------------------------

/// [NotificationService] の具体実装。
///
/// 依存オブジェクトはコンストラクタで注入できる（テスト容易性のため）。
class NotificationServiceImpl implements NotificationService {
  final FirebaseMessaging _messaging;
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final FlutterLocalNotificationsPlugin _localNotifications;

  /// 通知タップイベントを流す StreamController。
  final StreamController<AlertPayload> _notificationTapController =
      StreamController<AlertPayload>.broadcast();

  /// トークン更新リスナーのサブスクリプション。
  StreamSubscription<String>? _tokenRefreshSubscription;

  /// FCM バックグラウンドタップリスナーのサブスクリプション。
  StreamSubscription<RemoteMessage>? _onMessageOpenedSubscription;

  /// ローカル通知タップ用のデフォルト通知詳細。
  static const AndroidNotificationDetails _androidDetails =
      AndroidNotificationDetails(
    _kChannelId,
    _kChannelName,
    channelDescription: _kChannelDescription,
    importance: Importance.high,
    priority: Priority.high,
    showWhen: true,
  );

  static const DarwinNotificationDetails _iOSDetails =
      DarwinNotificationDetails(
    presentAlert: true,
    presentBadge: true,
    presentSound: true,
  );

  static const NotificationDetails _notificationDetails = NotificationDetails(
    android: _androidDetails,
    iOS: _iOSDetails,
  );

  NotificationServiceImpl({
    FirebaseMessaging? messaging,
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    FlutterLocalNotificationsPlugin? localNotifications,
  })  : _messaging = messaging ?? FirebaseMessaging.instance,
        _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance,
        _localNotifications =
            localNotifications ?? FlutterLocalNotificationsPlugin();

  // -------------------------------------------------------------------------
  // 初期化
  // -------------------------------------------------------------------------

  /// `flutter_local_notifications` を初期化し、通知チャンネルを作成する。
  ///
  /// [registerToken] の前に呼び出すこと。
  Future<void> initialize() async {
    // Android 初期化設定
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');

    // iOS 初期化設定（フォアグラウンド通知オプションを有効化）
    const iOSInit = DarwinInitializationSettings(
      requestAlertPermission: false, // 明示的に requestPermission で要求する
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const initSettings = InitializationSettings(
      android: androidInit,
      iOS: iOSInit,
    );

    await _localNotifications.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: _onLocalNotificationTap,
    );

    // Android 通知チャンネルを作成（重要度: HIGH）
    const channel = AndroidNotificationChannel(
      _kChannelId,
      _kChannelName,
      description: _kChannelDescription,
      importance: Importance.high,
    );
    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);

    // iOS 通知権限を要求
    await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    // バックグラウンドタップ（アプリが終了状態からタップして起動）
    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      _handleRemoteMessageTap(initialMessage);
    }

    // バックグラウンドタップ（アプリがバックグラウンド状態でタップ）
    _onMessageOpenedSubscription =
        FirebaseMessaging.onMessageOpenedApp.listen(_handleRemoteMessageTap);
  }

  // -------------------------------------------------------------------------
  // NotificationService 実装
  // -------------------------------------------------------------------------

  /// FCMトークンを取得し、Firestore `users/{uid}.fcmTokens` に登録する。
  ///
  /// - 現在のトークンを取得して Firestore に追加（`arrayUnion` で重複なし）
  /// - `onTokenRefresh` でトークン更新時に自動的に再登録する
  ///
  /// 参照要件: Requirements 1.3
  @override
  Future<void> registerToken() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) {
      debugPrint('[NotificationService] registerToken: ユーザー未認証のためスキップ');
      return;
    }

    try {
      final token = await _messaging.getToken();
      if (token != null) {
        await _saveTokenToFirestore(uid: uid, token: token);
      }

      // トークン更新時の自動再登録
      _tokenRefreshSubscription?.cancel();
      _tokenRefreshSubscription =
          _messaging.onTokenRefresh.listen((newToken) async {
        final currentUid = _auth.currentUser?.uid;
        if (currentUid != null) {
          await _saveTokenToFirestore(uid: currentUid, token: newToken);
        }
      });
    } catch (e) {
      debugPrint('[NotificationService] FCMトークン登録エラー: $e');
    }
  }

  /// フォアグラウンド時にローカル通知を表示する。
  ///
  /// [AlertPayload] からタイトルと本文を生成して通知を表示する。
  ///
  /// 参照要件: Requirements 5.4, 6.4
  @override
  Future<void> showLocalNotification(AlertPayload payload) async {
    try {
      final title = _buildNotificationTitle(payload);
      final body = _buildNotificationBody(payload);

      // 通知 ID: alertId のハッシュコードを使用（int 範囲に収める）
      final notificationId = payload.alertId.hashCode & 0x7FFFFFFF;

      await _localNotifications.show(
        id: notificationId,
        title: title,
        body: body,
        notificationDetails: _notificationDetails,
        payload: _encodePayload(payload),
      );
    } catch (e) {
      debugPrint('[NotificationService] ローカル通知表示エラー: $e');
    }
  }

  /// 通知タップ時に [AlertPayload] を emit するストリーム。
  ///
  /// FCM バックグラウンド通知タップ（`getInitialMessage` / `onMessageOpenedApp`）
  /// とローカル通知タップの両方に対応する。
  ///
  /// 参照要件: Requirements 5.4, 6.4
  @override
  Stream<AlertPayload> get onNotificationTap =>
      _notificationTapController.stream;

  // -------------------------------------------------------------------------
  // リソース解放
  // -------------------------------------------------------------------------

  /// 購読を解除してリソースを解放する。
  Future<void> dispose() async {
    await _tokenRefreshSubscription?.cancel();
    await _onMessageOpenedSubscription?.cancel();
    await _notificationTapController.close();
  }

  // -------------------------------------------------------------------------
  // Private: Firestore トークン保存
  // -------------------------------------------------------------------------

  /// FCMトークンを Firestore `users/{uid}.fcmTokens` 配列に追加する。
  ///
  /// `FieldValue.arrayUnion` により重複なしで追加される。
  Future<void> _saveTokenToFirestore({
    required String uid,
    required String token,
  }) async {
    try {
      await _firestore.collection('users').doc(uid).update({
        'fcmTokens': FieldValue.arrayUnion([token]),
      });
      debugPrint('[NotificationService] FCMトークン登録完了: uid=$uid');
    } catch (e) {
      debugPrint('[NotificationService] Firestoreトークン保存エラー: $e');
    }
  }

  // -------------------------------------------------------------------------
  // Private: 通知タップ処理
  // -------------------------------------------------------------------------

  /// `flutter_local_notifications` のタップコールバック。
  void _onLocalNotificationTap(NotificationResponse response) {
    final payloadString = response.payload;
    if (payloadString == null || payloadString.isEmpty) return;

    try {
      final payload = _decodePayload(payloadString);
      _notificationTapController.add(payload);
    } catch (e) {
      debugPrint('[NotificationService] ローカル通知ペイロード解析エラー: $e');
    }
  }

  /// FCM リモートメッセージタップ（バックグラウンド/ターミネート状態）の処理。
  void _handleRemoteMessageTap(RemoteMessage message) {
    try {
      final data = message.data;
      if (data.isEmpty) return;

      final payload = AlertPayload.fromMap(data);
      _notificationTapController.add(payload);
    } catch (e) {
      debugPrint('[NotificationService] FCMメッセージペイロード解析エラー: $e');
    }
  }

  // -------------------------------------------------------------------------
  // Private: 通知テキスト生成
  // -------------------------------------------------------------------------

  /// 通知タイトルを生成する。
  String _buildNotificationTitle(AlertPayload payload) {
    switch (payload.type) {
      case AlertType.inactivity:
        return '${payload.watcheeName}さんの無活動を検知しました';
      case AlertType.disaster:
        final region = payload.regionName ?? '不明な地域';
        return '$regionで災害が発生しました';
    }
  }

  /// 通知本文を生成する。
  String _buildNotificationBody(AlertPayload payload) {
    switch (payload.type) {
      case AlertType.inactivity:
        return '${payload.watcheeName}さんから長時間応答がありません。安否を確認してください。';
      case AlertType.disaster:
        final severity = payload.severity;
        if (severity != null && severity.isNotEmpty) {
          return '${payload.watcheeName}さんの地域で$severityの災害が発生しています。';
        }
        return '${payload.watcheeName}さんの地域で災害が発生しています。';
    }
  }

  // -------------------------------------------------------------------------
  // Private: ペイロードのエンコード / デコード
  // -------------------------------------------------------------------------

  /// [AlertPayload] をローカル通知の payload 文字列にエンコードする。
  ///
  /// JSON 形式でシリアライズする。
  String _encodePayload(AlertPayload payload) {
    final map = payload.toJson();
    // シンプルなキー=値ペアで記述する（jsonEncode 依存を避ける）
    return [
      'alertId=${map['alertId']}',
      'type=${map['type']}',
      'watcheeName=${map['watcheeName']}',
      'regionName=${map['regionName'] ?? ''}',
      'severity=${map['severity'] ?? ''}',
      'timestamp=${map['timestamp']}',
    ].join('|');
  }

  /// エンコードされた文字列から [AlertPayload] を復元する。
  AlertPayload _decodePayload(String encoded) {
    final parts = encoded.split('|');
    final map = <String, String>{};
    for (final part in parts) {
      final idx = part.indexOf('=');
      if (idx > 0) {
        map[part.substring(0, idx)] = part.substring(idx + 1);
      }
    }

    final regionName =
        map['regionName']?.isEmpty ?? true ? null : map['regionName'];
    final severity =
        map['severity']?.isEmpty ?? true ? null : map['severity'];

    return AlertPayload(
      alertId: map['alertId'] ?? '',
      type: alertTypeFromJson(map['type'] ?? 'inactivity'),
      watcheeName: map['watcheeName'] ?? '',
      regionName: regionName,
      severity: severity,
      timestamp: DateTime.parse(map['timestamp'] ?? DateTime.now().toIso8601String()),
    );
  }
}

// ---------------------------------------------------------------------------
// 内部ユーティリティは alert_type.dart の AlertType を直接使用
// ---------------------------------------------------------------------------
