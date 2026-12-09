/// FCM通知ペイロードを表すデータクラス。
///
/// プッシュ通知の送受信に使用するデータ構造（Requirements 5.4, 6.4）。
library;

import 'package:mimamo/models/alert_type.dart';

/// FCM通知のペイロード。
///
/// [NotificationService] がWatcherデバイスへ送信する通知データ。
/// 設計書 Data Models セクション、Requirements 5.4, 6.4 に基づく。
class AlertPayload {
  /// アラートの一意識別子。
  final String alertId;

  /// アラートの種別（無活動 / 災害）。
  final AlertType type;

  /// Watcheeの表示名。
  final String watcheeName;

  /// 災害が発生した地域名（DisasterAlert の場合のみ）。
  final String? regionName;

  /// 災害の深刻度（DisasterAlert の場合のみ）。
  final String? severity;

  /// アラートが生成されたタイムスタンプ。
  final DateTime timestamp;

  const AlertPayload({
    required this.alertId,
    required this.type,
    required this.watcheeName,
    this.regionName,
    this.severity,
    required this.timestamp,
  });

  /// FCM 送信用の Map に変換する。
  Map<String, dynamic> toJson() {
    return {
      'alertId': alertId,
      'type': type.toJson(),
      'watcheeName': watcheeName,
      'regionName': regionName,
      'severity': severity,
      'timestamp': timestamp.toIso8601String(),
    };
  }

  /// FCM 受信データの Map から [AlertPayload] を生成する。
  factory AlertPayload.fromJson(Map<String, dynamic> json) {
    return AlertPayload(
      alertId: json['alertId'] as String,
      type: alertTypeFromJson(json['type'] as String),
      watcheeName: json['watcheeName'] as String,
      regionName: json['regionName'] as String?,
      severity: json['severity'] as String?,
      timestamp: DateTime.parse(json['timestamp'] as String),
    );
  }

  /// FCM 通知ペイロードの `data` フィールドから [AlertPayload] を生成する。
  ///
  /// FCM の `data` フィールドはすべて文字列型で渡されるため、
  /// このファクトリコンストラクタで適切にパースする。
  factory AlertPayload.fromMap(Map<String, dynamic> map) {
    return AlertPayload(
      alertId: map['alertId'] as String,
      type: alertTypeFromJson(map['type'] as String),
      watcheeName: map['watcheeName'] as String,
      regionName: map['regionName'] as String?,
      severity: map['severity'] as String?,
      timestamp: DateTime.parse(map['timestamp'] as String),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AlertPayload &&
        other.alertId == alertId &&
        other.type == type &&
        other.watcheeName == watcheeName &&
        other.regionName == regionName &&
        other.severity == severity &&
        other.timestamp == timestamp;
  }

  @override
  int get hashCode => Object.hash(
        alertId,
        type,
        watcheeName,
        regionName,
        severity,
        timestamp,
      );

  @override
  String toString() =>
      'AlertPayload(alertId: $alertId, type: $type, watcheeName: $watcheeName, '
      'regionName: $regionName, severity: $severity, timestamp: $timestamp)';
}
