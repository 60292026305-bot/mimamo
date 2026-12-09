/// ユーザー登録画面。
///
/// メールアドレス＋パスワード、または電話番号（E.164形式）での
/// アカウント登録に対応する。
/// フォームバリデーションはリアルタイムでインラインエラーを表示する。
///
/// Requirements 2.2, 2.5, 2.6 に基づく。
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/validators.dart';
import '../../services/auth_service.dart';
import 'auth_provider.dart';
import 'verify_code_screen.dart';

/// ユーザー登録画面。
///
/// [role] に応じたウェルカムメッセージを表示し、
/// メール / 電話番号の切り替えタブを提供する。
class RegisterScreen extends ConsumerStatefulWidget {
  /// 選択されたロール（Watcher または Watchee）。
  final UserRole role;

  const RegisterScreen({
    super.key,
    required this.role,
  });

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen>
    with SingleTickerProviderStateMixin {
  // ────────────────────────────────────────
  // タブ管理
  // ────────────────────────────────────────

  late final TabController _tabController;

  /// true = メール認証モード、false = 電話番号認証モード。
  bool _isEmailMode = true;

  // ────────────────────────────────────────
  // フォームキー
  // ────────────────────────────────────────

  final _emailFormKey = GlobalKey<FormState>();
  final _phoneFormKey = GlobalKey<FormState>();

  // ────────────────────────────────────────
  // テキストコントローラー
  // ────────────────────────────────────────

  final _displayNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _phoneController = TextEditingController();

  // ────────────────────────────────────────
  // バリデーション状態（リアルタイム）
  // ────────────────────────────────────────

  String? _displayNameError;
  String? _emailError;
  String? _passwordError;
  String? _confirmPasswordError;
  String? _phoneError;

  /// パスワードの表示/非表示トグル。
  bool _passwordObscured = true;
  bool _confirmPasswordObscured = true;

  // ────────────────────────────────────────
  // ライフサイクル
  // ────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      setState(() {
        _isEmailMode = _tabController.index == 0;
      });
    });

    // リアルタイムバリデーション: 入力があるたびにエラーを更新する
    _displayNameController.addListener(_validateDisplayNameField);
    _emailController.addListener(_validateEmailField);
    _passwordController.addListener(_validatePasswordField);
    _confirmPasswordController.addListener(_validateConfirmPasswordField);
    _phoneController.addListener(_validatePhoneField);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _displayNameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  // ────────────────────────────────────────
  // リアルタイムバリデーション
  // ────────────────────────────────────────

  void _validateDisplayNameField() {
    if (_displayNameController.text.isEmpty) {
      if (_displayNameError != null) setState(() => _displayNameError = null);
      return;
    }
    final error = _displayNameController.text.trim().isEmpty
        ? 'お名前を入力してください。'
        : null;
    if (error != _displayNameError) {
      setState(() => _displayNameError = error);
    }
  }

  void _validateEmailField() {
    if (_emailController.text.isEmpty) {
      if (_emailError != null) setState(() => _emailError = null);
      return;
    }
    final error = validateEmail(_emailController.text);
    if (error != _emailError) {
      setState(() => _emailError = error);
    }
  }

  void _validatePasswordField() {
    if (_passwordController.text.isEmpty) {
      if (_passwordError != null) setState(() => _passwordError = null);
      _validateConfirmPasswordField();
      return;
    }
    final error = validatePassword(_passwordController.text);
    if (error != _passwordError) {
      setState(() => _passwordError = error);
    }
    _validateConfirmPasswordField();
  }

  void _validateConfirmPasswordField() {
    final confirm = _confirmPasswordController.text;
    if (confirm.isEmpty) {
      if (_confirmPasswordError != null) {
        setState(() => _confirmPasswordError = null);
      }
      return;
    }
    final error = confirm != _passwordController.text
        ? 'パスワードが一致しません。'
        : null;
    if (error != _confirmPasswordError) {
      setState(() => _confirmPasswordError = error);
    }
  }

  void _validatePhoneField() {
    if (_phoneController.text.isEmpty) {
      if (_phoneError != null) setState(() => _phoneError = null);
      return;
    }
    final error = validatePhoneNumber(_phoneController.text);
    if (error != _phoneError) {
      setState(() => _phoneError = error);
    }
  }

  // ────────────────────────────────────────
  // 送信バリデーション（全フィールドチェック）
  // ────────────────────────────────────────

  bool _validateAll() {
    final nameError = _displayNameController.text.trim().isEmpty
        ? 'お名前を入力してください。'
        : null;

    if (_isEmailMode) {
      final emailError = validateEmail(_emailController.text);
      final passwordError = validatePassword(_passwordController.text);
      final confirmError = _confirmPasswordController.text.isEmpty
          ? 'パスワード（確認）を入力してください。'
          : (_confirmPasswordController.text != _passwordController.text
              ? 'パスワードが一致しません。'
              : null);

      setState(() {
        _displayNameError = nameError;
        _emailError = emailError;
        _passwordError = passwordError;
        _confirmPasswordError = confirmError;
      });

      return nameError == null &&
          emailError == null &&
          passwordError == null &&
          confirmError == null;
    } else {
      final phoneError = validatePhoneNumber(_phoneController.text);
      setState(() {
        _displayNameError = nameError;
        _phoneError = phoneError;
      });
      return nameError == null && phoneError == null;
    }
  }

  // ────────────────────────────────────────
  // 登録アクション
  // ────────────────────────────────────────

  Future<void> _onRegister() async {
    if (!_validateAll()) return;

    final notifier = ref.read(authNotifierProvider.notifier);

    if (_isEmailMode) {
      await notifier.registerWithEmail(
        email: _emailController.text.trim(),
        password: _passwordController.text,
        role: widget.role,
        displayName: _displayNameController.text.trim(),
      );
    } else {
      await notifier.registerWithPhone(
        phoneNumber: _phoneController.text.trim(),
        password: _passwordController.text,
        role: widget.role,
        displayName: _displayNameController.text.trim(),
      );
    }
  }

  // ────────────────────────────────────────
  // 状態変化の監視（画面遷移・エラー表示）
  // ────────────────────────────────────────

  void _handleAuthState(AuthFlowState state) {
    if (state is AuthFlowSuccess) {
      // 登録成功: displayName を Firestore に保存する
      _saveDisplayName();
      ref.read(authNotifierProvider.notifier).reset();
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else if (state is AuthFlowAwaitingCode) {
      // 電話番号認証: コード入力画面へ遷移（displayName を渡す）
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VerifyCodeScreen(
            role: widget.role,
            pendingDisplayName: _displayNameController.text.trim(),
          ),
        ),
      );
      ref.read(authNotifierProvider.notifier).reset();
    } else if (state is AuthFlowError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(state.message),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
      ref.read(authNotifierProvider.notifier).reset();
    } else if (state is AuthFlowLockedOut) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VerifyCodeScreen(
            role: widget.role,
            initialLockedUntil: state.lockedUntil,
            pendingDisplayName: _displayNameController.text.trim(),
          ),
        ),
      );
      ref.read(authNotifierProvider.notifier).reset();
    }
  }

  /// Firebase Auth のカレントユーザーの displayName を Firestore に保存する。
  Future<void> _saveDisplayName() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final name = _displayNameController.text.trim();
    if (uid == null || name.isEmpty) return;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .update({'displayName': name});
    } catch (e) {
      // displayName 保存の失敗はサイレントに無視する
      debugPrint('[RegisterScreen] displayName 保存失敗: $e');
    }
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
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('アカウント作成'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'メールアドレス'),
            Tab(text: '電話番号'),
          ],
        ),
      ),
      body: SafeArea(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildEmailForm(isLoading, colorScheme),
            _buildPhoneForm(isLoading, colorScheme),
          ],
        ),
      ),
    );
  }

  // ────────────────────────────────────────
  // 共通: 名前入力フィールド
  // ────────────────────────────────────────

  Widget _buildDisplayNameField(bool isLoading) {
    return TextField(
      controller: _displayNameController,
      decoration: InputDecoration(
        labelText: 'お名前（表示名）',
        hintText: '例：田中 太郎',
        prefixIcon: const Icon(Icons.person_outline),
        border: const OutlineInputBorder(),
        errorText: _displayNameError,
        errorMaxLines: 2,
        helperText: '見守る方に表示される名前です',
      ),
      keyboardType: TextInputType.name,
      textInputAction: TextInputAction.next,
      textCapitalization: TextCapitalization.words,
      enabled: !isLoading,
    );
  }

  // ────────────────────────────────────────
  // メール登録フォーム
  // ────────────────────────────────────────

  Widget _buildEmailForm(bool isLoading, ColorScheme colorScheme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
      child: Form(
        key: _emailFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildRoleChip(colorScheme),
            const SizedBox(height: 28.0),

            // 名前
            _buildDisplayNameField(isLoading),
            const SizedBox(height: 20.0),

            // メールアドレス
            TextField(
              controller: _emailController,
              decoration: InputDecoration(
                labelText: 'メールアドレス',
                hintText: 'example@mail.com',
                prefixIcon: const Icon(Icons.email_outlined),
                border: const OutlineInputBorder(),
                errorText: _emailError,
                errorMaxLines: 2,
              ),
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              enabled: !isLoading,
            ),
            const SizedBox(height: 20.0),

            // パスワード
            TextField(
              controller: _passwordController,
              decoration: InputDecoration(
                labelText: 'パスワード',
                hintText: '8〜128文字（大文字・小文字・数字を含む）',
                prefixIcon: const Icon(Icons.lock_outline),
                border: const OutlineInputBorder(),
                errorText: _passwordError,
                errorMaxLines: 3,
                suffixIcon: IconButton(
                  icon: Icon(
                    _passwordObscured
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () =>
                      setState(() => _passwordObscured = !_passwordObscured),
                  tooltip: _passwordObscured ? 'パスワードを表示' : 'パスワードを非表示',
                ),
              ),
              obscureText: _passwordObscured,
              textInputAction: TextInputAction.next,
              enabled: !isLoading,
            ),
            const SizedBox(height: 20.0),

            // パスワード（確認）
            TextField(
              controller: _confirmPasswordController,
              decoration: InputDecoration(
                labelText: 'パスワード（確認）',
                hintText: '同じパスワードをもう一度入力',
                prefixIcon: const Icon(Icons.lock_outline),
                border: const OutlineInputBorder(),
                errorText: _confirmPasswordError,
                errorMaxLines: 2,
                suffixIcon: IconButton(
                  icon: Icon(
                    _confirmPasswordObscured
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () => setState(
                      () => _confirmPasswordObscured = !_confirmPasswordObscured),
                  tooltip:
                      _confirmPasswordObscured ? 'パスワードを表示' : 'パスワードを非表示',
                ),
              ),
              obscureText: _confirmPasswordObscured,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => isLoading ? null : _onRegister(),
              enabled: !isLoading,
            ),
            const SizedBox(height: 32.0),

            // 登録ボタン
            FilledButton(
              onPressed: isLoading ? null : _onRegister,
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
                  : const Text('アカウントを作成する'),
            ),
          ],
        ),
      ),
    );
  }

  // ────────────────────────────────────────
  // 電話番号登録フォーム
  // ────────────────────────────────────────

  Widget _buildPhoneForm(bool isLoading, ColorScheme colorScheme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
      child: Form(
        key: _phoneFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildRoleChip(colorScheme),
            const SizedBox(height: 28.0),

            // 名前
            _buildDisplayNameField(isLoading),
            const SizedBox(height: 20.0),

            // 電話番号
            TextField(
              controller: _phoneController,
              decoration: InputDecoration(
                labelText: '電話番号（国際形式）',
                hintText: '+819012345678',
                prefixIcon: const Icon(Icons.phone_outlined),
                border: const OutlineInputBorder(),
                helperText: '「+」から始まる国際番号形式で入力してください',
                errorText: _phoneError,
                errorMaxLines: 2,
              ),
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[+0-9]')),
              ],
              onSubmitted: (_) => isLoading ? null : _onRegister(),
              enabled: !isLoading,
            ),
            const SizedBox(height: 16.0),

            // 説明文
            Container(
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
                      'SMS（ショートメッセージ）で6桁の確認コードを送ります。\n入力後にアカウントの設定が完了します。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32.0),

            // 登録ボタン
            FilledButton(
              onPressed: isLoading ? null : _onRegister,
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
                  : const Text('確認コードを送る'),
            ),
          ],
        ),
      ),
    );
  }

  // ────────────────────────────────────────
  // 共通ウィジェット
  // ────────────────────────────────────────

  Widget _buildRoleChip(ColorScheme colorScheme) {
    final label = widget.role == UserRole.watcher
        ? '見守る側（Watcher）'
        : '見守られる側（Watchee）';
    final icon =
        widget.role == UserRole.watcher ? Icons.favorite_outline : Icons.elderly;

    return Row(
      children: [
        Chip(
          avatar: Icon(icon, size: 18.0),
          label: Text(label),
          backgroundColor: colorScheme.primaryContainer,
          labelStyle: TextStyle(color: colorScheme.onPrimaryContainer),
        ),
      ],
    );
  }
}
