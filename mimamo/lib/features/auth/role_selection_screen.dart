/// ロール選択画面（ナチュラルグリーンデザイン）。
library;

import 'package:flutter/material.dart';

import '../../core/mimamo_colors.dart';
import '../../services/auth_service.dart';
import 'login_screen.dart';
import 'register_screen.dart';

class RoleSelectionScreen extends StatefulWidget {
  const RoleSelectionScreen({super.key});

  @override
  State<RoleSelectionScreen> createState() => _RoleSelectionScreenState();
}

class _RoleSelectionScreenState extends State<RoleSelectionScreen> {
  UserRole? _selectedRole;

  void _onNext() {
    final role = _selectedRole;
    if (role == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => RegisterScreen(role: role)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MimamoColors.background,
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28.0, vertical: 32.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 20),

              // ── ロゴ / タイトル ───────────────────────────────────
              Center(
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: const BoxDecoration(
                    color: MimamoColors.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.shield_outlined,
                      size: 36, color: MimamoColors.primary),
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'mimamo',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: MimamoColors.primaryDark,
                  letterSpacing: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              const Text(
                '〜 大切な人をそっと見守る 〜',
                style: TextStyle(
                    fontSize: 13, color: MimamoColors.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 36),

              // ── タイトル ──────────────────────────────────────────
              const Text(
                'どちらのご利用ですか？',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: MimamoColors.textPrimary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              const Text(
                'あとから変更することはできません',
                style: TextStyle(
                    fontSize: 13, color: MimamoColors.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),

              // ── Watcher カード ────────────────────────────────────
              _RoleCard(
                icon: Icons.favorite_outline,
                title: '見守る',
                subtitle: '遠くにいる家族の\n安否を確認したい方',
                selected: _selectedRole == UserRole.watcher,
                onTap: () =>
                    setState(() => _selectedRole = UserRole.watcher),
              ),
              const SizedBox(height: 14),

              // ── Watchee カード ────────────────────────────────────
              _RoleCard(
                icon: Icons.elderly,
                title: '見守られる',
                subtitle: '家族に自分の\n安否を伝えたい方',
                selected: _selectedRole == UserRole.watchee,
                onTap: () =>
                    setState(() => _selectedRole = UserRole.watchee),
              ),

              const SizedBox(height: 28),

              // ── 次へボタン ────────────────────────────────────────
              FilledButton(
                onPressed: _selectedRole != null ? _onNext : null,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16.0),
                ),
                child: const Text('次へ',
                    style: TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(height: 14),

              // ── ログインリンク ─────────────────────────────────────
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => const LoginScreen()),
                ),
                child: const Text(
                  'すでにアカウントをお持ちの方はログイン',
                  style: TextStyle(color: MimamoColors.primary),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _RoleCard
// ---------------------------------------------------------------------------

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
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(20.0),
        decoration: BoxDecoration(
          color: selected ? MimamoColors.primaryContainer : MimamoColors.surface,
          borderRadius: BorderRadius.circular(18.0),
          border: Border.all(
            color: selected ? MimamoColors.primary : MimamoColors.border,
            width: selected ? 2.0 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: selected
                  ? MimamoColors.primary.withValues(alpha: 0.12)
                  : MimamoColors.shadow,
              blurRadius: selected ? 10 : 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            // アイコン
            Container(
              width: 52.0,
              height: 52.0,
              decoration: BoxDecoration(
                color: selected
                    ? MimamoColors.primary
                    : MimamoColors.surfaceVariant,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 26.0,
                color: selected ? Colors.white : MimamoColors.textSecondary,
              ),
            ),
            const SizedBox(width: 18.0),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 17.0,
                      fontWeight: FontWeight.bold,
                      color: selected
                          ? MimamoColors.primaryDark
                          : MimamoColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4.0),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 13.0,
                      color: MimamoColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              const Icon(Icons.check_circle,
                  color: MimamoColors.primary, size: 22.0),
          ],
        ),
      ),
    );
  }
}
