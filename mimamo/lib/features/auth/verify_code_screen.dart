/// 認証コード入力画面。
///
/// SMS で送信された 6 桁の確認コードを入力して電話番号認証を完了する。
/// - 10 分間の有効期限を残り時間としてカウントダウン表示する
/// - 5 回連続ミスでロックアウト（残り時間をカウントダウン表示）
/// - ロックアウト中はコード入力フィールドと送信ボタンを無効化する
///
/// Requirements 2.3, 2.4, 2.5 に基づく。
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/mimamo_colors.dart';
import '../../services/auth_service.dart';
import 'auth_provider.dart';

/// 認証コード入力画面。
///
/// [role] は新規登録フローでの遷移先決定に使用する（ログインフローでは省略可）。
/// [initialLockedUntil] が指定されている場合は即座にロックアウト表示を開始する。
/// [pendingDisplayName] が指定されている場合は認証成功後に Firestore へ保存する。
class VerifyCodeScreen extends ConsumerStatefulWidget {
  /// 認証中のロール（新規登録時に指定。ログイン時は省略可）。
  final UserRole? role;

  /// ロックアウト解除予定時刻（既にロックアウト状態で遷移した場合）。
  final DateTime? initialLockedUntil;

  /// 登録フローから引き継ぐ表示名。認証成功後に Firestore へ保存する。
  final String pendingDisplayName;

  const VerifyCodeScreen({
    super.key,
    this.role,
    this.initialLockedUntil,
    this.pendingDisplayName = '',
  });

  @override
  ConsumerState<VerifyCodeScreen> createState() => _VerifyCodeScreenState();
}

class _VerifyCodeScreenState extends ConsumerState<VerifyCodeScreen> {
  // ────────────────────────────────────────
  // コード入力
  // ────────────────────────────────────────

  final _codeController = TextEditingController();
  String? _codeError;

  // ────────────────────────────────────────
  // コード有効期限カウントダウン（10 分）
  // ────────────────────────────────────────

  late DateTime _codeSentAt;
  late DateTime _codeExpiresAt;
  Timer? _expiryTimer;
  Duration _codeRemaining = Duration.zero;
  bool _codeExpired = false;

  // ────────────────────────────────────────
  // ロックアウトカウントダウン
  // ────────────────────────────────────────

  DateTime? _lockedUntil;
  Timer? _lockoutTimer;
  Duration _lockoutRemaining = Duration.zero;
  bool _isLockedOut = false;

  // ────────────────────────────────────────
  // ライフサイクル
  // ────────────────────────────────────────

  @override
  void initState() {
    super.initState();

    _codeSentAt = DateTime.now();
    _codeExpiresAt = _codeSentAt
        .add(const Duration(minutes: verificationCodeExpiryMinutes));
    _startExpiryCountdown();

    if (widget.initialLockedUntil != null) {
      _applyLockout(widget.initialLockedUntil!);
    }

    _codeController.addListener(_validateCodeField);
  }

  @override
  void dispose() {
    _codeController.dispose();
    _expiryTimer?.cancel();
    _lockoutTimer?.cancel();
    super.dispose();
  }

  // ────────────────────────────────────────
  // カウントダウン: コード有効期限
  // ────────────────────────────────────────

  void _startExpiryCountdown() {
    _expiryTimer?.cancel();
    _updateExpiryRemaining();
    _expiryTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateExpiryRemaining();
    });
  }

  void _updateExpiryRemaining() {
    final remaining = _codeExpiresAt.difference(DateTime.now());
    if (!mounted) return;
    if (remaining.isNegative) {
      setState(() {
        _codeRemaining = Duration.zero;
        _codeExpired = true;
      });
      _expiryTimer?.cancel();
    } else {
      setState(() {
        _codeRemaining = remaining;
        _codeExpired = false;
      });
    }
  }

  // ────────────────────────────────────────
  // カウントダウン: ロックアウト
  // ────────────────────────────────────────

  void _applyLockout(DateTime lockedUntil) {
    _lockedUntil = lockedUntil;
    _lockoutTimer?.cancel();
    _updateLockoutRemaining();
    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateLockoutRemaining();
    });
  }

  void _updateLockoutRemaining() {
    final remaining = _lockedUntil!.difference(DateTime.now());
    if (!mounted) return;
    if (remaining.isNegative) {
      setState(() {
        _lockoutRemaining = Duration.zero;
        _isLockedOut = false;
        _lockedUntil = null;
      });
      _lockoutTimer?.cancel();
    } else {
      setState(() {
        _lockoutRemaining = remaining;
        _isLockedOut = true;
      });
    }
  }

  // ────────────────────────────────────────
  // バリデーション
  // ────────────────────────────────────────

  void _validateCodeField() {
    final code = _codeController.text;
    if (code.isEmpty) {
      if (_codeError != null) setState(() => _codeError = null);
      return;
    }
    final hasError = !RegExp(r'^\d{0,6}$').hasMatch(code);
    final newError = hasError ? '確認コードは6桁の数字で入力してください。' : null;
    if (newError != _codeError) {
      setState(() => _codeError = newError);
    }
  }

  bool _validateSubmit() {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() => _codeError = '確認コードを入力してください。');
      return false;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _codeError = '確認コードは6桁の数字で入力してください。');
      return false;
    }
    return true;
  }

  // ────────────────────────────────────────
  // 送信アクション
  // ────────────────────────────────────────

  Future<void> _onVerify() async {
    if (!_validateSubmit()) return;
    await ref
        .read(authNotifierProvider.notifier)
        .verifyCode(_codeController.text.trim());
  }

  // ────────────────────────────────────────
  // 状態変化の監視
  // ────────────────────────────────────────

  void _handleAuthState(AuthFlowState state) {
    if (state is AuthFlowSuccess) {
      // 電話番号認証成功: displayName を Firestore へ保存する
      _saveDisplayName();
      ref.read(authNotifierProvider.notifier).reset();
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else if (state is AuthFlowError) {
      setState(() => _codeError = state.message);
      ref.read(authNotifierProvider.notifier).reset();
    } else if (state is AuthFlowLockedOut) {
      _applyLockout(state.lockedUntil);
      ref.read(authNotifierProvider.notifier).reset();
    }
  }

  /// Firebase Auth のカレントユーザーの displayName を Firestore に保存する。
  Future<void> _saveDisplayName() async {
    final name = widget.pendingDisplayName;
    if (name.isEmpty) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .update({'displayName': name});
    } catch (e) {
      debugPrint('[VerifyCodeScreen] displayName 保存失敗: $e');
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
    final authState = ref.watch(authNotifierProvider);

    ref.listen<AuthFlowState>(authNotifierProvider, (_, next) {
      _handleAuthState(next);
    });

    final isLoading = authState is AuthFlowLoading;
    final isDisabled = isLoading || _isLockedOut || _codeExpired;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: MimamoColors.background,
      appBar: AppBar(title: const Text('確認コードの入力')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── アイコン ────────────────────────────────────────
              Center(
                child: Container(
                  width: 72.0,
                  height: 72.0,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.sms_outlined,
                    size: 36.0,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(height: 24.0),

              // ── 説明文 ──────────────────────────────────────────
              Text(
                'SMSに届いた6桁のコードを入力してください。',
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8.0),

              // ── コード有効期限カウントダウン ──────────────────────
              _buildExpiryIndicator(colorScheme),
              const SizedBox(height: 32.0),

              // ── ロックアウトバナー ─────────────────────────────
              if (_isLockedOut) ...[
                _buildLockoutBanner(colorScheme),
                const SizedBox(height: 24.0),
              ],

              // ── 6 桁コード入力フィールド ───────────────────────
              TextField(
                controller: _codeController,
                decoration: InputDecoration(
                  labelText: '確認コード（6桁）',
                  hintText: '000000',
                  prefixIcon: const Icon(Icons.dialpad_outlined),
                  border: const OutlineInputBorder(),
                  errorText: _isLockedOut ? null : _codeError,
                  errorMaxLines: 3,
                  counterText: '${_codeController.text.length}/6',
                ),
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                maxLength: 6,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                ],
                onSubmitted: (_) => isDisabled ? null : _onVerify(),
                enabled: !isDisabled,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      letterSpacing: 8.0,
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 24.0),

              // ── 送信ボタン ────────────────────────────────────
              FilledButton(
                onPressed: isDisabled ? null : _onVerify,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16.0),
                  textStyle: const TextStyle(fontSize: 16.0),
                ),
                child: isLoading
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Colors.white),
                      )
                    : const Text('確認する'),
              ),
              const SizedBox(height: 16.0),

              // ── 戻るリンク ────────────────────────────────────
              Center(
                child: TextButton.icon(
                  onPressed:
                      isLoading ? null : () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back, size: 18.0),
                  label: const Text('登録画面に戻る'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ────────────────────────────────────────
  // コード有効期限インジケーター
  // ────────────────────────────────────────

  Widget _buildExpiryIndicator(ColorScheme colorScheme) {
    if (_codeExpired) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
        decoration: BoxDecoration(
          color: colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(8.0),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.timer_off_outlined,
                size: 16.0, color: colorScheme.onErrorContainer),
            const SizedBox(width: 6.0),
            Text(
              'コードの有効期限が切れました。登録画面に戻って再試行してください。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onErrorContainer,
                    fontWeight: FontWeight.bold,
                  ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    final isUrgent = _codeRemaining.inSeconds < 60;
    final bgColor = isUrgent
        ? colorScheme.errorContainer
        : colorScheme.surfaceContainerHighest;
    final fgColor =
        isUrgent ? colorScheme.onErrorContainer : colorScheme.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.timer_outlined, size: 16.0, color: fgColor),
          const SizedBox(width: 6.0),
          Text(
            'コードの有効期限: ${_formatDuration(_codeRemaining)}',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: fgColor,
                  fontWeight:
                      isUrgent ? FontWeight.bold : FontWeight.normal,
                ),
          ),
        ],
      ),
    );
  }

  // ────────────────────────────────────────
  // ロックアウトバナー
  // ────────────────────────────────────────

  Widget _buildLockoutBanner(ColorScheme colorScheme) {
    final minutesLeft = _lockoutRemaining.inMinutes;
    final secondsLeft = _lockoutRemaining.inSeconds.remainder(60);
    final label = minutesLeft > 0
        ? '$minutesLeft分$secondsLeft秒後に再試行できます。'
        : '$secondsLeft秒後に再試行できます。';

    return Container(
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12.0),
        border: Border.all(color: colorScheme.error.withValues(alpha: 0.4)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.lock_clock, color: colorScheme.onErrorContainer),
              const SizedBox(width: 8.0),
              Expanded(
                child: Text(
                  '認証がロックされています',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8.0),
          Text(
            '確認コードを$verificationMaxAttempts回連続で誤入力しました。\n$label',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
          ),
          const SizedBox(height: 12.0),
          Text(
            _formatDuration(_lockoutRemaining),
            style: Theme.of(context).textTheme.displaySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                  fontWeight: FontWeight.bold,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
        ],
      ),
    );
  }
}
