/// Watchee向けペアリングコード表示画面。
///
/// 発行した6文字コードと残り時間カウントダウンを表示する。
/// - 「コードを発行する」ボタンでコードを生成
/// - 15分のカウントダウンタイマー
/// - 期限切れ時に再発行を促す
/// - Pair確立通知をSnackBarで表示する
///
/// Requirements 3.1, 3.2, 3.8 に基づく。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import 'pairing_provider.dart';

/// Watchee 向けペアリングコード表示画面。
///
/// [watcheeId]: Firebase Auth の uid（Watchee ユーザー）。
class WatcheeCodeScreen extends ConsumerStatefulWidget {
  /// Watchee の Firebase Auth UID。
  final String watcheeId;

  const WatcheeCodeScreen({
    super.key,
    required this.watcheeId,
  });

  @override
  ConsumerState<WatcheeCodeScreen> createState() => _WatcheeCodeScreenState();
}

class _WatcheeCodeScreenState extends ConsumerState<WatcheeCodeScreen> {
  // ────────────────────────────────────────
  // カウントダウンタイマー
  // ────────────────────────────────────────

  Timer? _countdownTimer;
  Duration _remaining = Duration.zero;

  // ────────────────────────────────────────
  // ライフサイクル
  // ────────────────────────────────────────

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  // ────────────────────────────────────────
  // カウントダウン開始
  // ────────────────────────────────────────

  void _startCountdown(DateTime expiresAt) {
    _countdownTimer?.cancel();
    _updateRemaining(expiresAt);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateRemaining(expiresAt);
    });
  }

  void _updateRemaining(DateTime expiresAt) {
    final remaining = expiresAt.difference(DateTime.now());
    if (!mounted) return;

    if (remaining.isNegative) {
      setState(() {
        _remaining = Duration.zero;
      });
      _countdownTimer?.cancel();
      // Notifier に期限切れを通知する
      ref.read(watcheeCodeNotifierProvider.notifier).markExpired();
    } else {
      setState(() {
        _remaining = remaining;
      });
    }
  }

  // ────────────────────────────────────────
  // アクション
  // ────────────────────────────────────────

  Future<void> _generateCode() async {
    _countdownTimer?.cancel();
    setState(() {
      _remaining = Duration.zero;
    });
    await ref
        .read(watcheeCodeNotifierProvider.notifier)
        .generateCode(widget.watcheeId);
  }

  // ────────────────────────────────────────
  // 状態変化の監視
  // ────────────────────────────────────────

  void _handleState(WatcheeCodeState state) {
    if (state is WatcheeCodeActive) {
      // コード発行成功 → カウントダウン開始
      _startCountdown(state.pairingCode.expiresAt);
    } else if (state is WatcheeCodeError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(state.message),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
      ref.read(watcheeCodeNotifierProvider.notifier).reset();
    }
  }

  // ────────────────────────────────────────
  // フォーマットユーティリティ
  // ────────────────────────────────────────

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  // ────────────────────────────────────────
  // ビルド
  // ────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final codeState = ref.watch(watcheeCodeNotifierProvider);
    final colorScheme = Theme.of(context).colorScheme;

    // 状態変化の副作用
    ref.listen<WatcheeCodeState>(watcheeCodeNotifierProvider, (_, next) {
      _handleState(next);
    });

    final isLoading = codeState is WatcheeCodeLoading;

    return Scaffold(
      appBar: AppBar(
        title: const Text('ペアリングコード'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── 説明文 ──────────────────────────────────────────
              _buildDescription(colorScheme),
              const SizedBox(height: 32.0),

              // ── メインコンテンツ ─────────────────────────────────
              Expanded(
                child: _buildMainContent(codeState, colorScheme),
              ),

              // ── ボタンエリア ──────────────────────────────────────
              _buildActionButton(codeState, isLoading, colorScheme),
            ],
          ),
        ),
      ),
    );
  }

  // ────────────────────────────────────────
  // 説明文
  // ────────────────────────────────────────

  Widget _buildDescription(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12.0),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 20.0,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12.0),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ペアリングコードとは',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: colorScheme.onSurface,
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 4.0),
                Text(
                  '見守る方（Watcher）に伝えるための一時的なコードです。'
                  '$pairingCodeExpiryMinutes分以内に入力してもらうと、'
                  '見守り設定が完了します。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ────────────────────────────────────────
  // メインコンテンツ（状態別）
  // ────────────────────────────────────────

  Widget _buildMainContent(WatcheeCodeState state, ColorScheme colorScheme) {
    if (state is WatcheeCodeIdle) {
      return _buildIdleView(colorScheme);
    } else if (state is WatcheeCodeLoading) {
      return _buildLoadingView();
    } else if (state is WatcheeCodeActive) {
      return _buildActiveView(state, colorScheme);
    } else if (state is WatcheeCodeExpired) {
      return _buildExpiredView(colorScheme);
    } else if (state is WatcheeCodeError) {
      return _buildIdleView(colorScheme);
    }
    return _buildIdleView(colorScheme);
  }

  // 初期状態（コード未発行）
  Widget _buildIdleView(ColorScheme colorScheme) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 80.0,
          height: 80.0,
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.qr_code_2,
            size: 40.0,
            color: colorScheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(height: 24.0),
        Text(
          'コードをまだ発行していません',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8.0),
        Text(
          '下のボタンを押してコードを発行してください',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  // ローディング
  Widget _buildLoadingView() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16.0),
          Text('コードを発行中...'),
        ],
      ),
    );
  }

  // コード表示中
  Widget _buildActiveView(WatcheeCodeActive state, ColorScheme colorScheme) {
    final isUrgent = _remaining.inSeconds < 60;
    final timerColor = isUrgent ? colorScheme.error : colorScheme.primary;
    final timerBg = isUrgent
        ? colorScheme.errorContainer
        : colorScheme.primaryContainer;
    final timerFg = isUrgent
        ? colorScheme.onErrorContainer
        : colorScheme.onPrimaryContainer;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // ── コードカード ─────────────────────────────────────────
        Card(
          elevation: 4.0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20.0),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 32.0,
              vertical: 28.0,
            ),
            child: Column(
              children: [
                Text(
                  'ペアリングコード',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 12.0),
                // コード文字列（大きく表示）
                SelectableText(
                  state.pairingCode.code,
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 12.0,
                        color: colorScheme.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
                const SizedBox(height: 16.0),
                // コピーボタン
                OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(text: state.pairingCode.code),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('コードをコピーしました'),
                        duration: Duration(seconds: 2),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy, size: 18.0),
                  label: const Text('コードをコピー'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 28.0),

        // ── 残り時間インジケーター ────────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: 20.0,
            vertical: 12.0,
          ),
          decoration: BoxDecoration(
            color: timerBg,
            borderRadius: BorderRadius.circular(12.0),
            border: Border.all(
              color: timerColor.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isUrgent ? Icons.timer_off_outlined : Icons.timer_outlined,
                size: 20.0,
                color: timerFg,
              ),
              const SizedBox(width: 8.0),
              Text(
                isUrgent ? '残り時間わずか！  ' : '残り時間  ',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: timerFg,
                    ),
              ),
              Text(
                _formatDuration(_remaining),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: timerFg,
                      fontWeight: FontWeight.bold,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16.0),

        // ── 手順案内 ──────────────────────────────────────────────
        Text(
          '見守る方にこのコードを伝えてください',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  // 期限切れ
  Widget _buildExpiredView(ColorScheme colorScheme) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 80.0,
          height: 80.0,
          decoration: BoxDecoration(
            color: colorScheme.errorContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.timer_off_outlined,
            size: 40.0,
            color: colorScheme.onErrorContainer,
          ),
        ),
        const SizedBox(height: 24.0),
        Text(
          'コードの有効期限が切れました',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: colorScheme.error,
                fontWeight: FontWeight.bold,
              ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8.0),
        Text(
          '新しいコードを発行して、\n見守る方に伝え直してください。',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  // ────────────────────────────────────────
  // アクションボタン
  // ────────────────────────────────────────

  Widget _buildActionButton(
    WatcheeCodeState state,
    bool isLoading,
    ColorScheme colorScheme,
  ) {
    // コード表示中は「再発行する」（区別するためにテキストを変える）
    final isActive = state is WatcheeCodeActive;

    final label = isActive ? '新しいコードを発行する' : 'コードを発行する';
    final icon = isActive ? Icons.refresh : Icons.qr_code_2;

    return FilledButton.icon(
      onPressed: isLoading ? null : _generateCode,
      icon: isLoading
          ? const SizedBox(
              width: 20.0,
              height: 20.0,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white,
              ),
            )
          : Icon(icon),
      label: Text(label),
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 16.0),
        textStyle: const TextStyle(
          fontSize: 16.0,
          fontWeight: FontWeight.bold,
        ),
        backgroundColor: isActive
            ? colorScheme.secondary
            : null, // 再発行は secondary カラーで区別
      ),
    );
  }
}
