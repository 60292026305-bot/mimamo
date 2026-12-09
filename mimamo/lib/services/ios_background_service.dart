/// iOSバックグラウンド実行（BGAppRefreshTask + workmanager）。
///
/// `workmanager` パッケージを使って iOS の BGAppRefreshTask を登録し、
/// ハートビートを Firestore に送信する。
///
/// FCM Silent Push を受信した場合は `notification_service.dart` 側で
/// `Workmanager.executeTask` が呼ばれ、バックグラウンドフェッチがトリガーされる。
///
/// 参照要件: Requirements 1.2, 1.5
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:workmanager/workmanager.dart';

import '../firebase_options.dart';
import 'activity_monitor_service.dart';

/// Workmanager のタスク名（BGAppRefreshTask 識別子）。
const _kHeartbeatTaskName = 'io.mimamo.heartbeat';

/// Workmanager のユニーク名。
const _kHeartbeatUniqueTaskName = 'mimamo_heartbeat_unique';

/// Workmanager のコールバック（top-level 関数）。
///
/// iOS の BGAppRefreshTask または FCM Silent Push に応答して呼び出される。
/// `@pragma('vm:entry-point')` を付与してコンパイラによる削除を防ぐ。
///
/// 参照要件: Requirements 1.2, 1.5
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    debugPrint('[iOSBgService] タスク実行: taskName=$taskName, data=$inputData');

    try {
      // Firebase を初期化（バックグラウンド Isolate でも必要）
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );

      final watcheeId = inputData?['watcheeId'] as String?;
      if (watcheeId == null || watcheeId.isEmpty) {
        debugPrint('[iOSBgService] watcheeId が未設定のためハートビートをスキップ');
        return true;
      }

      // ActivityMonitor のインスタンスを生成してハートビートを送信
      final activityMonitor = ActivityMonitorServiceImpl(
        firestore: FirebaseFirestore.instance,
      );

      // start() でハートビートタイマーが即時1回送信される
      await activityMonitor.start(watcheeId);

      // 短時間だけ実行して停止（バックグラウンドタスクは短時間で完了する必要がある）
      await Future<void>.delayed(const Duration(seconds: 10));
      await activityMonitor.stop();

      debugPrint('[iOSBgService] ハートビート送信完了: watcheeId=$watcheeId');
    } catch (e) {
      debugPrint('[iOSBgService] ハートビート送信エラー: $e');
      return Future.value(false);
    }

    return Future.value(true);
  });
}

/// iOS バックグラウンドサービスを初期化する。
///
/// `main()` の `runApp()` 前に呼び出すこと。
///
/// 参照要件: Requirements 1.2, 1.5
Future<void> initializeIosBackgroundService() async {
  await Workmanager().initialize(
    callbackDispatcher,

  );
}

/// iOS の BGAppRefreshTask（定期ハートビート）を登録する。
///
/// [watcheeId]: 現在ログイン中の Watchee の Firebase Auth UID。
///
/// iOS の BGAppRefreshTask は OS のスケジュールに依存するため、
/// 実行間隔は最短でも約15分程度となる（`frequency` はヒントとして渡すのみ）。
///
/// 参照要件: Requirements 1.2, 1.5
Future<void> registerIosBackgroundFetch(String watcheeId) async {
  await Workmanager().registerPeriodicTask(
    _kHeartbeatUniqueTaskName,
    _kHeartbeatTaskName,
    frequency: const Duration(minutes: 15),
    inputData: {'watcheeId': watcheeId},
    // 既存のタスクを上書きする
    existingWorkPolicy: ExistingPeriodicWorkPolicy.replace,
    constraints: Constraints(
      networkType: NetworkType.connected,
    ),
  );
  debugPrint('[iOSBgService] BGAppRefreshTask 登録完了: watcheeId=$watcheeId');
}

/// バックグラウンドタスクをキャンセルする。
///
/// Watchee がログアウトした際や監視を停止した際に呼び出す。
Future<void> cancelIosBackgroundFetch() async {
  await Workmanager().cancelByUniqueName(_kHeartbeatUniqueTaskName);
  debugPrint('[iOSBgService] BGAppRefreshTask キャンセル完了');
}
