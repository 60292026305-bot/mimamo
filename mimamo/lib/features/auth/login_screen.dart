/// ログイン画面。
///
/// 既存ユーザー向けのログインUI:
/// - メールアドレス + パスワード
/// - 電話番号 + パスワード（SMS認証コード → VerifyCodeScreen）
///
/// 新規登録は RoleSelectionScreen から行う。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/validators.dart';
import 'auth_provider.dart';
import 'verify_code_screen.dart';

/// ログイン画面。
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  /// true = メールモード、false = 電話番号モード。
  bool _isEmailMode = true;

  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();

  String? _emailError;
  String? _phoneError;
  String? _passwordError;

  bool _passwordObscured = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      setState(() => _isEmailMode = _tabController.index == 0);
    });
    _emailController.addListener(_validateEmailField);
    _phoneController.addListener(_validatePhoneField);
    _passwordController.addListener(_validatePasswordField);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  // ────────────────────────────────────────
  // リアルタイムバリデーション
  // ────────────────────────────────────────

  void _validateEmailField() {
    if (_emailController.text.isEmpty) {
      if (_emailError != null) setState(() => _emailError = null);
      return;
    }
    final error = validateEmail(_emailController.text);
    if (error != _emailError) setState(() => _emailError = error);
  }

  void _validatePhoneField() {
    if (_phoneController.text.isEmpty) {
      if (_phoneError != null) setState(() => _phoneError = null);
      return;
    }
    final error = validatePhoneNumber(_phoneController.text);
    if (error != _phoneError) setState(() => _phoneError = error);
  }

  void _validatePasswordField() {
    if (_passwordController.text.isEmpty) {
      if (_passwordError != null) setState(() => _passwordError = null);
      return;
    }
    final error = validatePassword(_passwordController.text);
    if (error != _passwordError) setState(() => _passwordError = error);
  }

  // ────────────────────────────────────────
  // ログインアクション
  // ────────────────────────────────────────

  Future<void> _onLogin() async {
    final notifier = ref.read(authNotifierProvider.notifier);

    if (_isEmailMode) {
      final emailError = validateEmail(_emailController.text);
      final passwordError = validatePassword(_passwordController.text);
      setState(() {
        _emailError = emailError;
        _passwordError = passwordError;
      });
      if (emailError != null || passwordError != null) return;

      await notifier.loginWithEmail(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
    } else {
      final phoneError = validatePhoneNumber(_phoneController.text);
      final passwordError = validatePassword(_passwordController.text);
      setState(() {
        _phoneError = phoneError;
        _passwordError = passwordError;
      });
      if (phoneError != null || passwordError != null) return;

      await notifier.loginWithPhone(
        phoneNumber: _phoneController.text.trim(),
        password: _passwordController.text,
      );
    }
  }

  // ────────────────────────────────────────
  // 状態変化の監視
  // ────────────────────────────────────────

  void _handleAuthState(AuthFlowState state) {
    if (state is AuthFlowSuccess) {
      // ログイン成功: authStateChanges が発火し AppRootScreen が
      // ロール別ホーム画面へ自動遷移する
      ref.read(authNotifierProvider.notifier).reset();
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else if (state is AuthFlowAwaitingCode) {
      // 電話番号ログイン: SMS認証コード入力画面へ
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const VerifyCodeScreen(),
        ),
      );
      ref.read(authNotifierProvider.notifier).reset();
    } else if (state is AuthFlowError) {
      _showErrorSnackBar(state.message);
      ref.read(authNotifierProvider.notifier).reset();
    } else if (state is AuthFlowLockedOut) {
      final remainingMin =
          state.lockedUntil.difference(DateTime.now()).inMinutes + 1;
      _showErrorSnackBar(
          'ログイン試行がロックされています。約$remainingMin分後に再試行してください。');
      ref.read(authNotifierProvider.notifier).reset();
    }
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Theme.of(context).colorScheme.error,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ),
    );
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
        title: const Text('ログイン'),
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
  // パスワードフィールド（共通）
  // ────────────────────────────────────────

  Widget _buildPasswordField(bool isLoading) {
    return TextField(
      controller: _passwordController,
      decoration: InputDecoration(
        labelText: 'パスワード',
        prefixIcon: const Icon(Icons.lock_outline),
        border: const OutlineInputBorder(),
        errorText: _passwordError,
        errorMaxLines: 2,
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
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => isLoading ? null : _onLogin(),
      enabled: !isLoading,
    );
  }

  // ────────────────────────────────────────
  // メールログインフォーム
  // ────────────────────────────────────────

  Widget _buildEmailForm(bool isLoading, ColorScheme colorScheme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.login_outlined,
                  size: 36, color: colorScheme.onPrimaryContainer),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'メールアドレスでログイン',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 32),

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
          const SizedBox(height: 20),

          _buildPasswordField(isLoading),
          const SizedBox(height: 32),

          FilledButton(
            onPressed: isLoading ? null : _onLogin,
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
                : const Text('ログインする'),
          ),
          const SizedBox(height: 16),

          // 新規登録への案内
          TextButton(
            onPressed: isLoading
                ? null
                : () => Navigator.of(context).pop(),
            child: const Text('アカウントをお持ちでない場合は新規登録へ'),
          ),
        ],
      ),
    );
  }

  // ────────────────────────────────────────
  // 電話番号ログインフォーム
  // ────────────────────────────────────────

  Widget _buildPhoneForm(bool isLoading, ColorScheme colorScheme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.phone_iphone_outlined,
                  size: 36, color: colorScheme.onPrimaryContainer),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            '電話番号でログイン',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'SMS（ショートメッセージ）で6桁の確認コードを送ります。',
            style: TextStyle(
                fontSize: 13, color: colorScheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 32),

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
            textInputAction: TextInputAction.next,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[+0-9]')),
            ],
            enabled: !isLoading,
          ),
          const SizedBox(height: 20),

          _buildPasswordField(isLoading),
          const SizedBox(height: 32),

          FilledButton(
            onPressed: isLoading ? null : _onLogin,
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
          const SizedBox(height: 16),

          // 新規登録への案内
          TextButton(
            onPressed: isLoading
                ? null
                : () => Navigator.of(context).pop(),
            child: const Text('アカウントをお持ちでない場合は新規登録へ'),
          ),
        ],
      ),
    );
  }
}
