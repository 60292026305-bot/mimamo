/// 地域設定関連の Riverpod Provider を定義するファイル。
///
/// - [regionServiceProvider]: RegionService のシングルトンインスタンス
/// - [regionSetupNotifierProvider]: 地域設定フローの非同期状態管理
///
/// 参照要件: Requirements 4.1, 4.3, 4.4
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/region.dart';
import '../../services/region_service.dart';

// ---------------------------------------------------------------------------
// RegionService Provider
// ---------------------------------------------------------------------------

/// [RegionService] のインスタンスを提供する Provider。
///
/// テスト時は `ProviderContainer` の `overrides` で差し替え可能。
final regionServiceProvider = Provider<RegionService>((ref) {
  return RegionService();
});

// ---------------------------------------------------------------------------
// 地域設定フロー状態
// ---------------------------------------------------------------------------

/// 地域設定フローの非同期状態。
sealed class RegionSetupState {
  const RegionSetupState();
}

/// 初期状態（操作待ち）。
class RegionSetupIdle extends RegionSetupState {
  const RegionSetupIdle();
}

/// 処理実行中。
class RegionSetupLoading extends RegionSetupState {
  const RegionSetupLoading();
}

/// 保存成功。
class RegionSetupSaved extends RegionSetupState {
  /// 保存した地域情報。
  final Region region;
  const RegionSetupSaved(this.region);
}

/// スキップ成功（no_region ステータスが設定済み）。
///
/// Requirements 4.4: スキップ時に SafetyStatus を "no_region" に設定する。
class RegionSetupSkipped extends RegionSetupState {
  const RegionSetupSkipped();
}

/// エラー発生。
class RegionSetupError extends RegionSetupState {
  final String message;
  const RegionSetupError(this.message);
}

// ---------------------------------------------------------------------------
// RegionSetupNotifier
// ---------------------------------------------------------------------------

/// 地域設定フローの状態を管理する [AutoDisposeNotifier]。
///
/// 都道府県・市区町村の選択状態と、保存・スキップ処理の状態を管理する。
/// Requirements 4.1, 4.3, 4.4 に基づく。
class RegionSetupNotifier extends AutoDisposeNotifier<RegionSetupState> {
  @override
  RegionSetupState build() => const RegionSetupIdle();

  RegionService get _service => ref.read(regionServiceProvider);

  // -------------------------------------------------------------------------
  // 保存
  // -------------------------------------------------------------------------

  /// WatcheeのRegionをFirestoreに保存する。
  ///
  /// [watcheeId] が空、または [region] の都道府県・市区町村コードが空の場合はエラーを返す。
  /// 保存成功時: [RegionSetupSaved]
  /// 失敗時: [RegionSetupError]
  Future<void> saveRegion(String watcheeId, Region region) async {
    state = const RegionSetupLoading();
    try {
      await _service.saveRegion(watcheeId, region);
      state = RegionSetupSaved(region);
    } catch (e) {
      state = RegionSetupError(e.toString().replaceFirst('RegionException: ', ''));
    }
  }

  // -------------------------------------------------------------------------
  // スキップ
  // -------------------------------------------------------------------------

  /// 地域設定をスキップし、SafetyStatus を "no_region" に設定する。
  ///
  /// Requirements 4.4: 地域未設定時は SafetyStatus を "no_region" に設定し、
  /// DisasterAlert 生成を無効化する。
  ///
  /// 成功時: [RegionSetupSkipped]
  /// 失敗時: [RegionSetupError]
  Future<void> skipRegion(String watcheeId) async {
    state = const RegionSetupLoading();
    try {
      await _service.setNoRegion(watcheeId);
      state = const RegionSetupSkipped();
    } catch (e) {
      state = RegionSetupError(e.toString().replaceFirst('RegionException: ', ''));
    }
  }

  // -------------------------------------------------------------------------
  // 状態リセット
  // -------------------------------------------------------------------------

  /// 状態を初期状態（[RegionSetupIdle]）に戻す。
  void reset() {
    state = const RegionSetupIdle();
  }
}

/// [RegionSetupNotifier] の Provider。
///
/// `autoDispose` を使用し、画面を離れたら自動破棄する。
final regionSetupNotifierProvider =
    AutoDisposeNotifierProvider<RegionSetupNotifier, RegionSetupState>(
  RegionSetupNotifier.new,
);
