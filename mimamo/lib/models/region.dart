/// Watcheeの居住地域を表すデータクラス。
///
/// 都道府県・市区町村レベルの自己申告地域情報を保持する。
/// GPS位置情報は使用しない（Requirements 9.4）。
library;

/// Watcheeの居住地域。
///
/// JIS X 0401 都道府県コードおよび JIS X 0402 市区町村コードを使用する。
/// 設計書 Data Models セクション、Requirements 4.1 に基づく。
class Region {
  /// JIS X 0401 都道府県コード（例: "13" = 東京都）。
  final String prefectureCode;

  /// 都道府県名（例: "東京都"）。
  final String prefectureName;

  /// JIS X 0402 市区町村コード（例: "13101" = 千代田区）。
  final String municipalityCode;

  /// 市区町村名（例: "千代田区"）。
  final String municipalityName;

  const Region({
    required this.prefectureCode,
    required this.prefectureName,
    required this.municipalityCode,
    required this.municipalityName,
  });

  /// Firestore 保存用の Map に変換する。
  Map<String, dynamic> toJson() {
    return {
      'prefectureCode': prefectureCode,
      'prefectureName': prefectureName,
      'municipalityCode': municipalityCode,
      'municipalityName': municipalityName,
    };
  }

  /// Firestore から取得した Map から [Region] を生成する。
  factory Region.fromJson(Map<String, dynamic> json) {
    return Region(
      prefectureCode: json['prefectureCode'] as String,
      prefectureName: json['prefectureName'] as String,
      municipalityCode: json['municipalityCode'] as String,
      municipalityName: json['municipalityName'] as String,
    );
  }

  /// 一部のフィールドを差し替えた新しい [Region] を返す。
  Region copyWith({
    String? prefectureCode,
    String? prefectureName,
    String? municipalityCode,
    String? municipalityName,
  }) {
    return Region(
      prefectureCode: prefectureCode ?? this.prefectureCode,
      prefectureName: prefectureName ?? this.prefectureName,
      municipalityCode: municipalityCode ?? this.municipalityCode,
      municipalityName: municipalityName ?? this.municipalityName,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Region &&
        other.prefectureCode == prefectureCode &&
        other.prefectureName == prefectureName &&
        other.municipalityCode == municipalityCode &&
        other.municipalityName == municipalityName;
  }

  @override
  int get hashCode => Object.hash(
        prefectureCode,
        prefectureName,
        municipalityCode,
        municipalityName,
      );

  @override
  String toString() =>
      'Region(prefectureCode: $prefectureCode, prefectureName: $prefectureName, '
      'municipalityCode: $municipalityCode, municipalityName: $municipalityName)';
}
