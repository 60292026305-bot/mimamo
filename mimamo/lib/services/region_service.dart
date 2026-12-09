/// Watcheeの居住地域を管理するサービス。
///
/// - アセットから都道府県・市区町村データを読み込む
/// - FirestoreにRegionを保存する
/// - Region更新時にWatcherへ通知する
library;

import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/region.dart';
import '../core/errors.dart';

/// 都道府県データ。
class PrefectureData {
  /// JIS X 0401 都道府県コード（例: "13"）。
  final String code;

  /// 都道府県名（例: "東京都"）。
  final String name;

  const PrefectureData({
    required this.code,
    required this.name,
  });

  factory PrefectureData.fromJson(Map<String, dynamic> json) {
    return PrefectureData(
      code: json['code'] as String,
      name: json['name'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'code': code,
      'name': name,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PrefectureData && other.code == code && other.name == name;
  }

  @override
  int get hashCode => Object.hash(code, name);

  @override
  String toString() => 'PrefectureData(code: $code, name: $name)';
}

/// 市区町村データ。
class MunicipalityData {
  /// JIS X 0402 市区町村コード（例: "13101"）。
  final String code;

  /// 市区町村名（例: "千代田区"）。
  final String name;

  const MunicipalityData({
    required this.code,
    required this.name,
  });

  factory MunicipalityData.fromJson(Map<String, dynamic> json) {
    return MunicipalityData(
      code: json['code'] as String,
      name: json['name'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'code': code,
      'name': name,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MunicipalityData &&
        other.code == code &&
        other.name == name;
  }

  @override
  int get hashCode => Object.hash(code, name);

  @override
  String toString() => 'MunicipalityData(code: $code, name: $name)';
}

/// Watcheeの居住地域を管理するサービス。
///
/// Requirements 4.1–4.6 に基づく。
class RegionService {
  final FirebaseFirestore _firestore;

  /// キャッシュ: 都道府県リストと市区町村リストの保持。
  Map<String, dynamic>? _regionsCache;

  RegionService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  /// アセットから都道府県リストを読み込む。
  ///
  /// `assets/data/regions.json` を読み込み、パースして返す。
  Future<List<PrefectureData>> loadPrefectures() async {
    try {
      final data = await _loadRegionsData();
      final prefecturesJson = data['prefectures'] as List<dynamic>;
      return prefecturesJson
          .map((p) => PrefectureData.fromJson(p as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw RegionException('都道府県リストの読み込みに失敗しました: $e');
    }
  }

  /// 指定した都道府県の市区町村リストを返す。
  ///
  /// [prefectureCode] に該当する市区町村リストを返す。
  /// 該当しない場合は空リストを返す。
  Future<List<MunicipalityData>> loadMunicipalities(
      String prefectureCode) async {
    try {
      final data = await _loadRegionsData();
      final prefecturesJson = data['prefectures'] as List<dynamic>;

      final prefecture = prefecturesJson.firstWhere(
        (p) => (p as Map<String, dynamic>)['code'] == prefectureCode,
        orElse: () => <String, dynamic>{},
      ) as Map<String, dynamic>;

      if (prefecture.isEmpty) {
        return [];
      }

      final municipalitiesJson = prefecture['municipalities'] as List<dynamic>;
      return municipalitiesJson
          .map((m) => MunicipalityData.fromJson(m as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw RegionException('市区町村リストの読み込みに失敗しました: $e');
    }
  }

  /// WatcheeのRegionをFirestoreに保存し、全ペアWatcherに変更通知する。
  ///
  /// 保存後10秒以内にDisasterDetectorクエリに適用される。
  /// Requirements 4.2, 4.5, 4.6 に基づく。
  Future<void> saveRegion(String watcheeId, Region region) async {
    if (watcheeId.isEmpty) {
      throw RegionException('Watchee IDが空です');
    }

    if (region.prefectureCode.isEmpty || region.municipalityCode.isEmpty) {
      throw RegionException('都道府県または市区町村が未選択です');
    }

    try {
      final watcheeRef = _firestore.collection('watchees').doc(watcheeId);

      // Region を Firestore に保存
      await watcheeRef.update({
        'region': region.toJson(),
        'safetyStatus': 'normal', // Region設定完了時はnormalに設定
        'prefecture': region.prefectureName, // 新MVP要件: prefecture 文字列も同期
        'updatedAt': FieldValue.serverTimestamp(),
      });

      // ペアリング済みのWatcherに通知するため、notificationsサブコレクションに記録
      // 実際のFCM送信はCloud Functions側で行う
      await _notifyWatchersOfRegionChange(watcheeId, region);
    } catch (e) {
      throw RegionException('Regionの保存に失敗しました: $e');
    }
  }

  /// Region未設定時はSafetyStatusをno_regionに設定する。
  ///
  /// Requirements 4.4 に基づく。
  Future<void> setNoRegion(String watcheeId) async {
    if (watcheeId.isEmpty) {
      throw RegionException('Watchee IDが空です');
    }

    try {
      final watcheeRef = _firestore.collection('watchees').doc(watcheeId);
      await watcheeRef.update({
        'safetyStatus': 'no_region',
        'region': null,
        'prefecture': '宮崎県', // 新MVP要件: スキップ時はデフォルト都道府県
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      throw RegionException('no_region状態の設定に失敗しました: $e');
    }
  }

  /// Firestoreから現在のRegionを取得する。
  ///
  /// Region未設定の場合はnullを返す。
  Future<Region?> getRegion(String watcheeId) async {
    if (watcheeId.isEmpty) {
      throw RegionException('Watchee IDが空です');
    }

    try {
      final watcheeDoc =
          await _firestore.collection('watchees').doc(watcheeId).get();

      if (!watcheeDoc.exists) {
        throw RegionException('Watcheeが見つかりません');
      }

      final data = watcheeDoc.data();
      if (data == null || data['region'] == null) {
        return null;
      }

      return Region.fromJson(data['region'] as Map<String, dynamic>);
    } catch (e) {
      if (e is RegionException) {
        rethrow;
      }
      throw RegionException('Regionの取得に失敗しました: $e');
    }
  }

  /// アセットからregions.jsonを読み込み、パースする（キャッシュ付き）。
  Future<Map<String, dynamic>> _loadRegionsData() async {
    if (_regionsCache != null) {
      return _regionsCache!;
    }

    final jsonString =
        await rootBundle.loadString('assets/data/regions.json');
    _regionsCache = json.decode(jsonString) as Map<String, dynamic>;
    return _regionsCache!;
  }

  /// ペアリング済みのWatcherに地域変更通知を送る。
  ///
  /// pairsコレクションからactiveなPairを検索し、
  /// notificationsサブコレクションに通知レコードを作成する。
  /// 実際のFCM送信はCloud Functions側で行う。
  Future<void> _notifyWatchersOfRegionChange(
      String watcheeId, Region region) async {
    try {
      // activeなPairを取得
      final pairsSnapshot = await _firestore
          .collection('pairs')
          .where('watcheeId', isEqualTo: watcheeId)
          .where('status', isEqualTo: 'active')
          .get();

      // 各WatcherのnotificationsサブコレクションにRegion変更通知を記録
      for (final pairDoc in pairsSnapshot.docs) {
        final watcherId = pairDoc.data()['watcherId'] as String;

        await _firestore
            .collection('users')
            .doc(watcherId)
            .collection('notifications')
            .add({
          'type': 'region_changed',
          'watcheeId': watcheeId,
          'newRegion': region.toJson(),
          'createdAt': FieldValue.serverTimestamp(),
          'sent': false, // Cloud Functionsが処理する際にtrueに更新
        });
      }
    } catch (e) {
      // 通知処理のエラーはログに記録するが、Region保存自体は成功とする
      // 実装ではロギングライブラリを使用する
      debugPrint('Watcher通知の記録に失敗: $e');
    }
  }
}
