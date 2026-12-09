/// ペアリングコードを表すデータクラス。
///
/// Watcheeが発行する一時的なペアリング用コード（Requirements 3.1）。
library;

/// Watcheeが発行するペアリングコード。
///
/// 6文字の英大文字（A–Z）と数字（0–9）で構成される。
/// 生成から [pairingCodeExpiryMinutes]（15分）後に失効する（Requirements 3.1）。
class PairingCode {
  /// 6文字英数字（A–Z, 0–9）のコード文字列。
  final String code;

  /// コードの有効期限。生成から15分後。
  final DateTime expiresAt;

  const PairingCode({
    required this.code,
    required this.expiresAt,
  });

  /// 現在時刻が [expiresAt] を過ぎている場合 true（Requirements 3.3）。
  bool get isExpired => DateTime.now().isAfter(expiresAt);

  /// Firestore 保存用の Map に変換する。
  Map<String, dynamic> toJson() {
    return {
      'code': code,
      'expiresAt': expiresAt.toIso8601String(),
    };
  }

  /// Firestore から取得した Map から [PairingCode] を生成する。
  factory PairingCode.fromJson(Map<String, dynamic> json) {
    return PairingCode(
      code: json['code'] as String,
      expiresAt: DateTime.parse(json['expiresAt'] as String),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PairingCode &&
        other.code == code &&
        other.expiresAt == expiresAt;
  }

  @override
  int get hashCode => Object.hash(code, expiresAt);

  @override
  String toString() =>
      'PairingCode(code: $code, expiresAt: $expiresAt, isExpired: $isExpired)';
}
