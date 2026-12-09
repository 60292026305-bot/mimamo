/// ローカルキャッシュリポジトリ（Hive実装）。
///
/// SafetyStatusキャッシュ・アラート履歴・オフラインキューを Hive に保存する。
///
/// 参照要件: Requirements 5.7, 10.1, 10.3, 10.4, 10.5
library;

import 'package:hive_flutter/hive_flutter.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../core/constants.dart';
import '../models/models.dart';
import '../services/activity_monitor_service.dart' as activity_monitor;

// ---------------------------------------------------------------------------
// Hive Box 名
// ---------------------------------------------------------------------------
const _kSafetyStatusBox = 'safety_status_cache';
const _kAlertHistoryBox = 'alert_history';
const _kAlertQueueBox = 'alert_queue';
const _kActivityQueueBox = 'activity_queue';

// ---------------------------------------------------------------------------
// 抽象インターフェース
// ---------------------------------------------------------------------------

/// ローカルキャッシュ操作のインターフェース。
abstract class LocalCacheRepository {
  Future<void> saveSafetyStatus(String watcheeId, SafetyStatusValue status, DateTime lastActivityAt);
  Future<CachedSafetyStatus?> getSafetyStatus(String watcheeId);
  Future<void> saveAlertHistory(String watcheeId, List<AlertRecord> records);
  Future<List<AlertRecord>> getAlertHistory(String watcheeId);
  Future<void> enqueueAlert(AlertRecord record);
  Future<List<AlertRecord>> dequeueAlerts();
}

// ---------------------------------------------------------------------------
// HiveLocalCacheRepository（具体実装）
// ---------------------------------------------------------------------------

/// Hive を使ったローカルキャッシュリポジトリの具体実装。
class HiveLocalCacheRepository
    implements LocalCacheRepository, activity_monitor.LocalCacheRepository {
  // -------------------------------------------------------------------------
  // 初期化
  // -------------------------------------------------------------------------

  /// Hive を初期化し、必要な Box をすべて開く。
  static Future<void> initialize() async {
    await Hive.initFlutter();
    await Hive.openBox<Map>(_kSafetyStatusBox);
    await Hive.openBox<Map>(_kAlertHistoryBox);
    await Hive.openBox<Map>(_kAlertQueueBox);
    await Hive.openBox<Map>(_kActivityQueueBox);
    debugPrint('[LocalCache] Hive 初期化完了');
  }

  // -------------------------------------------------------------------------
  // SafetyStatus キャッシュ
  // -------------------------------------------------------------------------

  @override
  Future<void> saveSafetyStatus(
    String watcheeId,
    SafetyStatusValue status,
    DateTime lastActivityAt,
  ) async {
    final box = Hive.box<Map>(_kSafetyStatusBox);
    await box.put(watcheeId, {
      'value': status.toJson(),
      'lastActivityAt': lastActivityAt.toIso8601String(),
      'cachedAt': DateTime.now().toIso8601String(),
    });
  }

  @override
  Future<CachedSafetyStatus?> getSafetyStatus(String watcheeId) async {
    final box = Hive.box<Map>(_kSafetyStatusBox);
    final raw = box.get(watcheeId);
    if (raw == null) return null;

    try {
      final value = safetyStatusValueFromJson(raw['value'] as String);
      final lastActivityAt = DateTime.parse(raw['lastActivityAt'] as String);
      final cachedAt = DateTime.parse(raw['cachedAt'] as String);
      return CachedSafetyStatus(
        value: value,
        lastActivityAt: lastActivityAt,
        cachedAt: cachedAt,
      );
    } catch (e) {
      debugPrint('[LocalCache] SafetyStatus 復元エラー: $e');
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // アラート履歴（過去7日）
  // -------------------------------------------------------------------------

  @override
  Future<void> saveAlertHistory(String watcheeId, List<AlertRecord> records) async {
    final box = Hive.box<Map>(_kAlertHistoryBox);
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    final filtered = records
        .where((r) => r.generatedAt.isAfter(cutoff))
        .map((r) => Map<String, dynamic>.from(r.toJson()))
        .toList();
    await box.put(watcheeId, {'records': filtered});
  }

  @override
  Future<List<AlertRecord>> getAlertHistory(String watcheeId) async {
    final box = Hive.box<Map>(_kAlertHistoryBox);
    final raw = box.get(watcheeId);
    if (raw == null) return [];
    try {
      return (raw['records'] as List<dynamic>? ?? [])
          .map((r) => AlertRecord.fromJson(Map<String, dynamic>.from(r as Map)))
          .toList();
    } catch (e) {
      debugPrint('[LocalCache] アラート履歴復元エラー: $e');
      return [];
    }
  }

  // -------------------------------------------------------------------------
  // オフラインキュー
  // -------------------------------------------------------------------------

  @override
  Future<void> enqueueAlert(AlertRecord record) async {
    final box = Hive.box<Map>(_kAlertQueueBox);
    await box.add(Map<String, dynamic>.from(record.toJson()));
    debugPrint('[LocalCache] アラートをキューに追加: alertId=${record.alertId}');
  }

  @override
  Future<List<AlertRecord>> dequeueAlerts() async {
    final box = Hive.box<Map>(_kAlertQueueBox);
    if (box.isEmpty) return [];
    final records = <AlertRecord>[];
    for (final key in box.keys.toList()) {
      final raw = box.get(key);
      if (raw == null) continue;
      try {
        records.add(AlertRecord.fromJson(Map<String, dynamic>.from(raw)));
      } catch (e) {
        debugPrint('[LocalCache] キュー復元エラー (key=$key): $e');
      }
    }
    await box.clear();
    debugPrint('[LocalCache] キューから ${records.length} 件を取り出しました');
    return records;
  }

  // -------------------------------------------------------------------------
  // ActivityMonitor 用キュー (activity_monitor.LocalCacheRepository 実装)
  // -------------------------------------------------------------------------

  @override
  Future<void> enqueueActivityUpdate({
    required String watcheeId,
    required DateTime timestamp,
    required bool isHeartbeat,
  }) async {
    final box = Hive.box<Map>(_kActivityQueueBox);
    await box.add({
      'watcheeId': watcheeId,
      'timestamp': timestamp.toIso8601String(),
      'isHeartbeat': isHeartbeat,
    });
  }

  @override
  Future<void> flushQueue() async {
    final box = Hive.box<Map>(_kActivityQueueBox);
    if (box.isEmpty) return;
    final count = box.length;
    await box.clear();
    debugPrint('[LocalCache] アクティビティキュー $count 件をフラッシュしました');
  }

  // -------------------------------------------------------------------------
  // キャッシュクリア
  // -------------------------------------------------------------------------

  Future<void> clearAll() async {
    await Hive.box<Map>(_kSafetyStatusBox).clear();
    await Hive.box<Map>(_kAlertHistoryBox).clear();
    await Hive.box<Map>(_kAlertQueueBox).clear();
    await Hive.box<Map>(_kActivityQueueBox).clear();
    debugPrint('[LocalCache] 全キャッシュをクリアしました');
  }
}

// cacheMaxAgeHours を参照するだけのダミー（未使用警告を防ぐため）
// ignore: unused_element
const _kMaxAge = cacheMaxAgeHours;
