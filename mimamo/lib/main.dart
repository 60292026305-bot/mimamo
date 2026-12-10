/// mimamoアプリのエントリポイント。
///
/// Firebase・Hive・Riverpod・通知ハンドラを初期化してからアプリを起動する。
library;

import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/mimamo_colors.dart';
import 'core/providers.dart';
import 'features/watchee/watchee_setup_flow.dart';
import 'firebase_options.dart';
import 'repositories/local_cache_repository.dart';
import 'services/notification_service.dart';
import 'services/android_background_service.dart';
import 'services/ios_background_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Firebase 初期化（firebase_options.dart の設定値を使用）
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // FCM バックグラウンドハンドラを登録（main() の最初に呼ぶ必要がある）
  setupBackgroundHandler();

  // Hive ローカルキャッシュを初期化
  await HiveLocalCacheRepository.initialize();

  // プラットフォーム別バックグラウンドサービスを初期化（Web では実行しない）
  if (!kIsWeb) {
    if (Platform.isAndroid) {
      await initializeBackgroundService();
    } else if (Platform.isIOS) {
      await initializeIosBackgroundService();
    }
  }

  runApp(
    const ProviderScope(
      child: MimamoApp(),
    ),
  );
}

/// mimamo アプリのルートウィジェット。
class MimamoApp extends StatefulWidget {
  const MimamoApp({super.key});

  @override
  State<MimamoApp> createState() => _MimamoAppState();
}

class _MimamoAppState extends State<MimamoApp> {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'mimamo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: MimamoColors.primary,
          primary: MimamoColors.primary,
          onPrimary: Colors.white,
          primaryContainer: const Color(0xFFD4E8C2),
          onPrimaryContainer: MimamoColors.primaryDark,
          secondary: MimamoColors.accent,
          onSecondary: Colors.white,
          surface: MimamoColors.surface,
          onSurface: const Color(0xFF1C1C1E),
          surfaceContainerHighest: const Color(0xFFEEEDE8),
          error: MimamoColors.alertDanger,
        ),
        scaffoldBackgroundColor: MimamoColors.background,
        // AppBar テーマ
        appBarTheme: const AppBarTheme(
          backgroundColor: MimamoColors.primaryDark,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: true,
          titleTextStyle: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
          ),
          iconTheme: IconThemeData(color: Colors.white),
        ),
        // カード テーマ
        cardTheme: const CardThemeData(
          elevation: 2,
          shadowColor: MimamoColors.shadow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(16)),
          ),
          color: MimamoColors.surface,
        ),
        // FilledButton テーマ
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: MimamoColors.primary,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(
                horizontal: 24, vertical: 14),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
        ),
        // OutlinedButton テーマ
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: MimamoColors.primary,
            side: const BorderSide(color: MimamoColors.primary, width: 1.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(
                horizontal: 24, vertical: 14),
          ),
        ),
        // TextButton テーマ
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: MimamoColors.primary,
          ),
        ),
        // FloatingActionButton テーマ
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: MimamoColors.primary,
          foregroundColor: Colors.white,
          shape: StadiumBorder(),
        ),
        // InputDecoration テーマ
        inputDecorationTheme: InputDecorationTheme(
          filled: false,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFCCCCC8)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFCCCCC8)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(
                color: MimamoColors.primary, width: 2),
          ),
          contentPadding: const EdgeInsets.symmetric(
              horizontal: 16, vertical: 14),
        ),
        // Chip テーマ
        chipTheme: const ChipThemeData(
          backgroundColor: MimamoColors.surfaceVariant,
          selectedColor: MimamoColors.primaryContainer,
          labelStyle: TextStyle(fontSize: 13),
          shape: StadiumBorder(),
        ),
        // BottomNavigationBar テーマ（将来のナビ追加に備えて）
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          backgroundColor: MimamoColors.surface,
          selectedItemColor: MimamoColors.primary,
          unselectedItemColor: Color(0xFF9E9E9E),
          elevation: 8,
          type: BottomNavigationBarType.fixed,
        ),
      ),
      home: const _NotificationInitWrapper(),
    );
  }
}

/// NotificationService の初期化を一度だけ実行するラッパー。
///
/// build() 内での fire-and-forget 初期化を避け、
/// initState でのみ非同期初期化を行う。
class _NotificationInitWrapper extends ConsumerStatefulWidget {
  const _NotificationInitWrapper();

  @override
  ConsumerState<_NotificationInitWrapper> createState() =>
      _NotificationInitWrapperState();
}

class _NotificationInitWrapperState
    extends ConsumerState<_NotificationInitWrapper> {
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final notificationService = ref.read(notificationServiceProvider);
      try {
        // 通知初期化は失敗してもアプリ起動をブロックしない。
        // （Web や Firebase 未設定環境では FCM の権限要求が失敗しうるため）
        await notificationService.initialize().timeout(
              const Duration(seconds: 10),
            );
      } catch (e) {
        debugPrint('[NotificationInit] 通知初期化をスキップしました: $e');
      }
      if (mounted) {
        setState(() => _initialized = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialized) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return const AppRootScreen();
  }
}
