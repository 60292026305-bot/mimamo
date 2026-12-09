/// Firebase Authentication を使ったユーザー認証サービス。
///
/// - メール＋パスワード認証 / 電話番号認証（SMS）に対応
/// - 認証コード（6桁数字）は10分で失効
/// - 5回連続誤入力で10分ロックアウト（Firestore に試行カウント保持）
/// - クレデンシャルは flutter_secure_storage で安全に保管
/// - 平文パスワードは一切保存しない
///
/// 参照要件: Requirements 2.2, 2.3, 2.4, 2.5, 2.7, 2.8
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/constants.dart';
import '../core/errors.dart';

// ---------------------------------------------------------------------------
// UserRole enum
// ---------------------------------------------------------------------------

/// ユーザーのロール。
///
/// 設計書 Data Models セクション、Requirements 2.1 に基づく。
enum UserRole {
  /// 見守る側（家族など）。
  watcher,

  /// 見守られる側（高齢者など）。
  watchee,
}

/// [UserRole] のシリアライズユーティリティ。
extension UserRoleExtension on UserRole {
  /// Firestore 保存用文字列に変換する。
  String toJson() {
    switch (this) {
      case UserRole.watcher:
        return 'watcher';
      case UserRole.watchee:
        return 'watchee';
    }
  }
}

/// Firestore の文字列から [UserRole] へ変換する。
UserRole userRoleFromJson(String value) {
  switch (value) {
    case 'watcher':
      return UserRole.watcher;
    case 'watchee':
      return UserRole.watchee;
    default:
      throw AuthException('不明なユーザーロール: $value');
  }
}

// ---------------------------------------------------------------------------
// Secure storage キー定数
// ---------------------------------------------------------------------------

/// flutter_secure_storage に保存する際のキー: 最終認証済みユーザー ID。
const _kSecureKeyUserId = 'mimamo_user_id';

/// flutter_secure_storage に保存する際のキー: ユーザーロール。
const _kSecureKeyUserRole = 'mimamo_user_role';

// ---------------------------------------------------------------------------
// AuthService
// ---------------------------------------------------------------------------

/// Firebase Authentication を使ったユーザー認証サービス。
///
/// 電話番号認証フロー:
///   1. [register] で SMS を送信（verificationId が内部保持される）
///   2. [verifyCode] で SMS コードを検証し、サインイン完了
///
/// メール認証フロー:
///   1. [register] でアカウント作成と同時にサインイン完了
///   2. [verifyCode] は不要（メール確認コードは非対応）
///
/// 参照要件: Requirements 2.2, 2.3, 2.4, 2.5, 2.7, 2.8
class AuthService {
  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;
  final FlutterSecureStorage _secureStorage;

  /// 電話番号認証で SMS 送信後に Firebase が返す verificationId。
  /// [verifyCode] 呼び出し時に使用する。
  String? _pendingVerificationId;

  /// 電話番号認証のコード送信時刻。
  /// [verificationCodeExpiryMinutes] を超えたコードは無効とする。
  DateTime? _verificationCodeSentAt;

  /// 認証中のロール（register 呼び出し時に保持し、verifyCode 完了時に Firestore へ書き込む）。
  UserRole? _pendingRole;

  /// 電話番号認証の際に使用した電話番号（verifyCode 完了後の Firestore 書き込みに使う）。
  String? _pendingPhoneNumber;

  /// 電話番号認証の際に入力された表示名（verifyCode 完了後の Firestore 書き込みに使う）。
  String? _pendingDisplayName;

  AuthService({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
    FlutterSecureStorage? secureStorage,
  })  : _auth = auth ?? FirebaseAuth.instance,
        _firestore = firestore ?? FirebaseFirestore.instance,
        _secureStorage =
            secureStorage ?? const FlutterSecureStorage();

  // -------------------------------------------------------------------------
  // Public API
  // -------------------------------------------------------------------------

  /// 現在サインイン中のユーザーを返す。未サインイン時は null。
  User? get currentUser => _auth.currentUser;

  /// 認証状態の変化ストリーム。
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  /// ユーザー登録を行う。
  ///
  /// - [email] または [phoneNumber] のどちらか一方を指定する。
  /// - メール認証: [email] + [password] でアカウントを作成し、即座にサインインする。
  /// - 電話番号認証: SMS を送信する。認証コードの確認は [verifyCode] で行う。
  /// - [role] は Firestore の `users/{uid}` ドキュメントに保存される。
  /// - [displayName] は `users/{uid}.displayName` に保存される。
  ///
  /// 参照要件: Requirements 2.2, 2.5
  Future<UserCredential?> register({
    String? email,
    String? phoneNumber,
    required String password,
    required UserRole role,
    String displayName = '',
  }) async {
    assert(
      (email != null) ^ (phoneNumber != null),
      'email と phoneNumber はどちらか一方のみ指定してください',
    );

    if (email != null) {
      return _registerWithEmail(
        email: email,
        password: password,
        role: role,
        displayName: displayName,
      );
    } else {
      await _startPhoneVerification(
        phoneNumber: phoneNumber!,
        role: role,
        displayName: displayName,
      );
      return null; // SMS 送信のみ。完了は verifyCode で行う。
    }
  }

  /// 認証コード（SMS 6桁）を検証してサインインを完了する。
  ///
  /// - 電話番号認証フローでのみ有効。
  /// - [verificationCodeExpiryMinutes]（10分）を超えたコードは [AuthException] をスローする。
  /// - 5回連続誤入力後は [lockoutMinutes]（10分）ロックアウトされる。
  ///
  /// 参照要件: Requirements 2.3, 2.4, 2.5
  Future<UserCredential> verifyCode(String code) async {
    if (_pendingVerificationId == null) {
      throw const AuthException(
          '電話番号認証が開始されていません。先に register を呼び出してください。');
    }

    // コードの有効期限を確認（10分）
    final sentAt = _verificationCodeSentAt;
    if (sentAt == null ||
        DateTime.now().difference(sentAt).inMinutes >=
            verificationCodeExpiryMinutes) {
      _clearPendingVerification();
      throw const AuthException(
          '確認コードの有効期限が切れました。再度登録処理を行ってください。');
    }

    // ロックアウト確認（Firebase 経由で verifyCode を呼ぶ前に Firestore を確認）
    // verifyCode 時点ではまだ uid が存在しない可能性があるため、電話番号をキーにする
    await _checkAndIncrementAttempts(
      key: _pendingPhoneNumber ?? _pendingVerificationId!,
      isSuccess: false, // 試行前に「失敗」として記録し、成功時にクリアする
      preCheck: true,
    );

    try {
      final credential = PhoneAuthProvider.credential(
        verificationId: _pendingVerificationId!,
        smsCode: code,
      );
      final userCredential = await _auth.signInWithCredential(credential);

      // 成功時: 試行カウントをリセット
      await _resetAttempts(
          key: _pendingPhoneNumber ?? _pendingVerificationId!);

      // Firestore にユーザードキュメントを作成
      await _createOrUpdateUserDocument(
        uid: userCredential.user!.uid,
        role: _pendingRole ?? UserRole.watchee,
        phoneNumber: _pendingPhoneNumber,
        displayName: _pendingDisplayName ?? '',
      );

      // セキュアストレージに保存
      await _saveToSecureStorage(
        uid: userCredential.user!.uid,
        role: _pendingRole ?? UserRole.watchee,
      );

      _clearPendingVerification();
      return userCredential;
    } on FirebaseAuthException catch (e) {
      // コード誤入力の場合、試行カウントをインクリメント
      await _checkAndIncrementAttempts(
        key: _pendingPhoneNumber ?? _pendingVerificationId!,
        isSuccess: false,
        preCheck: false,
      );
      throw _convertFirebaseAuthException(e);
    }
  }

  /// メールアドレス + パスワード、または電話番号でサインインする。
  ///
  /// - 電話番号サインインは SMS 認証を経由する。完了は [verifyCode] で行う。
  /// - 5回連続誤入力後は [lockoutMinutes] 分ロックアウトされる。
  ///
  /// 参照要件: Requirements 2.3, 2.4
  Future<UserCredential?> login({
    String? email,
    String? phoneNumber,
    required String password,
  }) async {
    assert(
      (email != null) ^ (phoneNumber != null),
      'email と phoneNumber はどちらか一方のみ指定してください',
    );

    if (email != null) {
      return _loginWithEmail(email: email, password: password);
    } else {
      // 電話番号の場合は再認証フロー（SMS 再送）として扱う
      // role は既存ドキュメントから継承するため watchee をデフォルトとして渡す
      // （実際は Firestore ドキュメントが既存の場合にのみ呼ばれる）
      await _startPhoneVerification(
        phoneNumber: phoneNumber!,
        role: UserRole.watchee,
        isLogin: true,
      );
      return null;
    }
  }

  /// サインアウトする。
  ///
  /// Firebase Auth のセッションとセキュアストレージのキャッシュをクリアする。
  ///
  /// 参照要件: Requirements 2.7
  Future<void> logout() async {
    try {
      await _auth.signOut();
      await _secureStorage.delete(key: _kSecureKeyUserId);
      await _secureStorage.delete(key: _kSecureKeyUserRole);
      _clearPendingVerification();
    } catch (e) {
      throw AuthException('サインアウトに失敗しました: $e');
    }
  }

  // -------------------------------------------------------------------------
  // Private: メール認証
  // -------------------------------------------------------------------------

  Future<UserCredential> _registerWithEmail({
    required String email,
    required String password,
    required UserRole role,
    String displayName = '',
  }) async {
    try {
      final userCredential = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );

      await _createOrUpdateUserDocument(
        uid: userCredential.user!.uid,
        role: role,
        email: email,
        displayName: displayName,
      );

      await _saveToSecureStorage(
        uid: userCredential.user!.uid,
        role: role,
      );

      return userCredential;
    } on FirebaseAuthException catch (e) {
      throw _convertFirebaseAuthException(e);
    } catch (e) {
      throw AuthException('登録処理中にエラーが発生しました: $e');
    }
  }

  Future<UserCredential> _loginWithEmail({
    required String email,
    required String password,
  }) async {
    // ロックアウト確認（メール認証はメールアドレスをキーに使う）
    await _checkAndIncrementAttempts(
      key: email,
      isSuccess: false,
      preCheck: true,
    );

    try {
      final userCredential = await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );

      // 成功時: 試行カウントをリセット
      await _resetAttempts(key: email);

      // FCM トークンを更新（ログイン後に NotificationService から呼ばれることが多いが、
      // ここでは UID のセキュアストレージ保存のみ行う）
      await _saveToSecureStorage(
        uid: userCredential.user!.uid,
        role: await _fetchRoleFromFirestore(userCredential.user!.uid),
      );

      return userCredential;
    } on FirebaseAuthException catch (e) {
      await _checkAndIncrementAttempts(
        key: email,
        isSuccess: false,
        preCheck: false,
      );
      throw _convertFirebaseAuthException(e);
    }
  }

  // -------------------------------------------------------------------------
  // Private: 電話番号認証
  // -------------------------------------------------------------------------

  Future<void> _startPhoneVerification({
    required String phoneNumber,
    required UserRole role,
    bool isLogin = false,
    String displayName = '',
  }) async {
    _pendingRole = role;
    _pendingPhoneNumber = phoneNumber;
    _pendingDisplayName = displayName;

    final completer = _PhoneVerificationCompleter();

    await _auth.verifyPhoneNumber(
      phoneNumber: phoneNumber,
      // SMS 自動検出のタイムアウト（Android のみ）
      timeout: const Duration(seconds: 30),
      verificationCompleted: (PhoneAuthCredential credential) async {
        // Android の自動 SMS 検出: 自動的にサインイン
        try {
          final userCredential =
              await _auth.signInWithCredential(credential);
          await _createOrUpdateUserDocument(
            uid: userCredential.user!.uid,
            role: role,
            phoneNumber: phoneNumber,
            displayName: displayName,
          );
          await _saveToSecureStorage(
            uid: userCredential.user!.uid,
            role: role,
          );
          _clearPendingVerification();
          completer.complete(null);
        } catch (e) {
          completer.completeError(
              AuthException('自動認証に失敗しました: $e'));
        }
      },
      verificationFailed: (FirebaseAuthException e) {
        completer.completeError(_convertFirebaseAuthException(e));
      },
      codeSent: (String verificationId, int? resendToken) {
        _pendingVerificationId = verificationId;
        _verificationCodeSentAt = DateTime.now();
        completer.complete(verificationId);
      },
      codeAutoRetrievalTimeout: (String verificationId) {
        // 自動取得タイムアウト: verificationId は引き続き手動入力に使える
        _pendingVerificationId = verificationId;
        if (!completer.isCompleted) {
          completer.complete(verificationId);
        }
      },
    );

    // codeSent または verificationFailed が呼ばれるまで待機
    await completer.future;
  }

  // -------------------------------------------------------------------------
  // Private: ロックアウト管理（Firestore）
  // -------------------------------------------------------------------------

  /// ロックアウト状態を確認し、失敗試行をインクリメントする。
  ///
  /// [key]: メールアドレスまたは電話番号（UID が確定する前に使用するため）。
  /// [preCheck]: true の場合は現在のロックアウト状態のみを確認し、カウントはインクリメントしない。
  /// [isSuccess]: true の場合はカウントをリセットする（現在は preCheck=false 時のみ使用）。
  Future<void> _checkAndIncrementAttempts({
    required String key,
    required bool isSuccess,
    required bool preCheck,
  }) async {
    try {
      final docRef = _firestore
          .collection('authAttempts')
          .doc(_sanitizeKey(key));

      final doc = await docRef.get();

      if (doc.exists) {
        final data = doc.data()!;
        final int attempts = (data['attempts'] as int?) ?? 0;
        final Timestamp? lockedUntilTs =
            data['lockedUntil'] as Timestamp?;

        if (lockedUntilTs != null) {
          final lockedUntil = lockedUntilTs.toDate();
          if (DateTime.now().isBefore(lockedUntil)) {
            final remaining =
                lockedUntil.difference(DateTime.now()).inMinutes + 1;
            throw AuthException(
                '認証試行がロックされています。$remaining 分後に再試行してください。');
          }
          // ロック期限切れ: カウントをリセット
          await docRef.set({
            'attempts': 0,
            'lockedUntil': null,
            'updatedAt': FieldValue.serverTimestamp(),
          });
          return;
        }

        if (!preCheck) {
          // 試行カウントをインクリメント
          final newAttempts = attempts + 1;
          if (newAttempts >= verificationMaxAttempts) {
            final lockUntil = DateTime.now()
                .add(Duration(minutes: lockoutMinutes));
            await docRef.set({
              'attempts': newAttempts,
              'lockedUntil': Timestamp.fromDate(lockUntil),
              'updatedAt': FieldValue.serverTimestamp(),
            });
            throw AuthException(
                '認証コードを $verificationMaxAttempts 回連続で誤入力しました。'
                '$lockoutMinutes 分間ロックされます。');
          } else {
            await docRef.set({
              'attempts': newAttempts,
              'lockedUntil': null,
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
        }
      } else if (!preCheck) {
        // 初回失敗: ドキュメントを作成
        await docRef.set({
          'attempts': 1,
          'lockedUntil': null,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
    } on AuthException {
      rethrow;
    } catch (e) {
      // Firestore エラーは認証フローをブロックしないようにログのみ記録
      debugPrint('試行カウント更新エラー (無視): $e');
    }
  }

  /// 試行カウントをリセットする（認証成功時）。
  Future<void> _resetAttempts({required String key}) async {
    try {
      await _firestore
          .collection('authAttempts')
          .doc(_sanitizeKey(key))
          .set({
        'attempts': 0,
        'lockedUntil': null,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('試行カウントリセットエラー (無視): $e');
    }
  }

  /// Firestore のドキュメント ID に使えない文字をサニタイズする。
  String _sanitizeKey(String key) {
    // メールアドレスの '@' や '.' は Firestore ドキュメント ID に使用可能だが
    // '/' は使用不可なので置換する
    return key.replaceAll('/', '_');
  }

  // -------------------------------------------------------------------------
  // Private: Firestore ユーザードキュメント
  // -------------------------------------------------------------------------

  /// `users/{uid}` ドキュメントを作成または更新する。
  ///
  /// 設計書 Firestore コレクション設計に基づく:
  /// ```
  /// users/{userId} {
  ///   uid, role, displayName, createdAt, fcmTokens, email?, phoneNumber?
  /// }
  /// ```
  Future<void> _createOrUpdateUserDocument({
    required String uid,
    required UserRole role,
    String? email,
    String? phoneNumber,
    String displayName = '',
  }) async {
    try {
      final userRef = _firestore.collection('users').doc(uid);
      final doc = await userRef.get();

      if (!doc.exists) {
        // 新規作成
        await userRef.set({
          'uid': uid,
          'role': role.toJson(),
          'displayName': displayName,
          'createdAt': FieldValue.serverTimestamp(),
          'fcmTokens': <String>[],
          'email': email,
          'phoneNumber': phoneNumber,
        });

        // Watchee の場合は watchees コレクションにも初期ドキュメントを作成
        if (role == UserRole.watchee) {
          await _firestore.collection('watchees').doc(uid).set({
            'userId': uid,
            'region': null,
            'safetyStatus': 'no_region',
            'lastActivityAt': FieldValue.serverTimestamp(),
            'lastHeartbeatAt': FieldValue.serverTimestamp(),
            'inactivityThresholdHours': 8, // デフォルト 8 時間
            'monitoringActive': false,
            // ── 新MVP要件のフィールド ──────────────────────────
            'prefecture': '宮崎県', // 居住都道府県（デフォルト）
            'last_active_at': FieldValue.serverTimestamp(), // 最終活動時刻
            'battery_level': 100, // バッテリー残量（0〜100）
            'disaster_flag': false, // 災害発生フラグ
            'disaster_occurred_at': null, // 災害発生時刻
            'inactive_threshold_sec': 86400, // 無活動判定閾値（24時間）
          });
        }
      } else {
        // 既存ドキュメントの更新
        final updates = <String, dynamic>{};
        if (email != null) updates['email'] = email;
        if (phoneNumber != null) updates['phoneNumber'] = phoneNumber;
        if (displayName.isNotEmpty) updates['displayName'] = displayName;
        if (updates.isNotEmpty) {
          await userRef.update(updates);
        }
      }
    } catch (e) {
      throw AuthException('ユーザードキュメントの保存に失敗しました: $e');
    }
  }

  /// Firestore からユーザーロールを取得する。
  Future<UserRole> _fetchRoleFromFirestore(String uid) async {
    try {
      final doc = await _firestore.collection('users').doc(uid).get();
      if (!doc.exists) return UserRole.watchee;
      final roleStr = doc.data()?['role'] as String? ?? 'watchee';
      return userRoleFromJson(roleStr);
    } catch (e) {
      debugPrint('ロール取得エラー (デフォルト watchee を使用): $e');
      return UserRole.watchee;
    }
  }

  // -------------------------------------------------------------------------
  // Private: セキュアストレージ
  // -------------------------------------------------------------------------

  /// UID とロールをプラットフォームのセキュアストレージに保存する。
  ///
  /// iOS: Keychain、Android: EncryptedSharedPreferences
  /// 平文パスワードは保存しない（Requirements 2.8）。
  Future<void> _saveToSecureStorage({
    required String uid,
    required UserRole role,
  }) async {
    try {
      await _secureStorage.write(key: _kSecureKeyUserId, value: uid);
      await _secureStorage.write(
          key: _kSecureKeyUserRole, value: role.toJson());
    } catch (e) {
      // セキュアストレージへの書き込み失敗はログに記録するが、
      // 認証フロー自体はブロックしない
      debugPrint('セキュアストレージへの保存に失敗: $e');
    }
  }

  // -------------------------------------------------------------------------
  // Private: ユーティリティ
  // -------------------------------------------------------------------------

  /// 電話番号認証の保留状態をクリアする。
  void _clearPendingVerification() {
    _pendingVerificationId = null;
    _verificationCodeSentAt = null;
    _pendingRole = null;
    _pendingPhoneNumber = null;
    _pendingDisplayName = null;
  }

  /// [FirebaseAuthException] を [AuthException] に変換する。
  AuthException _convertFirebaseAuthException(FirebaseAuthException e) {
    switch (e.code) {
      case 'email-already-in-use':
        return const AuthException(
            'このメールアドレスはすでに使用されています。別のメールアドレスを使用してください。');
      case 'invalid-email':
        return const AuthException(
            'メールアドレスの形式が正しくありません。');
      case 'weak-password':
        return const AuthException(
            'パスワードが弱すぎます。より強いパスワードを設定してください。');
      case 'user-not-found':
        return const AuthException(
            'このメールアドレスに対応するアカウントが見つかりません。');
      case 'wrong-password':
        return const AuthException(
            'パスワードが正しくありません。');
      case 'user-disabled':
        return const AuthException(
            'このアカウントは無効化されています。サポートにお問い合わせください。');
      case 'too-many-requests':
        return const AuthException(
            'リクエストが多すぎます。しばらく時間をおいてから再試行してください。');
      case 'invalid-verification-code':
        return const AuthException(
            '確認コードが正しくありません。正しい6桁のコードを入力してください。');
      case 'invalid-verification-id':
        return const AuthException(
            '認証セッションが無効です。再度登録処理を行ってください。');
      case 'session-expired':
        return const AuthException(
            '認証セッションの有効期限が切れました。再度登録処理を行ってください。');
      case 'quota-exceeded':
        return const AuthException(
            'SMS 送信の上限に達しました。しばらく時間をおいてから再試行してください。');
      case 'invalid-phone-number':
        return const AuthException(
            '電話番号の形式が正しくありません。「+」から始まる国際番号形式で入力してください（例：+819012345678）。');
      default:
        return AuthException('認証エラーが発生しました（コード: ${e.code}）: ${e.message}');
    }
  }
}

// ---------------------------------------------------------------------------
// 内部ユーティリティ: 電話番号認証の非同期完了管理
// ---------------------------------------------------------------------------

/// Firebase の電話番号認証コールバックを Future に変換するためのヘルパー。
class _PhoneVerificationCompleter {
  dynamic _result;
  bool _completed = false;
  Object? _error;
  StackTrace? _stackTrace;
  final List<void Function()> _listeners = [];

  bool get isCompleted => _completed;

  Future<dynamic> get future async {
    if (_completed) {
      if (_error != null) throw _error!;
      return _result;
    }
    // ポーリングで完了を待つ（Isolate 間通信の代替）
    while (!_completed) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (_error != null) {
      if (_stackTrace != null) {
        Error.throwWithStackTrace(_error!, _stackTrace!);
      }
      throw _error!;
    }
    return _result;
  }

  void complete(dynamic value) {
    if (_completed) return;
    _result = value;
    _completed = true;
    for (final l in _listeners) {
      l();
    }
  }

  void completeError(Object error, [StackTrace? stackTrace]) {
    if (_completed) return;
    _error = error;
    _stackTrace = stackTrace;
    _completed = true;
    for (final l in _listeners) {
      l();
    }
  }
}
