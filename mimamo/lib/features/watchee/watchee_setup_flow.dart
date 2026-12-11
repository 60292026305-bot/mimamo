/// Watchee初期設定フロー。
///
/// ロール選択 → アカウント作成 → 地域設定（3画面以内）。
/// OS権限ダイアログ前に許可の目的を日本語で説明する。
///
/// 参照要件: Requirements 8.1, 8.2, 8.3, 9.1, 9.2, 9.3
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/mimamo_colors.dart';
import '../../core/providers.dart';
import '../auth/role_selection_screen.dart';
import '../region/region_setup_screen.dart';
import '../watcher/watcher_home_screen.dart';
import 'watchee_home_screen.dart';

// ---------------------------------------------------------------------------
// SetupStep
// ---------------------------------------------------------------------------

/// 初期設定のステップ。
enum SetupStep {
  permissionExplanation, // 権限説明画面
  regionSetup,           // 地域設定画面（アカウント作成はauth側で処理）
  complete,
}

// ---------------------------------------------------------------------------
// WatcheeSetupFlow
// ---------------------------------------------------------------------------

/// Watchee 初期設定フロー。
///
/// 使い方:
/// 1. ロール選択 → RegisterScreen → (認証後) → この画面へ遷移
/// 2. 権限説明 → OS権限ダイアログ → 地域設定 → ホーム
class WatcheeSetupFlow extends ConsumerStatefulWidget {
  const WatcheeSetupFlow({super.key});

  @override
  ConsumerState<WatcheeSetupFlow> createState() => _WatcheeSetupFlowState();
}

class _WatcheeSetupFlowState extends ConsumerState<WatcheeSetupFlow> {
  SetupStep _step = SetupStep.permissionExplanation;
  bool _checkingSetup = true;

  String get _watcheeId =>
      FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    // リロード時に初期設定済みかチェックして直接ホームへ飛ぶ
    _checkSetupComplete();
  }

  /// Firestore で初期設定が完了済みかチェックする。
  ///
  /// safetyStatus が 'no_region' 以外（= 地域設定済み）か、
  /// monitoringActive が true の場合は設定済みとみなす。
  Future<void> _checkSetupComplete() async {
    if (_watcheeId.isEmpty) {
      if (mounted) setState(() => _checkingSetup = false);
      return;
    }
    try {
      final doc = await FirebaseFirestore.instance
          .collection('watchees')
          .doc(_watcheeId)
          .get();
      if (!mounted) return;
      if (doc.exists) {
        final data = doc.data()!;
        final status = data['safetyStatus'] as String? ?? 'no_region';
        final hasRegion = data['region'] != null;
        final monitoringActive = data['monitoringActive'] as bool? ?? false;
        // 地域設定済み、または一度でもモニタリングが有効化された場合は完了とみなす
        if (status != 'no_region' || hasRegion || monitoringActive) {
          setState(() {
            _step = SetupStep.complete;
            _checkingSetup = false;
          });
          return;
        }
      }
    } catch (e) {
      debugPrint('[WatcheeSetupFlow] setup チェックエラー（無視）: $e');
    }
    if (mounted) setState(() => _checkingSetup = false);
  }

  // -------------------------------------------------------------------------
  // 権限リクエスト
  // -------------------------------------------------------------------------

  Future<void> _requestPermission() async {
    // FCM の通知権限をリクエスト（iOS/Android 共通）
    final settings = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    // ignore: unused_local_variable
    final granted =
        settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;

    setState(() {

      _step = SetupStep.regionSetup;
    });
  }

  // -------------------------------------------------------------------------
  // ビルド
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // 初期設定チェック中はローディングを表示する
    if (_checkingSetup) {
      return const Scaffold(
          body: Center(child: CircularProgressIndicator()));
    }

    switch (_step) {
      case SetupStep.permissionExplanation:
        return _PermissionExplanationScreen(
          onAllow: _requestPermission,
          onSkip: () => setState(() => _step = SetupStep.regionSetup),
        );

      case SetupStep.regionSetup:
        if (_watcheeId.isEmpty) {
          return const Center(child: Text('ログインが必要です'));
        }
        return RegionSetupScreen(
          watcheeId: _watcheeId,
          onComplete: () => setState(() => _step = SetupStep.complete),
        );

      case SetupStep.complete:
        return const WatcheeHomeScreen();
    }
  }
}

// ---------------------------------------------------------------------------
// _PermissionExplanationScreen
// ---------------------------------------------------------------------------

/// OS権限ダイアログ前に表示する許可目的説明画面。
///
/// 中学卒業程度の日本語でわかりやすく説明する（Requirements 9.1）。
class _PermissionExplanationScreen extends StatelessWidget {
  final VoidCallback onAllow;
  final VoidCallback onSkip;

  const _PermissionExplanationScreen({
    required this.onAllow,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: MimamoColors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 20),
              Center(
                child: Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(
                    color: MimamoColors.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.notifications_active_outlined,
                      size: 48, color: MimamoColors.primary),
                ),
              ),
              const SizedBox(height: 32),
              Text(
                'お知らせの許可について',
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              const Text(
                'mimamoは、あなたの安否を家族にお知らせするために、'
                '「通知の許可」をお願いしています。\n\n'
                'この許可があることで、家族があなたの様子を確認できるようになります。'
                '許可しなくても引き続きご利用いただけますが、一部の機能が使えなくなります。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, height: 1.6),
              ),
              const SizedBox(height: 48),
              FilledButton(
                onPressed: onAllow,
                style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16)),
                child: const Text('許可する', style: TextStyle(fontSize: 16)),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: onSkip,
                child: const Text('今は許可しない'),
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
// アプリのルートエントリポイント（ロール別ホーム振り分け）
// ---------------------------------------------------------------------------

/// Firestore から uid に対応するロール文字列を取得する FutureProvider。
///
/// 未ログイン時は null、ドキュメント未存在時は 'watchee' をデフォルトとして返す。
final _userRoleProvider = FutureProvider.autoDispose<String?>((ref) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return null;

  final doc = await FirebaseFirestore.instance
      .collection('users')
      .doc(user.uid)
      .get();
  if (!doc.exists) return 'watchee';
  return doc.data()?['role'] as String? ?? 'watchee';
});

/// Firebase Auth の状態とロールに応じてホーム画面を返すウィジェット。
///
/// - 未ログイン → [RoleSelectionScreen]
/// - ログイン済み + role == 'watcher' → [WatcherHomeScreen]
/// - ログイン済み + role == 'watchee' → [WatcheeSetupFlow]
class AppRootScreen extends ConsumerWidget {
  const AppRootScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, authSnapshot) {
        // 認証状態の確認中はローディングを表示する。
        // Web リロード時に一時的に null が流れるのを防ぐため、
        // waiting 状態ではロール選択画面へ遷移しない。
        if (authSnapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
              body: Center(child: CircularProgressIndicator()));
        }

        final user = authSnapshot.data;

        // authStateChanges が none（初期値）の場合も待機する。
        // Web では Firebase の初期化完了前に none が一瞬流れることがある。
        if (authSnapshot.connectionState == ConnectionState.none) {
          return const Scaffold(
              body: Center(child: CircularProgressIndicator()));
        }

        if (user == null) {
          // 明示的に「未ログイン」と確定した場合のみロール選択へ
          return const RoleSelectionScreen();
        }

        // ログイン済み → Firestore からロールを取得して振り分け
        return _RoleRouter(uid: user.uid);
      },
    );
  }
}

/// Firestore のロールを取得してホーム画面へルーティングするウィジェット。
class _RoleRouter extends ConsumerWidget {
  final String uid;
  const _RoleRouter({required this.uid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roleAsync = ref.watch(_userRoleProvider);

    return roleAsync.when(
      loading: () => const Scaffold(
          body: Center(child: CircularProgressIndicator())),
      error: (e, _) {
        // Req 10.5: 初回ネットワーク未接続 / キャッシュなしの場合の専用表示
        final isOfflineError = e.toString().contains('unavailable') ||
            e.toString().contains('network') ||
            e.toString().contains('connection');
        return Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isOfflineError ? Icons.wifi_off : Icons.error_outline,
                    size: 56,
                    color: isOfflineError ? Colors.orange : Colors.red,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    isOfflineError
                        ? 'ネットワークに接続してください'
                        : '接続エラーが発生しました。',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isOfflineError
                        ? 'mimamo の起動にはインターネット接続が必要です。\nWi-Fi またはモバイルデータをオンにしてください。'
                        : 'サーバーへの接続に失敗しました。',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14, color: Colors.grey),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: () => ref.invalidate(_userRoleProvider),
                    icon: const Icon(Icons.refresh),
                    label: const Text('再試行'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
      data: (role) {
        // FCM トークンを登録（ログイン直後に一度だけ実行）
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ref.read(notificationServiceProvider).registerToken();
        });

        if (role == 'watcher') {
          return WatcherHomeScreen(watcherId: uid);
        }
        // watchee または不明なロール
        return const WatcheeSetupFlow();
      },
    );
  }
}
