/// アラートレコードを表すデータクラス。
///
/// ローカルキャッシュおよびオフラインキュー用（Requirements 10.4）。
library;

import 'package:mimamo/models/alert_type.dart';

/// アラートの記録（ローカルキャッシュ用）。
///
/// 設計書 Data Models セクション、Requirements 7.3, 10.4 に基づく。
/// 過去7日分のアラート履歴をローカルに保持する。
class AlertRecord {
  /// アラートの一意識別子。
  final String alertId;

  /// アラートの種別（無活動 / 災害）。
  final AlertType type;

  /// アラートが生成された日時。
  final DateTime generatedAt;

  /// アラートが解消された日時。未解消の場合は null。
  final DateTime? resolvedAt;

  /// 災害が発生した地域名（DisasterAlert の場合のみ）。
  final String? regionName;

  /// 災害の深刻度（DisasterAlert の場合のみ）。
  final String? severity;

  const AlertRecord({
    required this.alertId,
    required this.type,
    required this.generatedAt,
    this.resolvedAt,
    this.regionName,
    this.severity,
  });

  /// アラートが解消済みかどうか。
  bool get isResolved => resolvedAt != null;

  /// Firestore / ローカル DB 保存用の Map に変換する。
  Map<String, dynamic> toJson() {
    return {
      'alertId': alertId,
      'type': type.toJson(),
      'generatedAt': generatedAt.toIso8601String(),
      'resolvedAt': resolvedAt?.toIso8601String(),
      'regionName': regionName,
      'severity': severity,
    };
  }

  /// Firestore / ローカル DB から取得した Map から [AlertRecord] を生成する。
  factory AlertRecord.fromJson(Map<String, dynamic> json) {
    final resolvedAtRaw = json['resolvedAt'];
    return AlertRecord(
      alertId: json['alertId'] as String,
      type: alertTypeFromJson(json['type'] as String),
      generatedAt: DateTime.parse(json['generatedAt'] as String),
      resolvedAt: resolvedAtRaw != null
          ? DateTime.parse(resolvedAtRaw as String)
          : null,
      regionName: json['regionName'] as String?,
      severity: json['severity'] as String?,
    );
  }

  /// 一部のフィールドを差し替えた新しい [AlertRecord] を返す。
  AlertRecord copyWith({
    String? alertId,
    AlertType? type,
    DateTime? generatedAt,
    DateTime? resolvedAt,
    String? regionName,
    String? severity,
  }) {
    return AlertRecord(
      alertId: alertId ?? this.alertId,
      type: type ?? this.type,
      generatedAt: generatedAt ?? this.generatedAt,
      resolvedAt: resolvedAt ?? this.resolvedAt,
      regionName: regionName ?? this.regionName,
      severity: severity ?? this.severity,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AlertRecord &&
        other.alertId == alertId &&
        other.type == type &&
        other.generatedAt == generatedAt &&
        other.resolvedAt == resolvedAt &&
        other.regionName == regionName &&
        other.severity == severity;
  }

  @override
  int get hashCode => Object.hash(
        alertId,
        type,
        generatedAt,
        resolvedAt,
        regionName,
        severity,
      );

  @override
  String toString() =>
      'AlertRecord(alertId: $alertId, type: $type, generatedAt: $generatedAt, '
      'resolvedAt: $resolvedAt, regionName: $regionName, severity: $severity)';
}
