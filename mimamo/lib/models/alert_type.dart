/// アラートの種別を表す列挙型。
library;

/// アラートの種別。
///
/// 設計書 Data Models セクションに基づく。
enum AlertType {
  /// 無活動検知アラート（InactivityAlert）。
  inactivity,

  /// 災害発生アラート（DisasterAlert）。
  disaster,
}

/// [AlertType] のシリアライズ・ユーティリティ。
extension AlertTypeExtension on AlertType {
  /// Firestore 保存用の文字列に変換する。
  String toJson() {
    switch (this) {
      case AlertType.inactivity:
        return 'inactivity';
      case AlertType.disaster:
        return 'disaster';
    }
  }

  /// UI 表示用の日本語ラベルを返す。
  String get label {
    switch (this) {
      case AlertType.inactivity:
        return '無活動アラート';
      case AlertType.disaster:
        return '災害アラート';
    }
  }
}

/// Firestore の文字列から [AlertType] へ変換する。
///
/// 未知の値の場合 [ArgumentError] をスローする。
AlertType alertTypeFromJson(String value) {
  switch (value) {
    case 'inactivity':
      return AlertType.inactivity;
    case 'disaster':
      return AlertType.disaster;
    default:
      throw ArgumentError('Unknown AlertType value: $value');
  }
}
