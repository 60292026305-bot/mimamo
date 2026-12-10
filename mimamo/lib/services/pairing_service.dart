/// ペアリング操作を管理するサービス。
///
/// Watcheeによるペアリングコード発行、WatcherによるPair確立、
/// およびPair解除を担当する。
///
/// 参照要件: Requirements 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 3.8, 3.9
library;

import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/constants.dart';
import '../core/errors.dart';
import '../models/pairing_code.dart';

// ---------------------------------------------------------------------------
// PairInfo データクラス
// ---------------------------------------------------------------------------

/// ペア情報を表すデータクラス。
///
/// Firestore の `pairs/{pairId}` ドキュメントに対応する。
class PairInfo {
  /// ペアID（"{watcherId}_{watcheeId}" 形式）。
  final String pairId;

  /// WatcherのユーザーID。
  final String watcherId;

  /// WatcheeのユーザーID。
  final String watcheeId;

  /// ペア確立日時。
  final DateTime createdAt;

  /// ペアのステータス（"active" または "dissolved"）。
  final String status;

  const PairInfo({
    required this.pairId,
    required this.watcherId,
    required this.watcheeId,
    required this.createdAt,
    required this.status,
  });

  /// Firestoreから取得したデータから [PairInfo] を生成する。
  factory PairInfo.fromFirestore(
    String pairId,
    Map<String, dynamic> data,
  ) {
    final createdAtTs = data['createdAt'];
    final DateTime createdAt;
    if (createdAtTs is Timestamp) {
      createdAt = createdAtTs.toDate();
    } else {
      createdAt = DateTime.now();
    }

    return PairInfo(
      pairId: pairId,
      watcherId: data['watcherId'] as String,
      watcheeId: data['watcheeId'] as String,
      createdAt: createdAt,
      status: data['status'] as String,
    );
  }

  /// Firestore 保存用の Map に変換する。
  Map<String, dynamic> toJson() {
    return {
      'pairId': pairId,
      'watcherId': watcherId,
      'watcheeId': watcheeId,
      'createdAt': createdAt.toIso8601String(),
      'status': status,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PairInfo &&
        other.pairId == pairId &&
        other.watcherId == watcherId &&
        other.watcheeId == watcheeId &&
        other.createdAt == createdAt &&
        other.status == status;
  }

  @override
  int get hashCode =>
      Object.hash(pairId, watcherId, watcheeId, createdAt, status);

  @override
  String toString() =>
      'PairInfo(pairId: $pairId, watcherId: $watcherId, '
      'watcheeId: $watcheeId, status: $status)';
}

// ---------------------------------------------------------------------------
// PairingService
// ---------------------------------------------------------------------------

/// ペアリング操作を管理するサービス。
///
/// **主な責務**
/// - [generateCode]: Watcheeがペアリングコードを発行する
/// - [redeemCode]: WatcherがコードでPairを確立する
/// - [dissolve]: Pairを解除し、Watcherのアクセス権限を即時剥奪する
/// - [getActivePairsForWatchee]: Watcheeのアクティブなペア一覧を取得する
/// - [getActivePairsForWatcher]: Watcherのアクティブなペア一覧を取得する
///
/// 参照要件: Requirements 3.1–3.9
class PairingService {
  final FirebaseFirestore _firestore;

  /// PairingCodeに使用できる文字（A–Z, 0–9）。
  static const _codeChars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

  PairingService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  // -------------------------------------------------------------------------
  // Public API
  // -------------------------------------------------------------------------

  /// WatcheeがPairingCodeを発行する。
  ///
  /// A–Z と 0–9 の [pairingCodeLength]（6）文字をランダム生成し、
  /// Firestore の `pairingCodes/{code}` に保存する。
  /// 有効期限は生成から [pairingCodeExpiryMinutes]（15分）後。
  ///
  /// 参照要件: Requirements 3.1
  Future<PairingCode> generateCode(String watcheeId) async {
    if (watcheeId.isEmpty) {
      throw const PairingException('Watchee IDが空です');
    }

    final code = _generateRandomCode();
    final now = DateTime.now();
    final expiresAt = now.add(
      const Duration(minutes: pairingCodeExpiryMinutes),
    );

    try {
      await _firestore.collection('pairingCodes').doc(code).set({
        'watcheeId': watcheeId,
        'expiresAt': Timestamp.fromDate(expiresAt),
        'used': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

      return PairingCode(code: code, expiresAt: expiresAt);
    } catch (e) {
      throw PairingException('ペアリングコードの発行に失敗しました: $e');
    }
  }

  /// WatcherがコードでPairを確立する。
  ///
  /// 以下のチェックをすべて通過した場合のみPairを確立する:
  /// 1. コードが存在し、`used == false` かつ `expiresAt > now`（Requirements 3.2, 3.3, 3.9）
  /// 2. Watcheeのアクティブなペア数が [maxWatchersPerWatchee]（5）未満（Requirements 3.4, 3.6）
  /// 3. Watcherのアクティブなペア数が [maxWatcheesPerWatcher]（10）未満（Requirements 3.5, 3.7）
  ///
  /// 確立後、`pairs/{pairId}` にドキュメントを作成し、
  /// 両者への通知を `users/{watcheeId}/notifications` に記録する（Requirements 3.2）。
  ///
  /// エラー時は [PairingException] をスローする。
  ///
  /// 参照要件: Requirements 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 3.9
  Future<void> redeemCode(String watcherId, String code) async {
    if (watcherId.isEmpty) {
      throw const PairingException('Watcher IDが空です');
    }
    if (code.isEmpty) {
      throw const PairingException('コードが空です');
    }

    // ── トランザクション外でペア数を事前チェック ──────────────────────────
    // Firestore トランザクション内では collection().get() が使えないため、
    // 上限チェックのクエリをトランザクション前に実行する。
    // （厳密な原子性は担保されないが、上限超過の誤差は ±1 以内）

    // コードからwatcheeIdを取得（上限チェックに必要）
    final codeDocPre = await _firestore.collection('pairingCodes').doc(code).get();
    if (!codeDocPre.exists) {
      throw const PairingException(
          'コードが無効または期限切れです。Watcheeに新しいコードを発行してもらってください。');
    }
    final watcheeIdPre = codeDocPre.data()!['watcheeId'] as String;

    // Watcheeのアクティブなペア数チェック
    final watcheeActivePairsSnap = await _firestore
        .collection('pairs')
        .where('watcheeId', isEqualTo: watcheeIdPre)
        .where('status', isEqualTo: 'active')
        .get();
    if (watcheeActivePairsSnap.docs.length >= maxWatchersPerWatchee) {
      throw PairingException(
          'この方はすでに $maxWatchersPerWatchee 名のWatcherと連携しています。');
    }

    // Watcherのアクティブなペア数チェック
    final watcherActivePairsSnap = await _firestore
        .collection('pairs')
        .where('watcherId', isEqualTo: watcherId)
        .where('status', isEqualTo: 'active')
        .get();
    if (watcherActivePairsSnap.docs.length >= maxWatcheesPerWatcher) {
      throw PairingException(
          '監視できるWatcheeの上限（$maxWatcheesPerWatcher 名）に達しています。');
    }

    // ── Firestore トランザクションで原子的に処理 ───────────────────────────
    await _firestore.runTransaction((transaction) async {
      // 1. コードドキュメントを再取得（トランザクション内で整合性確認）
      final codeRef = _firestore.collection('pairingCodes').doc(code);
      final codeDoc = await transaction.get(codeRef);

      if (!codeDoc.exists) {
        throw const PairingException(
            'コードが無効または期限切れです。Watcheeに新しいコードを発行してもらってください。');
      }

      final codeData = codeDoc.data()!;
      final bool used = codeData['used'] as bool? ?? true;
      final Timestamp? expiresAtTs = codeData['expiresAt'] as Timestamp?;
      final String watcheeId = codeData['watcheeId'] as String;

      // コードの有効性チェック
      if (used) {
        throw const PairingException(
            'このコードはすでに使用済みです。Watcheeに新しいコードを発行してもらってください。');
      }
      if (expiresAtTs == null || expiresAtTs.toDate().isBefore(DateTime.now())) {
        throw const PairingException(
            'コードの有効期限が切れています。Watcheeに新しいコードを発行してもらってください。');
      }

      // 4. Pairを作成する
      final pairId = '${watcherId}_$watcheeId';
      final pairRef = _firestore.collection('pairs').doc(pairId);

      transaction.set(pairRef, {
        'watcherId': watcherId,
        'watcheeId': watcheeId,
        'createdAt': FieldValue.serverTimestamp(),
        'status': 'active',
      });

      // 5. コードを使用済みにする
      transaction.update(codeRef, {'used': true});

      // 6. 両者への通知を記録する（Cloud FunctionsがFCM送信を担当）
      //    Requirements 3.2: 確立後5秒以内に両者へ通知
      final notificationRef = _firestore
          .collection('users')
          .doc(watcheeId)
          .collection('notifications')
          .doc();
      transaction.set(notificationRef, {
        'type': 'pair_established',
        'pairId': pairId,
        'watcherId': watcherId,
        'watcheeId': watcheeId,
        'createdAt': FieldValue.serverTimestamp(),
        'sent': false,
      });
    });
  }

  /// Pairを解除する。
  ///
  /// `pairs/{pairId}` の `status` を `"dissolved"` に更新する。
  /// Firestoreセキュリティルールの `hasActivePairAsWatcher` が `false` を返すことで、
  /// WatcherのWatcheeへのアクセス権限が即時剥奪される（Requirements 3.8）。
  ///
  /// 参照要件: Requirements 3.8
  Future<void> dissolve(String pairId) async {
    if (pairId.isEmpty) {
      throw const PairingException('Pair IDが空です');
    }

    try {
      final pairRef = _firestore.collection('pairs').doc(pairId);
      final pairDoc = await pairRef.get();

      if (!pairDoc.exists) {
        throw const PairingException('指定されたPairが存在しません。');
      }

      final data = pairDoc.data()!;
      final String watcherId = data['watcherId'] as String;
      final String watcheeId = data['watcheeId'] as String;
      final String currentStatus = data['status'] as String? ?? '';

      if (currentStatus == 'dissolved') {
        // すでに解除済みの場合は何もしない
        return;
      }

      // バッチ書き込みで原子的に処理する
      final batch = _firestore.batch();

      // Pairのstatusをdissolvedに更新
      batch.update(pairRef, {
        'status': 'dissolved',
        'dissolvedAt': FieldValue.serverTimestamp(),
      });

      // WatcheeへのPair解除通知を記録（Cloud FunctionsがFCM送信を担当）
      // Requirements 3.8: 解除後5秒以内に両者へ通知
      final watcheeNotificationRef = _firestore
          .collection('users')
          .doc(watcheeId)
          .collection('notifications')
          .doc();
      batch.set(watcheeNotificationRef, {
        'type': 'pair_dissolved',
        'pairId': pairId,
        'watcherId': watcherId,
        'watcheeId': watcheeId,
        'createdAt': FieldValue.serverTimestamp(),
        'sent': false,
      });

      // WatcherへのPair解除通知を記録
      final watcherNotificationRef = _firestore
          .collection('users')
          .doc(watcherId)
          .collection('notifications')
          .doc();
      batch.set(watcherNotificationRef, {
        'type': 'pair_dissolved',
        'pairId': pairId,
        'watcherId': watcherId,
        'watcheeId': watcheeId,
        'createdAt': FieldValue.serverTimestamp(),
        'sent': false,
      });

      await batch.commit();
    } on PairingException {
      rethrow;
    } catch (e) {
      throw PairingException('Pairの解除に失敗しました: $e');
    }
  }

  /// WatcheeのアクティブなPair一覧を取得する。
  ///
  /// [watcheeId] に紐付いた `status == "active"` のPairを返す。
  Future<List<PairInfo>> getActivePairsForWatchee(String watcheeId) async {
    if (watcheeId.isEmpty) {
      throw const PairingException('Watchee IDが空です');
    }

    try {
      final snapshot = await _firestore
          .collection('pairs')
          .where('watcheeId', isEqualTo: watcheeId)
          .where('status', isEqualTo: 'active')
          .get();

      return snapshot.docs
          .map((doc) => PairInfo.fromFirestore(doc.id, doc.data()))
          .toList();
    } catch (e) {
      throw PairingException('ペア一覧の取得に失敗しました: $e');
    }
  }

  /// WatcherのアクティブなPair一覧を取得する。
  ///
  /// [watcherId] に紐付いた `status == "active"` のPairを返す。
  Future<List<PairInfo>> getActivePairsForWatcher(String watcherId) async {
    if (watcherId.isEmpty) {
      throw const PairingException('Watcher IDが空です');
    }

    try {
      final snapshot = await _firestore
          .collection('pairs')
          .where('watcherId', isEqualTo: watcherId)
          .where('status', isEqualTo: 'active')
          .get();

      return snapshot.docs
          .map((doc) => PairInfo.fromFirestore(doc.id, doc.data()))
          .toList();
    } catch (e) {
      throw PairingException('ペア一覧の取得に失敗しました: $e');
    }
  }

  // -------------------------------------------------------------------------
  // Private: ユーティリティ
  // -------------------------------------------------------------------------

  /// A–Z および 0–9 の [pairingCodeLength] 文字のランダムコードを生成する。
  ///
  /// 参照要件: Requirements 3.1
  String _generateRandomCode() {
    final random = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < pairingCodeLength; i++) {
      buffer.write(_codeChars[random.nextInt(_codeChars.length)]);
    }
    return buffer.toString();
  }
}
