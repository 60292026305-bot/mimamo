/// 認証関連の Riverpod Provider を定義するファイル。
///
/// - [authStateProvider]: Firebase Auth の認証状態ストリーム
/// - [authNotifierProvider]: 登録・ログイン・コード検証の非同期状態
///
/// [authServiceProvider] は `lib/core/providers.dart` で定義されている。
///
/// 参照要件: Requirements 2.1, 2.3, 2.4, 2.5
library;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/providers.dart' show authServiceProvider;
import '../../services/auth_service.dart';

// ---------------------------------------------------------------------------
// Firebase Auth 状態ストリーム
// ---------------------------------------------------------------------------

/// Firebase Auth の認証状態変化を提供する StreamProvider。
///
/// サインイン済みなら [User] を、未サインインなら null を emit する。
final authStateProvider = StreamProvider<User?>((ref) {
  return ref.watch(authServiceProvider).authStateChanges;
});

// ---------------------------------------------------------------------------
// AuthNotifier（登録・認証フロー状態管理）
// ---------------------------------------------------------------------------

/// 認証フローの非同期状態。
sealed class AuthFlowState {
  const AuthFlowState();
}

/// 初期状態（操作待ち）。
class AuthFlowIdle extends AuthFlowState {
  const AuthFlowIdle();
}

/// 処理実行中。
class AuthFlowLoading extends AuthFlowState {
  const AuthFlowLoading();
}

/// 処理成功。
class AuthFlowSuccess extends AuthFlowState {
  const AuthFlowSuccess();
}

/// 電話番号認証で SMS 送信完了 → コード入力待ち。
class AuthFlowAwaitingCode extends AuthFlowState {
  const AuthFlowAwaitingCode();
}

/// エラー発生。
class AuthFlowError extends AuthFlowState {
  final String message;
  const AuthFlowError(this.message);
}

/// ロックアウト中（認証コード 5 回連続ミス）。
class AuthFlowLockedOut extends AuthFlowState {
  /// ロック解除予定時刻。
  final DateTime lockedUntil;
  const AuthFlowLockedOut(this.lockedUntil);
}

// ---------------------------------------------------------------------------
// AuthNotifier
// ---------------------------------------------------------------------------

/// ロール選択・登録・認証コード入力の状態を管理する [Notifier]。
class AuthNotifier extends Notifier<AuthFlowState> {
  @override
  AuthFlowState build() => const AuthFlowIdle();

  AuthService get _service => ref.read(authServiceProvider);

  // -------------------------------------------------------------------------
  // 登録
  // -------------------------------------------------------------------------

  /// メールアドレスでユーザー登録する。
  ///
  /// 成功時: [AuthFlowSuccess]
  /// 失敗時: [AuthFlowError]
  Future<void> registerWithEmail({
    required String email,
    required String password,
    required UserRole role,
    String displayName = '',
  }) async {
    state = const AuthFlowLoading();
    try {
      await _service.register(
        email: email,
        password: password,
        role: role,
        displayName: displayName,
      );
      state = const AuthFlowSuccess();
    } on AuthException catch (e) {
      state = _parseError(e.message);
    } catch (e) {
      state = AuthFlowError('登録処理中にエラーが発生しました: $e');
    }
  }

  /// 電話番号でユーザー登録する（SMS 送信）。
  ///
  /// 成功時（SMS 送信完了）: [AuthFlowAwaitingCode]
  /// 失敗時: [AuthFlowError]
  Future<void> registerWithPhone({
    required String phoneNumber,
    required String password,
    required UserRole role,
    String displayName = '',
  }) async {
    state = const AuthFlowLoading();
    try {
      await _service.register(
        phoneNumber: phoneNumber,
        password: password,
        role: role,
        displayName: displayName,
      );
      // register が null を返す = SMS 送信済みでコード入力待ち
      state = const AuthFlowAwaitingCode();
    } on AuthException catch (e) {
      state = _parseError(e.message);
    } catch (e) {
      state = AuthFlowError('SMS 送信中にエラーが発生しました: $e');
    }
  }

  // -------------------------------------------------------------------------
  // 認証コード検証
  // -------------------------------------------------------------------------

  /// SMS 認証コードを検証する。
  ///
  /// 成功時: [AuthFlowSuccess]
  /// ロックアウト時: [AuthFlowLockedOut]
  /// 失敗時: [AuthFlowError]
  Future<void> verifyCode(String code) async {
    state = const AuthFlowLoading();
    try {
      await _service.verifyCode(code);
      state = const AuthFlowSuccess();
    } on AuthException catch (e) {
      state = _parseError(e.message);
    } catch (e) {
      state = AuthFlowError('コード検証中にエラーが発生しました: $e');
    }
  }

  // -------------------------------------------------------------------------
  // ログイン
  // -------------------------------------------------------------------------

  /// メールアドレスでログインする。
  Future<void> loginWithEmail({
    required String email,
    required String password,
  }) async {
    state = const AuthFlowLoading();
    try {
      await _service.login(email: email, password: password);
      state = const AuthFlowSuccess();
    } on AuthException catch (e) {
      state = _parseError(e.message);
    } catch (e) {
      state = AuthFlowError('ログイン中にエラーが発生しました: $e');
    }
  }

  /// 電話番号でログインする（SMS 送信 → コード入力待ち）。
  ///
  /// 成功時（SMS 送信完了）: [AuthFlowAwaitingCode]
  /// 失敗時: [AuthFlowError]
  Future<void> loginWithPhone({
    required String phoneNumber,
    required String password,
  }) async {
    state = const AuthFlowLoading();
    try {
      await _service.login(
        phoneNumber: phoneNumber,
        password: password,
      );
      // login が null を返す = SMS 送信済みでコード入力待ち
      state = const AuthFlowAwaitingCode();
    } on AuthException catch (e) {
      state = _parseError(e.message);
    } catch (e) {
      state = AuthFlowError('SMS 送信中にエラーが発生しました: $e');
    }
  }

  // -------------------------------------------------------------------------
  // 状態リセット
  // -------------------------------------------------------------------------

  /// 状態を初期状態（[AuthFlowIdle]）に戻す。
  void reset() {
    state = const AuthFlowIdle();
  }

  // -------------------------------------------------------------------------
  // エラーメッセージ解析
  // -------------------------------------------------------------------------

  /// AuthException のメッセージからロックアウト状態を検出する。
  ///
  /// メッセージに「ロックされています。N 分後」が含まれる場合は
  /// [AuthFlowLockedOut] を返す。それ以外は [AuthFlowError] を返す。
  AuthFlowState _parseError(String message) {
    // ロックアウトメッセージのパターン: "認証試行がロックされています。N 分後に再試行してください。"
    final lockPattern = RegExp(r'(\d+)\s*分後に再試行');
    final match = lockPattern.firstMatch(message);
    if (match != null) {
      final minutes = int.tryParse(match.group(1) ?? '') ?? 10;
      final lockedUntil = DateTime.now().add(Duration(minutes: minutes));
      return AuthFlowLockedOut(lockedUntil);
    }
    return AuthFlowError(message);
  }
}

/// [AuthNotifier] の Provider。
final authNotifierProvider =
    NotifierProvider<AuthNotifier, AuthFlowState>(AuthNotifier.new);
