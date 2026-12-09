/// ロール選択画面。
///
/// ユーザーが初めてアプリを開いたときに表示される画面。
/// 「見守る（Watcher）」または「見守られる（Watchee）」を選択させる。
///
/// Requirements 2.1 に基づく。
library;

import 'package:flutter/material.dart';

import '../../services/auth_service.dart';
import 'login_screen.dart';
import 'register_screen.dart';

/// ロール選択画面。
///
/// 2 つの大きなカードボタンでロールを選択させる。
/// 選択後は [RegisterScreen] へ遷移する。
class RoleSelectionScreen extends StatefulWidget {
  const RoleSelectionScreen({super.key});

  @override
  State<RoleSelectionScreen> createState() => _RoleSelectionScreenState();
}

class _RoleSelectionScreenState extends State<RoleSelectionScreen> {
  UserRole? _selectedRole;

  void _selectRole(UserRole role) {
    setState(() {
      _selectedRole = role;
    });
  }

  void _onNext() {
    final role = _selectedRole;
    if (role == null) return;

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RegisterScreen(role: role),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('mimamo'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── タイトル・説明 ──────────────────────────────────────
              Text(
                'どちらのご利用ですか？',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8.0),
              Text(
                'あなたの役割を選んでください。\nあとから変更することはできません。',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 40.0),

              // ── Watcher カード ──────────────────────────────────────
              _RoleCard(
                icon: Icons.favorite_outline,
                title: '見守る',
                subtitle: '遠くにいる家族の\n安否を確認したい方',
                selected: _selectedRole == UserRole.watcher,
                onTap: () => _selectRole(UserRole.watcher),
              ),
              const SizedBox(height: 16.0),

              // ── Watchee カード ─────────────────────────────────────
              _RoleCard(
                icon: Icons.elderly,
                title: '見守られる',
                subtitle: '家族に自分の\n安否を伝えたい方',
                selected: _selectedRole == UserRole.watchee,
                onTap: () => _selectRole(UserRole.watchee),
              ),
              const Spacer(),

              // ── 次へボタン ────────────────────────────────────────
              FilledButton(
                onPressed: _selectedRole != null ? _onNext : null,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16.0),
                  textStyle: const TextStyle(
                    fontSize: 16.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                child: const Text('次へ'),
              ),
              const SizedBox(height: 12.0),

              // ── ログインへのリンク（既存ユーザー向け） ────────────
              TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const LoginScreen(),
                    ),
                  );
                },
                child: const Text('すでにアカウントをお持ちの方はログイン'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _RoleCard（内部ウィジェット）
// ---------------------------------------------------------------------------

/// ロール選択カードウィジェット。
class _RoleCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _RoleCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.primaryContainer
              : colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16.0),
          border: Border.all(
            color: selected ? colorScheme.primary : Colors.transparent,
            width: 2.0,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Row(
            children: [
              // アイコン
              Container(
                width: 56.0,
                height: 56.0,
                decoration: BoxDecoration(
                  color: selected
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: 28.0,
                  color: selected
                      ? colorScheme.onPrimary
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 20.0),
              // テキスト
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: selected
                                ? colorScheme.onPrimaryContainer
                                : colorScheme.onSurface,
                          ),
                    ),
                    const SizedBox(height: 4.0),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: selected
                                ? colorScheme.onPrimaryContainer
                                    .withValues(alpha: 0.8)
                                : colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              // 選択チェック
              if (selected)
                Icon(
                  Icons.check_circle,
                  color: colorScheme.primary,
                  size: 24.0,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
