/// Firebase Emulator Suite を使った統合テスト。
///
/// 参照要件: Requirements 3.2, 5.4, 6.4, 3.8
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:mimamo/services/pairing_service.dart';
import 'package:mimamo/core/constants.dart';
import 'package:mimamo/core/errors.dart';

const _emulatorHost = 'localhost';
const _firestorePort = 8080;

Future<void> _initEmulator() async {
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: 'fake-api-key',
      appId: 'fake-app-id',
      messagingSenderId: 'fake-sender-id',
      projectId: 'mimamo-test',
    ),
  );
  FirebaseFirestore.instance.useFirestoreEmulator(_emulatorHost, _firestorePort);
}

void main() {
  setUpAll(() async {
    await _initEmulator();
  });

  tearDown(() async {
    final firestore = FirebaseFirestore.instance;
    final collections = ['pairs', 'pairingCodes', 'users', 'watchees', 'alerts'];
    for (final col in collections) {
      final snap = await firestore.collection(col).get();
      for (final doc in snap.docs) {
        await doc.reference.delete();
      }
    }
  });

  group('ペアリングフロー', () {
    test('Watchee がコードを発行し、Watcher がペアリングを確立できる', () async {
      const watcheeId = 'watchee_001';
      const watcherId = 'watcher_001';
      final firestore = FirebaseFirestore.instance;

      await firestore.collection('users').doc(watcheeId).set({
        'uid': watcheeId, 'role': 'watchee', 'displayName': 'テスト',
        'fcmTokens': <String>[], 'createdAt': FieldValue.serverTimestamp(),
      });
      await firestore.collection('watchees').doc(watcheeId).set({
        'userId': watcheeId, 'safetyStatus': 'no_region', 'monitoringActive': false,
        'lastActivityAt': FieldValue.serverTimestamp(),
        'lastHeartbeatAt': FieldValue.serverTimestamp(),
        'inactivityThresholdHours': 8,
      });

      final pairingService = PairingService(firestore: firestore);

      // コード発行
      final code = await pairingService.generateCode(watcheeId);
      expect(code.code.length, equals(pairingCodeLength));
      expect(RegExp(r'^[A-Z0-9]+$').hasMatch(code.code), isTrue);
      expect(code.isExpired, isFalse);

      // コード入力でペアリング
      await pairingService.redeemCode(watcherId, code.code);

      // Pair ドキュメントが作成されている
      final pairId = '${watcherId}_$watcheeId';
      final pairDoc = await firestore.collection('pairs').doc(pairId).get();
      expect(pairDoc.exists, isTrue);
      expect(pairDoc.data()!['status'], equals('active'));
    });

    test('期限切れコードはペアリングに失敗する', () async {
      final firestore = FirebaseFirestore.instance;
      const expiredCode = 'EXPRD1';
      await firestore.collection('pairingCodes').doc(expiredCode).set({
        'watcheeId': 'watchee_002',
        'expiresAt': Timestamp.fromDate(
          DateTime.now().subtract(const Duration(minutes: 1)),
        ),
        'used': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

      final pairingService = PairingService(firestore: firestore);

      expect(
        () async => pairingService.redeemCode('watcher_002', expiredCode),
        throwsA(isA<PairingException>()),
      );
    });

    test('Pair 解除後はアクティブなペア一覧から消える', () async {
      const watcheeId = 'watchee_003';
      const watcherId = 'watcher_003';
      final firestore = FirebaseFirestore.instance;

      final pairId = '${watcherId}_$watcheeId';
      await firestore.collection('pairs').doc(pairId).set({
        'watcherId': watcherId, 'watcheeId': watcheeId,
        'status': 'active', 'createdAt': FieldValue.serverTimestamp(),
      });

      final pairingService = PairingService(firestore: firestore);
      await pairingService.dissolve(pairId);

      final pairDoc = await firestore.collection('pairs').doc(pairId).get();
      expect(pairDoc.data()!['status'], equals('dissolved'));

      final activePairs =
          await pairingService.getActivePairsForWatcher(watcherId);
      expect(activePairs.where((p) => p.watcheeId == watcheeId).isEmpty, isTrue);
    });
  });

  group('Watchee Watcher 上限チェック', () {
    test('Watchee の Watcher 上限（$maxWatchersPerWatchee 人）を超えると失敗する', () async {
      const watcheeId = 'watchee_limit';
      final firestore = FirebaseFirestore.instance;

      for (var i = 0; i < maxWatchersPerWatchee; i++) {
        await firestore.collection('pairs').doc('watcher_x${i}_$watcheeId').set({
          'watcherId': 'watcher_x$i', 'watcheeId': watcheeId,
          'status': 'active', 'createdAt': FieldValue.serverTimestamp(),
        });
      }

      const code = 'LIMIT1';
      await firestore.collection('pairingCodes').doc(code).set({
        'watcheeId': watcheeId,
        'expiresAt': Timestamp.fromDate(
          DateTime.now().add(const Duration(minutes: 15)),
        ),
        'used': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

      final pairingService = PairingService(firestore: firestore);
      expect(
        () async => pairingService.redeemCode('watcher_6th', code),
        throwsA(isA<PairingException>()),
      );
    });
  });
}
