/// Watcheeの安否状態を表す列挙型。
///
/// Firestoreとのシリアライズ、UI表示用の日本語ラベルを含む。
library;

/// Watcheeの安否ステータス値。
///
/// 設計書 Data Models セクション、Requirements 7.1, 10.4 に基づく。
/// 新仕様書 FR-4 に基づき WARNING_BATTERY を追加。
enum SafetyStatusValue {
  /// 異常なし。
  normal,

  /// 長時間（デフォルト24時間）活動が検知されない状態。
  inactiveAlert,

  /// Watcheeの居住地域で災害が発生した状態。
  disasterAlert,

  /// 24時間以上 heartbeat が届かない状態。
  noResponse,

  /// 居住地域が未設定の状態。
  noRegion,

  /// バッテリー残量が15%以下で非充電中の状態（新仕様書 FR-4 参照）。
  warningBattery,
}

/// [SafetyStatusValue] のシリアライズ・ユーティリティ。
extension SafetyStatusValueExtension on SafetyStatusValue {
  /// Firestore 保存用の文字列に変換する。
  String toJson() {
    switch (this) {
      case SafetyStatusValue.normal:
        return 'normal';
      case SafetyStatusValue.inactiveAlert:
        return 'inactive_alert';
      case SafetyStatusValue.disasterAlert:
        return 'disaster_alert';
      case SafetyStatusValue.noResponse:
        return 'no_response';
      case SafetyStatusValue.noRegion:
        return 'no_region';
      case SafetyStatusValue.warningBattery:
        return 'warning_battery';
    }
  }

  /// UI 表示用の日本語ラベルを返す。
  ///
  /// Requirements 7.1: SafetyStatus ラベルとして表示する。
  String get label {
    switch (this) {
      case SafetyStatusValue.normal:
        return '安全';
      case SafetyStatusValue.inactiveAlert:
        return '長時間未活動';
      case SafetyStatusValue.disasterAlert:
        return '災害発生';
      case SafetyStatusValue.noResponse:
        return '応答なし';
      case SafetyStatusValue.noRegion:
        return '地域未設定';
      case SafetyStatusValue.warningBattery:
        return 'バッテリー低下';
    }
  }
}

/// Firestore の文字列から [SafetyStatusValue] へ変換する。
///
/// 未知の値は [SafetyStatusValue.noResponse] にフォールバックする。
SafetyStatusValue safetyStatusValueFromJson(String value) {
  switch (value) {
    case 'normal':
      return SafetyStatusValue.normal;
    case 'inactive_alert':
      return SafetyStatusValue.inactiveAlert;
    case 'disaster_alert':
      return SafetyStatusValue.disasterAlert;
    case 'no_response':
      return SafetyStatusValue.noResponse;
    case 'no_region':
      return SafetyStatusValue.noRegion;
    case 'warning_battery':
      return SafetyStatusValue.warningBattery;
    default:
      return SafetyStatusValue.noResponse;
  }
}
