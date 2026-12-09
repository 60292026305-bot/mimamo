/// キャッシュ済みSafetyStatusを表すデータクラス。
///
/// ローカルキャッシュの有効期限管理を含む（Requirements 10.4）。
library;

import 'package:mimamo/core/constants.dart';
import 'package:mimamo/models/safety_status_value.dart';

/// ローカルキャッシュされた Watchee の安否ステータス。
///
/// [isExpired] が true の場合は UI に警告を表示する必要がある（Requirements 10.4）。
/// キャッシュの最大有効期間は [cacheMaxAgeHours]（24時間）で定義される。
class CachedSafetyStatus {
  /// 安否ステータスの値。
  final SafetyStatusValue value;

  /// Watcheeの最終活動時刻。
  final DateTime lastActivityAt;

  /// このキャッシュが生成された日時。
  final DateTime cachedAt;

  const CachedSafetyStatus({
    required this.value,
    required this.lastActivityAt,
    required this.cachedAt,
  });

  /// キャッシュ生成から [cacheMaxAgeHours] 時間（24時間）が経過した場合 true。
  ///
  /// true の場合、UI は「データが古い可能性がある」という警告を表示しなければならない。
  /// Requirements 10.4、Design Property 7 に基づく。
  bool get isExpired =>
      DateTime.now().difference(cachedAt).inHours >= cacheMaxAgeHours;

  /// [isExpired] の別名。24時間経過したデータは古いとみなす。
  bool get isStale => isExpired;

  /// ローカル DB 保存用の Map に変換する。
  Map<String, dynamic> toJson() {
    return {
      'value': value.toJson(),
      'lastActivityAt': lastActivityAt.toIso8601String(),
      'cachedAt': cachedAt.toIso8601String(),
    };
  }

  /// ローカル DB から取得した Map から [CachedSafetyStatus] を生成する。
  factory CachedSafetyStatus.fromJson(Map<String, dynamic> json) {
    return CachedSafetyStatus(
      value: safetyStatusValueFromJson(json['value'] as String),
      lastActivityAt: DateTime.parse(json['lastActivityAt'] as String),
      cachedAt: DateTime.parse(json['cachedAt'] as String),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CachedSafetyStatus &&
        other.value == value &&
        other.lastActivityAt == lastActivityAt &&
        other.cachedAt == cachedAt;
  }

  @override
  int get hashCode => Object.hash(value, lastActivityAt, cachedAt);

  @override
  String toString() =>
      'CachedSafetyStatus(value: $value, lastActivityAt: $lastActivityAt, '
      'cachedAt: $cachedAt, isExpired: $isExpired)';
}
