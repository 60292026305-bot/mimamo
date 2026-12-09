/// ペアリング機能に関する Riverpod Provider を定義するファイル。
///
/// - [pairingServiceProvider]: PairingService のシングルトンインスタンス
/// - [watcheeCodeNotifierProvider]: Watchee がコードを発行・管理する状態
/// - [watcherRedeemNotifierProvider]: Watcher がコードを入力して Pair を確立する状態
/// - [pairListNotifierProvider]: Pair 一覧・解除の状態管理
///
/// 参照要件: Requirements 3.1, 3.2, 3.3, 3.4, 3.5, 3.8
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../models/pairing_code.dart';
import '../../services/pairing_service.dart';

// ---------------------------------------------------------------------------
// PairingService Provider
// ---------------------------------------------------------------------------

/// [PairingService] のインスタンスを提供する Provider。
final pairingServiceProvider = Provider<PairingService>((ref) {
  return PairingService();
});

// ---------------------------------------------------------------------------
// WatcheeCode 状態 （コード発行フロー）
// ---------------------------------------------------------------------------

/// Watchee のコード発行フロー状態。
sealed class WatcheeCodeState {
  const WatcheeCodeState();
}

/// 初期状態（コード未発行）。
class WatcheeCodeIdle extends WatcheeCodeState {
  const WatcheeCodeIdle();
}

/// コード発行中。
class WatcheeCodeLoading extends WatcheeCodeState {
  const WatcheeCodeLoading();
}

/// コード発行済み・表示中。
class WatcheeCodeActive extends WatcheeCodeState {
  /// 発行されたペアリングコード。
  final PairingCode pairingCode;
  const WatcheeCodeActive(this.pairingCode);
}

/// コード発行エラー。
class WatcheeCodeError extends WatcheeCodeState {
  final String message;
  const WatcheeCodeError(this.message);
}

/// コードが期限切れになった状態。
class WatcheeCodeExpired extends WatcheeCodeState {
  const WatcheeCodeExpired();
}

/// Pair 確立通知を受けた状態（Watcheeへの通知）。
class WatcheeCodePairEstablished extends WatcheeCodeState {
  /// 確立されたペアID。
  final String pairId;
  const WatcheeCodePairEstablished(this.pairId);
}

// ---------------------------------------------------------------------------
// WatcheeCode Notifier
// ---------------------------------------------------------------------------

/// Watchee 向けコード発行フローを管理する Notifier。
///
/// [generateCode] でコードを発行し、[WatcheeCodeActive] に遷移する。
/// コードが期限切れになったら [WatcheeCodeExpired] に自動遷移する（UI 側で Timer を使う）。
class WatcheeCodeNotifier extends Notifier<WatcheeCodeState> {
  @override
  WatcheeCodeState build() => const WatcheeCodeIdle();

  PairingService get _service => ref.read(pairingServiceProvider);

  /// コードを発行する。
  ///
  /// [watcheeId]: Watchee のユーザー ID（Firebase Auth の uid）。
  /// Requirements 3.1
  Future<void> generateCode(String watcheeId) async {
    state = const WatcheeCodeLoading();
    try {
      final code = await _service.generateCode(watcheeId);
      state = WatcheeCodeActive(code);
    } on PairingException catch (e) {
      state = WatcheeCodeError(e.message);
    } catch (e) {
      state = WatcheeCodeError('コードの発行に失敗しました: $e');
    }
  }

  /// 現在のコードが期限切れになったことを通知する（UI の Timer から呼ぶ）。
  void markExpired() {
    if (state is WatcheeCodeActive) {
      state = const WatcheeCodeExpired();
    }
  }

  /// 状態を初期化する（再発行ボタン押下時など）。
  void reset() {
    state = const WatcheeCodeIdle();
  }
}

/// [WatcheeCodeNotifier] の Provider。
final watcheeCodeNotifierProvider =
    NotifierProvider<WatcheeCodeNotifier, WatcheeCodeState>(
  WatcheeCodeNotifier.new,
);

// ---------------------------------------------------------------------------
// WatcherRedeem 状態（コード入力フロー）
// ---------------------------------------------------------------------------

/// Watcher のコード入力フロー状態。
sealed class WatcherRedeemState {
  const WatcherRedeemState();
}

/// 初期状態（操作待ち）。
class WatcherRedeemIdle extends WatcherRedeemState {
  const WatcherRedeemIdle();
}

/// コード検証中。
class WatcherRedeemLoading extends WatcherRedeemState {
  const WatcherRedeemLoading();
}

/// Pair 確立成功。
class WatcherRedeemSuccess extends WatcherRedeemState {
  const WatcherRedeemSuccess();
}

/// コード無効・期限切れ・上限超過などのエラー。
class WatcherRedeemError extends WatcherRedeemState {
  final String message;
  const WatcherRedeemError(this.message);
}

// ---------------------------------------------------------------------------
// WatcherRedeem Notifier
// ---------------------------------------------------------------------------

/// Watcher 向けコード入力フローを管理する Notifier。
class WatcherRedeemNotifier extends Notifier<WatcherRedeemState> {
  @override
  WatcherRedeemState build() => const WatcherRedeemIdle();

  PairingService get _service => ref.read(pairingServiceProvider);

  /// コードを入力して Pair を確立する。
  ///
  /// [watcherId]: Watcher のユーザー ID。
  /// [code]: Watchee が発行した 6 文字コード。
  /// Requirements 3.2, 3.3, 3.4, 3.5, 3.9
  Future<void> redeemCode(String watcherId, String code) async {
    state = const WatcherRedeemLoading();
    try {
      await _service.redeemCode(watcherId, code);
      state = const WatcherRedeemSuccess();
    } on PairingException catch (e) {
      state = WatcherRedeemError(e.message);
    } catch (e) {
      state = WatcherRedeemError('コードの確認中にエラーが発生しました: $e');
    }
  }

  /// 状態を初期化する。
  void reset() {
    state = const WatcherRedeemIdle();
  }
}

/// [WatcherRedeemNotifier] の Provider。
final watcherRedeemNotifierProvider =
    NotifierProvider<WatcherRedeemNotifier, WatcherRedeemState>(
  WatcherRedeemNotifier.new,
);

// ---------------------------------------------------------------------------
// PairList 状態（Pair 一覧・解除フロー）
// ---------------------------------------------------------------------------

/// Pair 一覧・解除フロー状態。
sealed class PairListState {
  const PairListState();
}

/// 初期状態（一覧未取得）。
class PairListIdle extends PairListState {
  const PairListIdle();
}

/// データ取得中 / 解除処理中。
class PairListLoading extends PairListState {
  const PairListLoading();
}

/// Pair 一覧を取得済み。
class PairListLoaded extends PairListState {
  final List<PairInfo> pairs;
  const PairListLoaded(this.pairs);
}

/// Pair 解除成功通知。
class PairListDissolved extends PairListState {
  /// 解除された pairId。
  final String pairId;
  const PairListDissolved(this.pairId);
}

/// エラー。
class PairListError extends PairListState {
  final String message;
  const PairListError(this.message);
}

// ---------------------------------------------------------------------------
// PairList Notifier
// ---------------------------------------------------------------------------

/// Pair 一覧の取得と解除操作を管理する Notifier。
class PairListNotifier extends Notifier<PairListState> {
  @override
  PairListState build() => const PairListIdle();

  PairingService get _service => ref.read(pairingServiceProvider);

  /// Watchee の Pair 一覧を取得する。
  Future<void> loadForWatchee(String watcheeId) async {
    state = const PairListLoading();
    try {
      final pairs = await _service.getActivePairsForWatchee(watcheeId);
      state = PairListLoaded(pairs);
    } on PairingException catch (e) {
      state = PairListError(e.message);
    } catch (e) {
      state = PairListError('ペア一覧の取得に失敗しました: $e');
    }
  }

  /// Watcher の Pair 一覧を取得する。
  Future<void> loadForWatcher(String watcherId) async {
    state = const PairListLoading();
    try {
      final pairs = await _service.getActivePairsForWatcher(watcherId);
      state = PairListLoaded(pairs);
    } on PairingException catch (e) {
      state = PairListError(e.message);
    } catch (e) {
      state = PairListError('ペア一覧の取得に失敗しました: $e');
    }
  }

  /// Pair を解除する。
  ///
  /// 成功時は [PairListDissolved] に遷移し、その後 [loadForWatcher] / [loadForWatchee]
  /// で一覧を再取得することを呼び出し元に委ねる。
  /// Requirements 3.8
  Future<void> dissolve(String pairId) async {
    state = const PairListLoading();
    try {
      await _service.dissolve(pairId);
      state = PairListDissolved(pairId);
    } on PairingException catch (e) {
      state = PairListError(e.message);
    } catch (e) {
      state = PairListError('ペアの解除に失敗しました: $e');
    }
  }

  /// 状態を初期化する。
  void reset() {
    state = const PairListIdle();
  }
}

/// [PairListNotifier] の Provider。
final pairListNotifierProvider =
    NotifierProvider<PairListNotifier, PairListState>(
  PairListNotifier.new,
);
