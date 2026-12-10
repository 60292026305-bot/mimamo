/// ログイン画面（ナチュラルグリーンデザイン）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/mimamo_colors.dart';
import '../../core/mimamo_form_widgets.dart';
import '../../core/validators.dart';
import 'auth_provider.dart';
import 'verify_code_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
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

  void _validateEmailField() {
    if (_emailController.text.isEmpty) {
      if (_emailError != null) setState(() => _emailError = null);
      return;
    }
    final e = validateEmail(_emailController.text);
    if (e != _emailError) setState(() => _emailError = e);
  }

  void _validatePhoneField() {
    if (_phoneController.text.isEmpty) {
      if (_phoneError != null) setState(() => _phoneError = null);
      return;
    }
    final e = validatePhoneNumber(_phoneController.text);
    if (e != _phoneError) setState(() => _phoneError = e);
  }

  void _validatePasswordField() {
    if (_passwordController.text.isEmpty) {
      if (_passwordError != null) setState(() => _passwordError = null);
      return;
    }
    final e = validatePassword(_passwordController.text);
    if (e != _passwordError) setState(() => _passwordError = e);
  }

  Future<void> _onLogin() async {
    final notifier = ref.read(authNotifierProvider.notifier);
    if (_isEmailMode) {
      final emailErr = validateEmail(_emailController.text);
      final passErr = validatePassword(_passwordController.text);
      setState(() {
        _emailError = emailErr;
        _passwordError = passErr;
      });
      if (emailErr != null || passErr != null) return;
      await notifier.loginWithEmail(
          email: _emailController.text.trim(),
          password: _passwordController.text);
    } else {
      final phoneErr = validatePhoneNumber(_phoneController.text);
      final passErr = validatePassword(_passwordController.text);
      setState(() {
        _phoneError = phoneErr;
        _passwordError = passErr;
      });
      if (phoneErr != null || passErr != null) return;
      await notifier.loginWithPhone(
          phoneNumber: _phoneController.text.trim(),
          password: _passwordController.text);
    }
  }

  void _handleAuthState(AuthFlowState state) {
    if (state is AuthFlowSuccess) {
      ref.read(authNotifierProvider.notifier).reset();
      Navigator.of(context).popUntil((r) => r.isFirst);
    } else if (state is AuthFlowAwaitingCode) {
      Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => const VerifyCodeScreen()));
      ref.read(authNotifierProvider.notifier).reset();
    } else if (state is AuthFlowError) {
      _showError(state.message);
      ref.read(authNotifierProvider.notifier).reset();
    } else if (state is AuthFlowLockedOut) {
      final min = state.lockedUntil.difference(DateTime.now()).inMinutes + 1;
      _showError('ログイン試行がロックされています。約$min分後に再試行してください。');
      ref.read(authNotifierProvider.notifier).reset();
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: MimamoColors.alertDanger,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authNotifierProvider);
    ref.listen<AuthFlowState>(authNotifierProvider, (_, next) {
      _handleAuthState(next);
    });
    final isLoading = authState is AuthFlowLoading;

    return Scaffold(
      backgroundColor: MimamoColors.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('ログイン'),
        bottom: TabBar(
          controller: _tabController,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          indicatorColor: Colors.white,
          indicatorWeight: 3,
          tabs: const [
            Tab(text: 'メールアドレス'),
            Tab(text: '電話番号'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildEmailForm(isLoading),
          _buildPhoneForm(isLoading),
        ],
      ),
    );
  }

  Widget _buildPasswordField(bool isLoading) {
    return MimamoTextField(
      controller: _passwordController,
      label: 'パスワード',
      hint: 'パスワードを入力',
      icon: Icons.lock_outline,
      errorText: _passwordError,
      obscureText: _passwordObscured,
      enabled: !isLoading,
      onSubmitted: (_) => isLoading ? null : _onLogin(),
      suffix: IconButton(
        icon: Icon(
          _passwordObscured
              ? Icons.visibility_outlined
              : Icons.visibility_off_outlined,
          color: MimamoColors.textSecondary,
          size: 20,
        ),
        onPressed: () =>
            setState(() => _passwordObscured = !_passwordObscured),
      ),
    );
  }

  Widget _buildEmailForm(bool isLoading) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MimamoTextField(
            controller: _emailController,
            label: 'メールアドレス',
            hint: 'example@mail.com',
            icon: Icons.email_outlined,
            errorText: _emailError,
            keyboardType: TextInputType.emailAddress,
            enabled: !isLoading,
            autocorrect: false,
          ),
          const SizedBox(height: 16),
          _buildPasswordField(isLoading),
          const SizedBox(height: 28),
          MimamoSubmitButton(
            label: 'ログイン',
            isLoading: isLoading,
            onPressed: _onLogin,
          ),
          const SizedBox(height: 16),
          TextButton(
            onPressed: isLoading ? null : () => Navigator.of(context).pop(),
            child: const Text('アカウントをお持ちでない場合は新規登録へ',
                style: TextStyle(color: MimamoColors.primary, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _buildPhoneForm(bool isLoading) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MimamoTextField(
            controller: _phoneController,
            label: '電話番号（国際形式）',
            hint: '+819012345678',
            icon: Icons.phone_outlined,
            errorText: _phoneError,
            helperText: '「+」から始まる国際番号形式で入力してください',
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[+0-9]'))
            ],
            enabled: !isLoading,
          ),
          const SizedBox(height: 16),
          _buildPasswordField(isLoading),
          const SizedBox(height: 28),
          MimamoSubmitButton(
            label: '確認コードを送る',
            isLoading: isLoading,
            onPressed: _onLogin,
          ),
        ],
      ),
    );
  }
}
