/// Pair一覧・解除画面。
///
/// WatcheeまたはWatcherのアクティブなPair一覧を表示し、
/// Pair解除操作を提供する。
/// - Pair解除後に両者へ通知が届くことを確認ダイアログで説明する
/// - 解除完了後にSnackBarで通知する
///
/// Requirements 3.8 に基づく。
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/mimamo_colors.dart';
import '../../services/pairing_service.dart';
import 'pairing_provider.dart';

// ---------------------------------------------------------------------------
// displayName 取得 Provider
// ---------------------------------------------------------------------------

/// Firestore の users/{uid} から displayName を取得する FutureProvider。
///
/// 取得できない場合は '登録中' を返す。
final _userDisplayNameProvider =
    FutureProvider.autoDispose.family<String, String>((ref, uid) async {
  if (uid.isEmpty) return '登録中';
  try {
    final doc = await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .get();
    final name = doc.data()?['displayName'] as String?;
    return (name != null && name.trim().isNotEmpty) ? name.trim() : '登録中';
  } catch (_) {
    return '登録中';
  }
});

/// ペア一覧・解除画面の表示モード。
enum PairListMode {
  /// Watchee として、自分に紐付いた Watcher 一覧を表示する。
  watchee,

  /// Watcher として、自分が監視している Watchee 一覧を表示する。
  watcher,
}

/// Pair 一覧・解除画面。
///
/// [mode]: watchee（Watcherの一覧を表示）または watcher（Watcheeの一覧を表示）
/// [userId]: Firebase Auth の uid（現在ログイン中のユーザー）
class PairListScreen extends ConsumerStatefulWidget {
  /// ペア一覧の表示モード。
  final PairListMode mode;

  /// 現在ログイン中のユーザー ID。
  final String userId;

  const PairListScreen({
    super.key,
    required this.mode,
    required this.userId,
  });

  @override
  ConsumerState<PairListScreen> createState() => _PairListScreenState();
}

class _PairListScreenState extends ConsumerState<PairListScreen> {
  // ────────────────────────────────────────
  // ライフサイクル
  // ────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    // 画面表示時にPair一覧を取得する
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPairs();
    });
  }

  // ────────────────────────────────────────
  // データ取得
  // ────────────────────────────────────────

  void _loadPairs() {
    final notifier = ref.read(pairListNotifierProvider.notifier);
    if (widget.mode == PairListMode.watchee) {
      notifier.loadForWatchee(widget.userId);
    } else {
      notifier.loadForWatcher(widget.userId);
    }
  }

  // ────────────────────────────────────────
  // 状態変化の監視
  // ────────────────────────────────────────

  void _handleState(PairListState state) {
    if (state is PairListDissolved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_outline,
                  color: Colors.white, size: 20.0),
              const SizedBox(width: 8.0),
              const Expanded(
                child: Text('ペアリングを解除しました。\n相手にも通知が届きます。'),
              ),
            ],
          ),
          backgroundColor: Colors.green.shade700,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
      // 一覧を再取得する
      _loadPairs();
    } else if (state is PairListError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(state.message),
          backgroundColor: MimamoColors.alertDanger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      ref.read(pairListNotifierProvider.notifier).reset();
    }
  }

  // ────────────────────────────────────────
  // Pair 解除確認ダイアログ
  // ────────────────────────────────────────

  Future<void> _confirmDissolve(BuildContext context, PairInfo pair) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20.0),
        ),
        icon: Icon(
          Icons.link_off,
          size: 36.0,
          color: MimamoColors.alertDanger,
        ),
        title: const Text('ペアリングを解除しますか？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'ペアリングを解除すると、相手の安否情報を確認できなくなります。',
              style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                    color: MimamoColors.textSecondary,
                  ),
            ),
            const SizedBox(height: 12.0),
            Container(
              padding: const EdgeInsets.all(12.0),
              decoration: BoxDecoration(
                color: MimamoColors.surfaceVariant,
                borderRadius: BorderRadius.circular(8.0),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.notifications_active_outlined,
                    size: 16.0,
                    color: MimamoColors.textSecondary,
                  ),
                  const SizedBox(width: 8.0),
                  Expanded(
                    child: Text(
                      '解除後、相手にも通知が届きます。',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: MimamoColors.textSecondary,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actionsAlignment: MainAxisAlignment.spaceBetween,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: MimamoColors.alertDanger,
              foregroundColor: Colors.white,
            ),
            child: const Text('解除する'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await ref.read(pairListNotifierProvider.notifier).dissolve(pair.pairId);
    }
  }

  // ────────────────────────────────────────
  // ビルド
  // ────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final pairState = ref.watch(pairListNotifierProvider);
    final colorScheme = Theme.of(context).colorScheme;

    ref.listen<PairListState>(pairListNotifierProvider, (_, next) {
      _handleState(next);
    });

    final title = widget.mode == PairListMode.watchee
        ? '見守る方の一覧'
        : '見守っている方の一覧';

    return Scaffold(
      backgroundColor: MimamoColors.background,
      appBar: AppBar(
        title: Text(title),
        centerTitle: true,
        actions: [
          // 手動更新ボタン
          if (pairState is! PairListLoading)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: _loadPairs,
            ),
        ],
      ),
      body: SafeArea(
        child: _buildBody(pairState, colorScheme),
      ),
    );
  }

  // ────────────────────────────────────────
  // ボディ（状態別）
  // ────────────────────────────────────────

  Widget _buildBody(PairListState state, ColorScheme colorScheme) {
    if (state is PairListLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state is PairListError) {
      return _buildErrorView(state.message, colorScheme);
    }

    if (state is PairListLoaded) {
      if (state.pairs.isEmpty) {
        return _buildEmptyView(colorScheme);
      }
      return _buildPairList(state.pairs, colorScheme);
    }

    // Idle / Dissolved → ローディング表示（データ取得中）
    return const Center(child: CircularProgressIndicator());
  }

  // ── エラービュー ─────────────────────────────────────────────────

  Widget _buildErrorView(String message, ColorScheme colorScheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 56.0,
              color: MimamoColors.alertDanger,
            ),
            const SizedBox(height: 16.0),
            Text(
              '取得に失敗しました',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8.0),
            Text(
              message,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: MimamoColors.textSecondary,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24.0),
            OutlinedButton.icon(
              onPressed: _loadPairs,
              icon: const Icon(Icons.refresh),
              label: const Text('再試行'),
            ),
          ],
        ),
      ),
    );
  }

  // ── 空状態ビュー ───────────────────────────────────────────────

  Widget _buildEmptyView(ColorScheme colorScheme) {
    final emptyTitle = widget.mode == PairListMode.watchee
        ? 'まだ見守る方がいません'
        : 'まだ見守っている方がいません';
    final emptyDesc = widget.mode == PairListMode.watchee
        ? 'ペアリングコードを発行して、\n見守る方に伝えてください。'
        : 'ペアリングコードを入力して、\n見守りを開始してください。';

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80.0,
              height: 80.0,
              decoration: BoxDecoration(
                color: MimamoColors.surfaceVariant,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.people_outline,
                size: 40.0,
                color: MimamoColors.textSecondary,
              ),
            ),
            const SizedBox(height: 24.0),
            Text(
              emptyTitle,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8.0),
            Text(
              emptyDesc,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: MimamoColors.textSecondary,
                  ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // ── Pair リスト ────────────────────────────────────────────────

  Widget _buildPairList(List<PairInfo> pairs, ColorScheme colorScheme) {
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 16.0),
      itemCount: pairs.length,
      separatorBuilder: (context, index) => const SizedBox(height: 8.0),
      itemBuilder: (context, index) {
        return _buildPairTile(pairs[index], colorScheme);
      },
    );
  }

  Widget _buildPairTile(PairInfo pair, ColorScheme colorScheme) {
    // Watcher モードでは相手 = Watchee、Watchee モードでは相手 = Watcher
    final counterpartId = widget.mode == PairListMode.watcher
        ? pair.watcheeId
        : pair.watcherId;
    final counterpartLabel = widget.mode == PairListMode.watcher
        ? '見守られる方'
        : '見守る方';

    return Card(
      elevation: 1.0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12.0),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: 16.0,
          vertical: 12.0,
        ),
        child: Row(
          children: [
            // アバター
            Container(
              width: 48.0,
              height: 48.0,
              decoration: const BoxDecoration(
                color: MimamoColors.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                widget.mode == PairListMode.watcher
                    ? Icons.elderly
                    : Icons.favorite_outline,
                size: 24.0,
                color: MimamoColors.primaryDark,
              ),
            ),
            const SizedBox(width: 16.0),

            // ユーザー情報
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    counterpartLabel,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: MimamoColors.textSecondary,
                        ),
                  ),
                  const SizedBox(height: 2.0),
                  // Firestore から displayName を取得して表示する
                  Consumer(
                    builder: (context, ref, _) {
                      final nameAsync =
                          ref.watch(_userDisplayNameProvider(counterpartId));
                      return Text(
                        nameAsync.when(
                          data: (name) => name,
                          loading: () => '...',
                          error: (_, _) => '登録中',
                        ),
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      );
                    },
                  ),
                  const SizedBox(height: 2.0),
                  Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        size: 14.0,
                        color: Colors.green.shade600,
                      ),
                      const SizedBox(width: 4.0),
                      Text(
                        'ペアリング中',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: Colors.green.shade700,
                            ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // 解除ボタン
            IconButton(
              icon: const Icon(Icons.link_off),
              tooltip: 'ペアリングを解除',
              color: MimamoColors.alertDanger,
              onPressed: () => _confirmDissolve(context, pair),
            ),
          ],
        ),
      ),
    );
  }
}
