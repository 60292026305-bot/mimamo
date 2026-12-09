/// Watchee端末の活動を検知し、Firestoreへ送信するサービス。
///
/// - `sensors_plus` の加速度センサーを購読し、環境しきい値 ([ambientThreshold]) を
///   超えた揺れを活動として記録する
/// - Flutter の [WidgetsBindingObserver] を使って AppLifecycleState の変化
///   （フォアグラウンド復帰）を活動として記録する
///   （`screen_state` パッケージの代替実装）
/// - `battery_plus` で充電開始を検知し、活動として記録する（新仕様書 FR-2.1）
/// - `battery_level` / `is_charging` / `last_trigger_type` を Firestore に書き込む
/// - 最終活動時刻 [lastActivityAt] とハートビート時刻 [lastHeartbeatAt] を
///   Firestore の `watchees/{watcheeId}` に書き込む
/// - ネットワーク未接続時はオフラインキューへ書き込み、復帰後に送信する
///
/// 参照要件: Requirements 5.1, 5.2, 5.5, 5.7, 新仕様書 FR-2.1
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:battery_plus/battery_plus.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/widgets.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../core/constants.dart';

// ---------------------------------------------------------------------------
// ServiceStatus
// ---------------------------------------------------------------------------

/// ActivityMonitorService の稼働状態。
enum ServiceStatus {
  /// センサー購読中・ハートビート送信中。
  running,

  /// 一時停止中（権限取り消しなど）。
  suspended,

  /// 完全停止（[stop] 呼び出し後）。
  stopped,
}

// ---------------------------------------------------------------------------
// LocalCacheRepository stub インターフェース
// ---------------------------------------------------------------------------
// タスク 10.1 で完全実装される。ここではオフラインキューに使用する
// 最低限のインターフェースのみ定義する。

/// オフラインキュー操作を提供するローカルキャッシュのインターフェース。
///
/// タスク 10.1 で完全実装される。現時点では stub。
abstract class LocalCacheRepository {
  /// アクティビティ更新をオフラインキューに追加する。
  ///
  /// [watcheeId] の `lastActivityAt` を [timestamp] としてキューに積む。
  Future<void> enqueueActivityUpdate({
    required String watcheeId,
    required DateTime timestamp,
    required bool isHeartbeat,
  });

  /// ネットワーク復帰時にキューを送信する。
  ///
  /// キューに積まれたアクティビティ更新を Firestore へ送信する。
  Future<void> flushQueue();
}

/// [LocalCacheRepository] の stub 実装。
///
/// タスク 10.1 で実際の Hive 実装に置き換えられるまでのプレースホルダー。
class InMemoryLocalCacheRepository implements LocalCacheRepository {
  final List<Map<String, dynamic>> _queue = [];

  @override
  Future<void> enqueueActivityUpdate({
    required String watcheeId,
    required DateTime timestamp,
    required bool isHeartbeat,
  }) async {
    _queue.add({
      'watcheeId': watcheeId,
      'timestamp': timestamp.toIso8601String(),
      'isHeartbeat': isHeartbeat,
    });
    debugPrint(
        '[LocalCacheRepository] キューに追加: watcheeId=$watcheeId, '
        'isHeartbeat=$isHeartbeat, queue.length=${_queue.length}');
  }

  @override
  Future<void> flushQueue() async {
    debugPrint(
        '[LocalCacheRepository] flushQueue: ${_queue.length} 件（stub）');
    _queue.clear();
  }
}

// ---------------------------------------------------------------------------
// ActivityMonitorService（抽象インターフェース）
// ---------------------------------------------------------------------------

/// Watchee端末の行動を検知し、安否情報を更新するサービスのインターフェース。
///
/// 参照要件: Requirements 5.1, 5.2, 5.5, 5.7
abstract class ActivityMonitorService {
  /// 指定した [watcheeId] に対してサービスを開始する。
  ///
  /// - 加速度センサーの購読を開始する
  /// - ハートビートの定期送信（60秒間隔）を開始する
  /// - AppLifecycleState の監視を開始する
  Future<void> start(String watcheeId);

  /// サービスを停止する。
  ///
  /// - センサー購読を解除する
  /// - ハートビートのタイマーを停止する
  /// - AppLifecycleState の監視を解除する
  Future<void> stop();

  /// 現在のサービス稼働状態のストリーム。
  Stream<ServiceStatus> get status;
}

// ---------------------------------------------------------------------------
// ActivityMonitorServiceImpl
// ---------------------------------------------------------------------------

/// [ActivityMonitorService] の具体実装クラス。
///
/// **センサー処理**
///   - `sensors_plus` の [accelerometerEventStream] を購読する
///   - イベントごとに加速度の大きさ（magnitude）を計算し、
///     [ambientThreshold] を超えた場合に活動とみなす
///
/// **スクリーン状態の代替検知**
///   - [WidgetsBindingObserver] を利用し、[AppLifecycleState.resumed] への
///     遷移をスクリーン再開（活動）として記録する
///
/// **Firestore 書き込み**
///   - `watchees/{watcheeId}` の `lastActivityAt`, `lastHeartbeatAt`,
///     `monitoringActive` を更新する
///
/// **ネットワーク未接続時**
///   - Firestore への書き込みが失敗した場合は [LocalCacheRepository] に
///     キューイングし、復帰後に再送する（Requirements 5.7）
///
/// 参照要件: Requirements 5.1, 5.2, 5.5, 5.7
class ActivityMonitorServiceImpl
    with WidgetsBindingObserver
    implements ActivityMonitorService {
  // -------------------------------------------------------------------------
  // 依存インジェクション
  // -------------------------------------------------------------------------

  final FirebaseFirestore _firestore;
  final LocalCacheRepository _localCache;

  // -------------------------------------------------------------------------
  // 定数
  // -------------------------------------------------------------------------

  /// 加速度センサーの環境しきい値（m/s²）。
  ///
  /// 端末が静止しているときのノイズ・微細な揺れを除外するための基準値。
  /// この値を超えた動きを「活動」とみなす。
  static const double ambientThreshold = 0.5;

  /// ハートビートの送信間隔（デフォルト 60 秒）。
  static const Duration heartbeatInterval = Duration(seconds: 60);

  /// 加速度センサーのサンプリング間隔。
  /// [SensorInterval.normalInterval] は 200ms (Duration(milliseconds: 200)) に相当する。
  static const Duration _sensorSamplingInterval =
      SensorInterval.normalInterval;

  // -------------------------------------------------------------------------
  // 内部状態
  // -------------------------------------------------------------------------

  String? _watcheeId;

  final StreamController<ServiceStatus> _statusController =
      StreamController<ServiceStatus>.broadcast();

  ServiceStatus _currentStatus = ServiceStatus.stopped;

  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;
  StreamSubscription<BatteryState>? _batteryStateSubscription;
  Timer? _heartbeatTimer;

  /// バッテリー残量（0-100）。初回ハートビート時に更新される。
  int? _lastBatteryLevel;

  /// 充電中かどうか。
  bool _isCharging = false;

  DateTime? _lastActivityAt;
  DateTime? _lastHeartbeatAt;

  // -------------------------------------------------------------------------
  // コンストラクタ
  // -------------------------------------------------------------------------

  ActivityMonitorServiceImpl({
    FirebaseFirestore? firestore,
    LocalCacheRepository? localCache,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _localCache = localCache ?? InMemoryLocalCacheRepository();

  // -------------------------------------------------------------------------
  // ActivityMonitorService 実装
  // -------------------------------------------------------------------------

  @override
  Stream<ServiceStatus> get status => _statusController.stream;

  @override
  Future<void> start(String watcheeId) async {
    if (watcheeId.isEmpty) {
      throw ArgumentError('watcheeId は空にできません');
    }

    // すでに同じ watcheeId で起動中の場合は何もしない
    if (_currentStatus == ServiceStatus.running &&
        _watcheeId == watcheeId) {
      debugPrint('[ActivityMonitor] すでに起動中: watcheeId=$watcheeId');
      return;
    }

    // 既存のサービスを停止する
    if (_currentStatus != ServiceStatus.stopped) {
      await stop();
    }

    _watcheeId = watcheeId;

    // Firestore の monitoringActive を true に設定
    await _updateFirestore(monitoringActive: true);

    // 加速度センサーを購読する
    _startAccelerometer();

    // バッテリー状態の監視を開始する（新仕様書 FR-2.1）
    _startBatteryMonitoring();

    // ハートビートタイマーを開始する（即時1回送信してから間隔送信）
    await _sendHeartbeat();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) async {
      await _sendHeartbeat();
    });

    // AppLifecycleState の監視を開始する
    WidgetsBinding.instance.addObserver(this);

    _setStatus(ServiceStatus.running);
    debugPrint(
        '[ActivityMonitor] 起動完了: watcheeId=$watcheeId, '
        'threshold=${ambientThreshold}m/s², '
        'inactivityDefault=${inactivityDefaultHours}h');
  }

  @override
  Future<void> stop() async {
    // センサー購読解除
    await _accelerometerSubscription?.cancel();
    _accelerometerSubscription = null;

    // バッテリー購読解除
    await _batteryStateSubscription?.cancel();
    _batteryStateSubscription = null;

    // ハートビートタイマー停止
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;

    // AppLifecycleState 監視解除
    WidgetsBinding.instance.removeObserver(this);

    // Firestore の monitoringActive を false に設定
    if (_watcheeId != null) {
      await _updateFirestore(monitoringActive: false);
    }

    _watcheeId = null;
    _setStatus(ServiceStatus.stopped);
    debugPrint('[ActivityMonitor] 停止完了');
  }

  // -------------------------------------------------------------------------
  // WidgetsBindingObserver — AppLifecycleState によるスクリーン状態検知
  // -------------------------------------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // アプリがフォアグラウンドに復帰した場合を「スクリーンオン」相当として活動に記録する
    // （screen_state パッケージの代替実装 — Requirements 5.1）
    if (state == AppLifecycleState.resumed) {
      debugPrint('[ActivityMonitor] AppLifecycleState.resumed → 活動記録');
      _recordActivity(source: 'app_lifecycle_resumed');
    }

    // バックグラウンドへの移行（== スクリーンオフ相当）も活動として記録する
    if (state == AppLifecycleState.paused) {
      debugPrint('[ActivityMonitor] AppLifecycleState.paused → 活動記録');
      _recordActivity(source: 'app_lifecycle_paused');
    }
  }

  // -------------------------------------------------------------------------
  // バッテリー監視（新仕様書 FR-2.1）
  // -------------------------------------------------------------------------

  /// バッテリー状態の監視を開始する。
  ///
  /// 充電開始（BatteryState.charging）を検知した場合、活動として記録する。
  /// また、battery_level / is_charging を定期的に Firestore に書き込む。
  void _startBatteryMonitoring() {
    try {
      final battery = Battery();

      // 初回のバッテリー残量を取得
      battery.batteryLevel.then((level) {
        _lastBatteryLevel = level;
      });

      // 充電状態の変化を監視
      _batteryStateSubscription = battery.onBatteryStateChanged.listen(
        (BatteryState state) {
          final wasCharging = _isCharging;
          _isCharging = state == BatteryState.charging ||
              state == BatteryState.full;

          // 充電開始を活動として記録する（新仕様書 FR-2.1）
          if (!wasCharging && _isCharging) {
            debugPrint('[ActivityMonitor] 充電開始検知 → 活動記録');
            _recordActivity(source: 'charging_started');
          }

          // バッテリー残量を取得して Firestore に書き込む
          battery.batteryLevel.then((level) {
            _lastBatteryLevel = level;
            _writeBatteryToFirestore(level, _isCharging).catchError((Object e) {
              debugPrint('[ActivityMonitor] バッテリー情報書き込み失敗: $e');
            });
          });
        },
        onError: (Object error) {
          debugPrint('[ActivityMonitor] バッテリー監視エラー: $error');
        },
      );
    } catch (e) {
      debugPrint('[ActivityMonitor] バッテリー監視の初期化に失敗: $e');
    }
  }

  /// `watchees/{watcheeId}` に battery_level / is_charging を書き込む。
  ///
  /// 新仕様書 FR-2.1, FR-4 に基づく。
  Future<void> _writeBatteryToFirestore(
    int batteryLevel,
    bool isCharging,
  ) async {
    if (_watcheeId == null) return;

    await _firestore.collection('watchees').doc(_watcheeId).update({
      'batteryLevel': batteryLevel,
      'isCharging': isCharging,
    });
  }

  // -------------------------------------------------------------------------
  // 加速度センサー
  // -------------------------------------------------------------------------

  /// 加速度センサーの購読を開始する。
  void _startAccelerometer() {
    _accelerometerSubscription = accelerometerEventStream(
      samplingPeriod: _sensorSamplingInterval,
    ).listen(
      _onAccelerometerEvent,
      onError: (Object error) {
        debugPrint('[ActivityMonitor] 加速度センサーエラー: $error');
        // センサーエラー時はサービスを suspended 状態にし、
        // monitoringActive = false を書き込んで Watcher へ通知する（Requirements 9.5）
        _setStatus(ServiceStatus.suspended);
        _updateFirestore(monitoringActive: false).catchError((Object e) {
          debugPrint('[ActivityMonitor] suspended 時の monitoringActive 更新失敗: $e');
        });
      },
      cancelOnError: false,
    );
  }

  /// 加速度センサーイベントを処理する。
  ///
  /// 3軸の加速度から magnitude を計算し、[ambientThreshold] を超えた場合に
  /// [_recordActivity] を呼び出す。
  ///
  /// magnitude = sqrt(x² + y² + z²)
  ///
  /// 参照要件: Requirements 5.1
  void _onAccelerometerEvent(AccelerometerEvent event) {
    final magnitude = math.sqrt(
      event.x * event.x + event.y * event.y + event.z * event.z,
    );

    if (magnitude > ambientThreshold) {
      _recordActivity(source: 'accelerometer');
    }
  }

  // -------------------------------------------------------------------------
  // 活動記録
  // -------------------------------------------------------------------------

  /// フォアグラウンド復帰時の活動記録スロットリング用タイムスタンプ。
  ///
  /// `app_lifecycle_resumed` イベントは頻繁に発火しうるため、
  /// safetyStatus の読み書きを1分間隔に制限する。
  DateTime? _lastResumeResolveAt;

  /// 活動を記録する。
  ///
  /// [_lastActivityAt] を更新し、Firestore の `lastActivityAt` フィールドを書き込む。
  /// ネットワーク未接続時は [LocalCacheRepository] にキューイングする。
  ///
  /// [source] が `app_lifecycle_resumed` の場合は、safetyStatus が `inactive_alert`
  /// であれば `normal` への解消も試みる（Requirements 5.6 のクライアント側即時対応）。
  ///
  /// 参照要件: Requirements 5.1, 5.6, 5.7
  void _recordActivity({required String source}) {
    final now = DateTime.now();
    _lastActivityAt = now;

    // 非同期でFirestoreに書き込む（センサーイベントをブロックしない）
    _writeActivityToFirestore(now, source: source).catchError((Object error) {
      debugPrint(
          '[ActivityMonitor] Firestore書き込み失敗（キューに追加）: $error');
      // ネットワーク未接続時はキューに積む（Requirements 5.7）
      _localCache
          .enqueueActivityUpdate(
        watcheeId: _watcheeId!,
        timestamp: now,
        isHeartbeat: false,
      )
          .catchError((Object cacheError) {
        debugPrint('[ActivityMonitor] キュー追加失敗: $cacheError');
        return null;
      });
    });
  }

  // -------------------------------------------------------------------------
  // ハートビート
  // -------------------------------------------------------------------------

  /// ハートビートを送信する。
  ///
  /// [_lastHeartbeatAt] を更新し、Firestore の `lastHeartbeatAt` フィールドを書き込む。
  /// ネットワーク未接続時は [LocalCacheRepository] にキューイングする。
  ///
  /// 参照要件: Requirements 5.2, 5.7
  Future<void> _sendHeartbeat() async {
    if (_watcheeId == null) return;

    final now = DateTime.now();
    _lastHeartbeatAt = now;

    debugPrint(
        '[ActivityMonitor] ハートビート送信: watcheeId=$_watcheeId, '
        'timestamp=$now');

    try {
      await _writeHeartbeatToFirestore(now);
    } catch (error) {
      debugPrint(
          '[ActivityMonitor] ハートビートFirestore書き込み失敗（キューに追加）: $error');
      // ネットワーク未接続時はキューに積む（Requirements 5.7）
      await _localCache
          .enqueueActivityUpdate(
        watcheeId: _watcheeId!,
        timestamp: now,
        isHeartbeat: true,
      )
          .catchError((Object cacheError) {
        debugPrint('[ActivityMonitor] ハートビートキュー追加失敗: $cacheError');
        return null;
      });
    }
  }

  // -------------------------------------------------------------------------
  // Firestore 書き込み
  // -------------------------------------------------------------------------

  /// `watchees/{watcheeId}` の `lastActivityAt` を更新する。
  ///
  /// [source] が `app_lifecycle_resumed` のとき（かつ前回の解消試行から1分以上経過）、
  /// safetyStatus が `inactive_alert` であれば `normal` に更新する。
  /// Cloud Function の `resolveInactivityAlert` も同じトリガーで動作するが、
  /// Flutter 側でも即時更新することで Watcher の UI 反映を早める。
  ///
  /// 参照要件: Requirements 5.1, 5.6
  Future<void> _writeActivityToFirestore(
    DateTime timestamp, {
    String source = '',
  }) async {
    if (_watcheeId == null) return;

    final data = <String, dynamic>{
      'lastActivityAt': Timestamp.fromDate(timestamp),
      // 新仕様書 FR-2.1: last_trigger_type を記録する
      if (source.isNotEmpty) 'lastTriggerType': source,
    };

    // フォアグラウンド復帰時のみ safetyStatus 解消を試みる（スロットリング付き）
    if (source == 'app_lifecycle_resumed') {
      final now = DateTime.now();
      final lastResolve = _lastResumeResolveAt;
      final shouldResolve = lastResolve == null ||
          now.difference(lastResolve).inSeconds >= 60;

      if (shouldResolve) {
        _lastResumeResolveAt = now;
        try {
          // 現在の safetyStatus を確認してから更新する
          final snap = await _firestore
              .collection('watchees')
              .doc(_watcheeId)
              .get();
          final currentStatus =
              snap.data()?['safetyStatus'] as String? ?? '';
          if (currentStatus == 'inactive_alert') {
            data['safetyStatus'] = 'normal';
            debugPrint(
                '[ActivityMonitor] フォアグラウンド復帰で inactive_alert → normal に解消');
          }
        } catch (e) {
          // safetyStatus 読み取り失敗は無視して lastActivityAt のみ更新する
          debugPrint('[ActivityMonitor] safetyStatus 読み取り失敗（無視）: $e');
        }
      }
    }

    await _firestore
        .collection('watchees')
        .doc(_watcheeId)
        .update(data);
  }

  /// `watchees/{watcheeId}` の `lastHeartbeatAt` を更新する。
  ///
  /// 参照要件: Requirements 5.2
  Future<void> _writeHeartbeatToFirestore(DateTime timestamp) async {
    if (_watcheeId == null) return;

    final data = <String, dynamic>{
      'lastHeartbeatAt': Timestamp.fromDate(timestamp),
    };

    // バッテリー残量も一緒に送る（新仕様書 FR-2.1）
    if (_lastBatteryLevel != null) {
      data['batteryLevel'] = _lastBatteryLevel;
      data['isCharging'] = _isCharging;
    }

    await _firestore.collection('watchees').doc(_watcheeId).update(data);
  }

  /// `watchees/{watcheeId}` の `monitoringActive` 等を更新する。
  Future<void> _updateFirestore({required bool monitoringActive}) async {
    if (_watcheeId == null) return;

    try {
      final data = <String, dynamic>{
        'monitoringActive': monitoringActive,
      };

      // 停止時は lastHeartbeatAt を現在時刻で記録する
      if (!monitoringActive) {
        data['lastHeartbeatAt'] =
            Timestamp.fromDate(DateTime.now());
      }

      await _firestore
          .collection('watchees')
          .doc(_watcheeId)
          .update(data);
    } catch (error) {
      debugPrint(
          '[ActivityMonitor] monitoringActive 更新失敗（無視）: $error');
    }
  }

  // -------------------------------------------------------------------------
  // ステータス管理
  // -------------------------------------------------------------------------

  void _setStatus(ServiceStatus newStatus) {
    if (_currentStatus == newStatus) return;
    _currentStatus = newStatus;
    _statusController.add(newStatus);
    debugPrint('[ActivityMonitor] ステータス変更: $newStatus');
  }

  // -------------------------------------------------------------------------
  // ゲッター（テスト・デバッグ用）
  // -------------------------------------------------------------------------

  /// 最終活動時刻（テスト・デバッグ用）。
  DateTime? get lastActivityAt => _lastActivityAt;

  /// 最終ハートビート時刻（テスト・デバッグ用）。
  DateTime? get lastHeartbeatAt => _lastHeartbeatAt;

  /// 最終バッテリー残量（テスト・デバッグ用）。
  int? get lastBatteryLevel => _lastBatteryLevel;

  /// 充電中かどうか（テスト・デバッグ用）。
  bool get isCharging => _isCharging;

  /// 現在の watcheeId（テスト・デバッグ用）。
  String? get watcheeId => _watcheeId;

  /// 現在のサービスステータス（テスト・デバッグ用）。
  ServiceStatus get currentStatus => _currentStatus;
}
