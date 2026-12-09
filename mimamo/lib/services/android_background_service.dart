/// Androidバックグラウンドサービス（Foreground Service）。
///
/// `flutter_background_service` パッケージを使って Android の Foreground Service を設定し、
/// ActivityMonitorService を60秒ごとに実行する。
///
/// 参照要件: Requirements 1.2, 1.4
library;

import 'dart:ui';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../firebase_options.dart';
import 'activity_monitor_service.dart';

/// Android 通知チャンネル ID（バックグラウンドサービス用）。
const _kBgChannelId = 'mimamo_bg_service';

/// Android 通知チャンネル名（表示用）。
const _kBgChannelName = '見守りサービス';

/// Foreground Service の通知テキスト。
const _kBgNotificationText = '見守りサービス動作中';

/// バックグラウンドサービスのエントリポイント（top-level 関数）。
///
/// `flutter_background_service` が別 Isolate でこの関数を呼び出す。
/// `@pragma('vm:entry-point')` を付与してコンパイラによる削除を防ぐ。
///
/// 参照要件: Requirements 1.2, 1.4
@pragma('vm:entry-point')
void backgroundServiceEntryPoint(ServiceInstance service) async {
  // 別 Isolate でプラグインを使うために必要
  DartPluginRegistrant.ensureInitialized();

  // Firebase を初期化（バックグラウンド Isolate でも必要）
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // Android Foreground Service として設定（START_STICKY 相当）
  if (service is AndroidServiceInstance) {
    service.on('setAsForeground').listen((_) {
      service.setAsForegroundService();
    });

    service.on('setAsBackground').listen((_) {
      service.setAsBackgroundService();
    });
  }

  service.on('stopService').listen((_) {
    service.stopSelf();
  });

  // ActivityMonitor のインスタンスを生成
  final activityMonitor = ActivityMonitorServiceImpl(
    firestore: FirebaseFirestore.instance,
  );

  // 60秒ごとにハートビートを送信する
  // watcheeId は Firestore の認証情報から取得する（サービス起動時に渡す設計）
  service.on('updateWatcheeId').listen((data) async {
    final watcheeId = data?['watcheeId'] as String?;
    if (watcheeId != null && watcheeId.isNotEmpty) {
      try {
        await activityMonitor.start(watcheeId);
      } catch (e) {
        debugPrint('[AndroidBgService] ActivityMonitor 起動エラー: $e');
      }
    }
  });
}

/// Androidバックグラウンドサービスを初期化する。
///
/// `main()` の `runApp()` 前に呼び出すこと。
/// `autoStartOnBoot: true` で端末再起動後も自動起動する。
///
/// 参照要件: Requirements 1.2, 1.4
Future<void> initializeBackgroundService() async {
  // Foreground Service 用の通知チャンネルを作成
  final FlutterLocalNotificationsPlugin localNotifications =
      FlutterLocalNotificationsPlugin();
  const channel = AndroidNotificationChannel(
    _kBgChannelId,
    _kBgChannelName,
    description: _kBgNotificationText,
    importance: Importance.low,
  );
  await localNotifications
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(channel);

  final service = FlutterBackgroundService();

  await service.configure(
    androidConfiguration: AndroidConfiguration(
      // バックグラウンドサービスのエントリポイント
      onStart: backgroundServiceEntryPoint,
      // Foreground Service として起動（通知が表示される）
      isForegroundMode: true,
      autoStart: true,
      autoStartOnBoot: true,
      notificationChannelId: _kBgChannelId,
      initialNotificationTitle: 'mimamo',
      initialNotificationContent: _kBgNotificationText,
      foregroundServiceNotificationId: 888,
    ),
    iosConfiguration: IosConfiguration(
      // iOS では workmanager / BGAppRefreshTask を使うため無効化
      autoStart: false,
    ),
  );
}

/// バックグラウンドサービスに watcheeId を送信する。
///
/// Watchee としてログイン後に呼び出して ActivityMonitor を起動する。
Future<void> startMonitoringForWatchee(String watcheeId) async {
  final service = FlutterBackgroundService();
  service.invoke('updateWatcheeId', {'watcheeId': watcheeId});
}

/// バックグラウンドサービスを停止する。
Future<void> stopBackgroundService() async {
  final service = FlutterBackgroundService();
  service.invoke('stopService');
}
