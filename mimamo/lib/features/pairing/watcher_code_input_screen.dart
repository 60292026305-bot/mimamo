/// Watcher向けペアリングコード入力画面。
///
/// Watcheeが発行した6文字のコードを入力してPairを確立する。
/// - A–Z・0–9の6文字のみ入力可能（自動大文字変換）
/// - 無効コード・期限切れ・上限超過のエラーをインラインで表示する
/// - Pair確立成功後に成功画面を表示する
///
/// Requirements 3.2, 3.3, 3.4, 3.5, 3.9 に基づく。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import 'pairing_provider.dart';

/// Watcher 向けペアリングコード入力画面。
///
/// [watcherId]: Firebase Auth の uid（Watcher ユーザー）。
class WatcherCodeInputScreen extends ConsumerStatefulWidget {
  /// Watcher の Firebase Auth UID。
  final String watcherId;

  const WatcherCodeInputScreen({
    super.key,
    required this.watcherId,
  });

  @override
  ConsumerState<WatcherCodeInputScreen> createState() =>
      _WatcherCodeInputScreenState();
}

class _WatcherCodeInputScreenState
    extends ConsumerState<WatcherCodeInputScreen> {
  // ────────────────────────────────────────
  // テキスト入力
  // ────────────────────────────────────────

  final _codeController = TextEditingController();
  String? _codeError;

  // ────────────────────────────────────────
  // ライフサイクル
  // ────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _codeController.addListener(_validateCodeField);
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  // ────────────────────────────────────────
  // リアルタイムバリデーション
  // ────────────────────────────────────────

  void _validateCodeField() {
    final code = _codeController.text;
    if (code.isEmpty) {
      if (_codeError != null) setState(() => _codeError = null);
      return;
    }
    final newError = !RegExp(r'^[A-Z0-9]{0,' + pairingCodeLength.toString() + r'}$')
            .hasMatch(code)
        ? 'A〜Zと数字のみ使えます'
        : null;
    if (newError != _codeError) {
      setState(() => _codeError = newError);
    }
  }

  bool _validateSubmit() {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() => _codeError = 'コードを入力してください。');
      return false;
    }
    if (!RegExp(r'^[A-Z0-9]{' + pairingCodeLength.toString() + r'}$')
        .hasMatch(code)) {
      setState(() => _codeError = '$pairingCodeLength文字の英大文字・数字で入力してください。');
      return false;
    }
    return true;
  }

  // ────────────────────────────────────────
  // アクション
  // ────────────────────────────────────────

  Future<void> _onRedeem() async {
    if (!_validateSubmit()) return;
    // エラーをクリアしてから送信
    setState(() => _codeError = null);
    await ref
        .read(watcherRedeemNotifierProvider.notifier)
        .redeemCode(widget.watcherId, _codeController.text.trim());
  }

  // ────────────────────────────────────────
  // 状態変化の監視
  // ────────────────────────────────────────

  void _handleState(WatcherRedeemState state) {
    if (state is WatcherRedeemSuccess) {
      // 成功: 入力フィールドをリセットし、成功ダイアログを表示
      _codeController.clear();
      _showSuccessDialog();
      ref.read(watcherRedeemNotifierProvider.notifier).reset();
    } else if (state is WatcherRedeemError) {
      // エラーをインラインで表示する
      setState(() => _codeError = state.message);
      ref.read(watcherRedeemNotifierProvider.notifier).reset();
    }
  }

  void _showSuccessDialog() {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        final colorScheme = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20.0),
          ),
          icon: Container(
            width: 64.0,
            height: 64.0,
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.check_circle_outline,
              size: 36.0,
              color: colorScheme.primary,
            ),
          ),
          title: const Text(
            'ペアリング完了',
            textAlign: TextAlign.center,
          ),
          content: const Text(
            '見守り設定が完了しました。\n相手の安否情報を確認できるようになりました。',
            textAlign: TextAlign.center,
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                // 呼び出し元画面に戻る
                if (mounted) Navigator.of(context).pop(true);
              },
              child: const Text('ホームに戻る'),
            ),
          ],
        );
      },
    );
  }

  // ────────────────────────────────────────
  // ビルド
  // ────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final redeemState = ref.watch(watcherRedeemNotifierProvider);
    final colorScheme = Theme.of(context).colorScheme;

    ref.listen<WatcherRedeemState>(watcherRedeemNotifierProvider, (_, next) {
      _handleState(next);
    });

    final isLoading = redeemState is WatcherRedeemLoading;

    return Scaffold(
      appBar: AppBar(
        title: const Text('コードを入力'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: 24.0,
            vertical: 32.0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── アイコン ────────────────────────────────────────
              Center(
                child: Container(
                  width: 80.0,
                  height: 80.0,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.link,
                    size: 40.0,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(height: 24.0),

              // ── タイトル ────────────────────────────────────────
              Text(
                'ペアリングコードを入力',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8.0),

              // ── 説明文 ──────────────────────────────────────────
              Text(
                '見守られる方が画面に表示している\n$pairingCodeLength文字のコードを入力してください。',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 36.0),

              // ── コード入力フィールド ──────────────────────────────
              TextField(
                controller: _codeController,
                decoration: InputDecoration(
                  labelText: 'ペアリングコード（$pairingCodeLength文字）',
                  hintText: 'A1B2C3',
                  prefixIcon: const Icon(Icons.vpn_key_outlined),
                  border: const OutlineInputBorder(),
                  errorText: _codeError,
                  errorMaxLines: 3,
                  counterText: '${_codeController.text.length}/$pairingCodeLength',
                  suffixIcon: _codeController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          tooltip: 'クリア',
                          onPressed: isLoading
                              ? null
                              : () {
                                  _codeController.clear();
                                  setState(() => _codeError = null);
                                },
                        )
                      : null,
                ),
                textCapitalization: TextCapitalization.characters,
                keyboardType: TextInputType.visiblePassword,
                textInputAction: TextInputAction.done,
                maxLength: pairingCodeLength,
                inputFormatters: [
                  // A–Z・0–9 のみ許可、小文字は自動的に大文字に変換
                  _UpperCaseAlphanumericFormatter(),
                ],
                onSubmitted: (_) => isLoading ? null : _onRedeem(),
                enabled: !isLoading,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      letterSpacing: 12.0,
                      fontWeight: FontWeight.bold,
                      color: colorScheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
              const SizedBox(height: 12.0),

              // ── 制限超過のガイド表示 ─────────────────────────────
              _buildLimitInfoCard(colorScheme),
              const SizedBox(height: 32.0),

              // ── 送信ボタン ────────────────────────────────────
              FilledButton.icon(
                onPressed: isLoading ? null : _onRedeem,
                icon: isLoading
                    ? const SizedBox(
                        width: 20.0,
                        height: 20.0,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check),
                label: const Text('ペアリングする'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16.0),
                  textStyle: const TextStyle(
                    fontSize: 16.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ────────────────────────────────────────
  // 上限情報カード
  // ────────────────────────────────────────

  Widget _buildLimitInfoCard(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(12.0),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8.0),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 16.0,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8.0),
          Expanded(
            child: Text(
              '1人の見守られる方に対して最大$maxWatchersPerWatchee名まで、'
              '1人の見守る方は最大$maxWatcheesPerWatcher名まで登録できます。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 入力フォーマッター（英大文字・数字のみ許可）
// ---------------------------------------------------------------------------

/// 英数字（A–Z、0–9）のみ許可し、小文字を大文字に変換する入力フォーマッター。
class _UpperCaseAlphanumericFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final upper = newValue.text.toUpperCase();
    // A-Z と 0-9 のみ残す
    final filtered = upper.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (filtered == newValue.text) {
      return newValue.copyWith(text: filtered);
    }
    return newValue.copyWith(
      text: filtered,
      selection: TextSelection.collapsed(offset: filtered.length),
    );
  }
}
