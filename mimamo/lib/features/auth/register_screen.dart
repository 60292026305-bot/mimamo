/// ユーザー登録画面（ナチュラルグリーンデザイン）。
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/mimamo_colors.dart';
import '../../core/mimamo_form_widgets.dart';
import '../../core/validators.dart';
import '../../services/auth_service.dart';
import 'auth_provider.dart';
import 'verify_code_screen.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  final UserRole role;

  const RegisterScreen({super.key, required this.role});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _isEmailMode = true;

  final _displayNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _phoneController = TextEditingController();

  String? _displayNameError;
  String? _emailError;
  String? _passwordError;
  String? _confirmPasswordError;
  String? _phoneError;

  bool _passwordObscured = true;
  bool _confirmPasswordObscured = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      setState(() => _isEmailMode = _tabController.index == 0);
    });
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

  void _validateDisplayNameField() {
    if (_displayNameController.text.isEmpty) {
      if (_displayNameError != null) setState(() => _displayNameError = null);
      return;
    }
    final e = _displayNameController.text.trim().isEmpty
        ? 'お名前を入力してください。'
        : null;
    if (e != _displayNameError) setState(() => _displayNameError = e);
  }

  void _validateEmailField() {
    if (_emailController.text.isEmpty) {
      if (_emailError != null) setState(() => _emailError = null);
      return;
    }
    final e = validateEmail(_emailController.text);
    if (e != _emailError) setState(() => _emailError = e);
  }

  void _validatePasswordField() {
    if (_passwordController.text.isEmpty) {
      if (_passwordError != null) setState(() => _passwordError = null);
      _validateConfirmPasswordField();
      return;
    }
    final e = validatePassword(_passwordController.text);
    if (e != _passwordError) setState(() => _passwordError = e);
    _validateConfirmPasswordField();
  }

  void _validateConfirmPasswordField() {
    final c = _confirmPasswordController.text;
    if (c.isEmpty) {
      if (_confirmPasswordError != null) {
        setState(() => _confirmPasswordError = null);
      }
      return;
    }
    final e = c != _passwordController.text ? 'パスワードが一致しません。' : null;
    if (e != _confirmPasswordError) setState(() => _confirmPasswordError = e);
  }

  void _validatePhoneField() {
    if (_phoneController.text.isEmpty) {
      if (_phoneError != null) setState(() => _phoneError = null);
      return;
    }
    final e = validatePhoneNumber(_phoneController.text);
    if (e != _phoneError) setState(() => _phoneError = e);
  }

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

  void _handleAuthState(AuthFlowState state) {
    if (state is AuthFlowSuccess) {
      _saveDisplayName();
      ref.read(authNotifierProvider.notifier).reset();
      Navigator.of(context).popUntil((r) => r.isFirst);
    } else if (state is AuthFlowAwaitingCode) {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => VerifyCodeScreen(
          role: widget.role,
          pendingDisplayName: _displayNameController.text.trim(),
        ),
      ));
      ref.read(authNotifierProvider.notifier).reset();
    } else if (state is AuthFlowError) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(state.message),
        backgroundColor: MimamoColors.alertDanger,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ));
      ref.read(authNotifierProvider.notifier).reset();
    } else if (state is AuthFlowLockedOut) {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => VerifyCodeScreen(
          role: widget.role,
          initialLockedUntil: state.lockedUntil,
          pendingDisplayName: _displayNameController.text.trim(),
        ),
      ));
      ref.read(authNotifierProvider.notifier).reset();
    }
  }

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

    return Scaffold(
      backgroundColor: MimamoColors.background,
      appBar: AppBar(
        title: const Text('アカウント作成'),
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

  Widget _buildRoleChip() {
    final label = widget.role == UserRole.watcher
        ? '見守る側（Watcher）'
        : '見守られる側（Watchee）';
    final icon =
        widget.role == UserRole.watcher ? Icons.favorite_outline : Icons.elderly;
    return Row(children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: MimamoColors.primaryContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16, color: MimamoColors.primaryDark),
          const SizedBox(width: 6),
          Text(label,
              style: const TextStyle(
                  fontSize: 13,
                  color: MimamoColors.primaryDark,
                  fontWeight: FontWeight.w600)),
        ]),
      ),
    ]);
  }

  Widget _buildDisplayNameField(bool isLoading) {
    return MimamoTextField(
      controller: _displayNameController,
      label: 'お名前（表示名）',
      hint: '例：田中 太郎',
      icon: Icons.person_outline,
      errorText: _displayNameError,
      helperText: '見守る方に表示される名前です',
      enabled: !isLoading,
    );
  }

  Widget _buildEmailForm(bool isLoading) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildRoleChip(),
          const SizedBox(height: 24),
          _buildDisplayNameField(isLoading),
          const SizedBox(height: 16),
          MimamoTextField(
            controller: _emailController,
            label: 'メールアドレス',
            hint: 'example@mail.com',
            icon: Icons.email_outlined,
            errorText: _emailError,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            enabled: !isLoading,
          ),
          const SizedBox(height: 16),
          MimamoTextField(
            controller: _passwordController,
            label: 'パスワード',
            hint: '8〜128文字（大文字・小文字・数字を含む）',
            icon: Icons.lock_outline,
            errorText: _passwordError,
            obscureText: _passwordObscured,
            enabled: !isLoading,
            suffix: IconButton(
              icon: Icon(
                _passwordObscured
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
                color: MimamoColors.textSecondary,
              ),
              onPressed: () =>
                  setState(() => _passwordObscured = !_passwordObscured),
            ),
          ),
          const SizedBox(height: 16),
          MimamoTextField(
            controller: _confirmPasswordController,
            label: 'パスワード（確認）',
            hint: '同じパスワードをもう一度',
            icon: Icons.lock_outline,
            errorText: _confirmPasswordError,
            obscureText: _confirmPasswordObscured,
            enabled: !isLoading,
            onSubmitted: (_) => isLoading ? null : _onRegister(),
            suffix: IconButton(
              icon: Icon(
                _confirmPasswordObscured
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
                color: MimamoColors.textSecondary,
              ),
              onPressed: () => setState(
                  () => _confirmPasswordObscured = !_confirmPasswordObscured),
            ),
          ),
          const SizedBox(height: 28),
          MimamoSubmitButton(
            label: 'アカウントを作成する',
            isLoading: isLoading,
            onPressed: _onRegister,
          ),
        ],
      ),
    );
  }

  Widget _buildPhoneForm(bool isLoading) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildRoleChip(),
          const SizedBox(height: 24),
          _buildDisplayNameField(isLoading),
          const SizedBox(height: 16),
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
            onSubmitted: (_) => isLoading ? null : _onRegister(),
            enabled: !isLoading,
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: MimamoColors.primaryContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline,
                    size: 16, color: MimamoColors.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'SMSで6桁の確認コードを送ります。\n入力後にアカウントの設定が完了します。',
                    style: TextStyle(
                        fontSize: 13,
                        color: MimamoColors.textSecondary,
                        height: 1.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          MimamoSubmitButton(
            label: '確認コードを送る',
            isLoading: isLoading,
            onPressed: _onRegister,
          ),
        ],
      ),
    );
  }
}
