/// WatcherホームUI（Watcheeリスト画面・新MVP要件）。
///
/// ペアリング済み全 Watchee のカード一覧を表示する:
/// - 名前
/// - 居住地域（prefecture）
/// - ルールベース判定エンジンによるステータス（色分けバッジ）
/// - 最終活動からの経過時間
/// - バッテリー残量
///
/// pairs / watchees 両コレクションをリアルタイム購読し、
/// 5秒ごとの自動再判定タイマーで無活動・バッテリー状態を再評価する。
/// オフライン時は Hive キャッシュから表示する。
///
/// 参照要件: 新MVP要件（Watcherダッシュボード）、Requirements 7.1, 7.2, 10.3, 10.4
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart'
    show connectivityProvider, localCacheProvider;
import '../../core/safety_rule_engine.dart';
import '../../models/models.dart';
import '../pairing/pair_list_screen.dart';
import '../pairing/watcher_code_input_screen.dart';
import 'watchee_detail_screen.dart';

// ---------------------------------------------------------------------------
// Provider
// ---------------------------------------------------------------------------

/// Firestore から Watcher の全ペア Watchee リストをリアルタイム購読する。
///
/// pairs コレクションと watchees コレクションの **両方** をストリームで監視し、
/// どちらに変化があっても即座に WatcheeSummary リストを再計算して emit する。
/// データ受信のたびに Hive ローカルキャッシュを更新する（Requirements 10.3, 10.4）。
final watcheeListProvider =
    StreamProvider.family<List<WatcheeSummary>, String>((ref, watcherId) {
  final firestore = FirebaseFirestore.instance;
  final cache = ref.read(localCacheProvider);

  final pairsStream = firestore
      .collection('pairs')
      .where('watcherId', isEqualTo: watcherId)
      .where('status', isEqualTo: 'active')
      .snapshots();

  return pairsStream.asyncExpand((pairsSnap) {
    if (pairsSnap.docs.isEmpty) {
      return Stream.value(<WatcheeSummary>[]);
    }

    final watcheeIds = pairsSnap.docs
        .map((d) => d.data()['watcheeId'] as String)
        .toList();

    final pairIdByWatcheeId = <String, String>{
      for (final d in pairsSnap.docs)
        d.data()['watcheeId'] as String: d.id,
    };

    final watcheeStreams = watcheeIds.map((watcheeId) => firestore
        .collection('watchees')
        .doc(watcheeId)
        .snapshots()
        .map((snap) => (watcheeId: watcheeId, snap: snap)));

    return _combineWatcheeStreams(
      watcheeStreams: watcheeStreams.toList(),
      watcheeIds: watcheeIds,
      pairIdByWatcheeId: pairIdByWatcheeId,
      firestore: firestore,
      onDataReceived: (summaries) {
        for (final s in summaries) {
          cache
              .saveSafetyStatus(
                s.watcheeId,
                s.status,
                s.lastActivityAt ?? DateTime.now(),
              )
              .catchError((_) {});
        }
      },
    );
  });
});

/// オフライン時に Hive から全ペア Watchee のキャッシュを取得する FutureProvider。
final cachedWatcheeListProvider =
    FutureProvider.family<List<_CachedWatcheeSummary>, String>(
        (ref, watcherId) async {
  final firestore = FirebaseFirestore.instance;
  final cache = ref.read(localCacheProvider);

  try {
    final pairsSnap = await firestore
        .collection('pairs')
        .where('watcherId', isEqualTo: watcherId)
        .where('status', isEqualTo: 'active')
        .get(const GetOptions(source: Source.cache));

    final results = <_CachedWatcheeSummary>[];
    await Future.wait(pairsSnap.docs.map((pairDoc) async {
      final watcheeId = pairDoc.data()['watcheeId'] as String;
      final cached = await cache.getSafetyStatus(watcheeId);
      if (cached == null) return;

      String displayName = '登録中';
      try {
        final userSnap = await firestore
            .collection('users')
            .doc(watcheeId)
            .get(const GetOptions(source: Source.cache));
        final name = userSnap.data()?['displayName'] as String?;
        if (name != null && name.trim().isNotEmpty) {
          displayName = name.trim();
        }
      } catch (_) {}

      results.add(_CachedWatcheeSummary(
        watcheeId: watcheeId,
        displayName: displayName,
        cached: cached,
      ));
    }));
    return results;
  } catch (_) {
    return [];
  }
});

// ---------------------------------------------------------------------------
// データクラス
// ---------------------------------------------------------------------------

class WatcheeSummary {
  final String watcheeId;
  final String pairId;
  final String displayName;
  final SafetyStatusValue status;

  /// 居住都道府県（新MVP要件）。
  final String prefecture;

  /// バッテリー残量（0〜100、新MVP要件）。
  final int batteryLevel;

  /// 最終活動検知時刻（last_active_at、新MVP要件）。
  final DateTime? lastActiveAt;

  /// 災害発生フラグ（新MVP要件）。
  final bool disasterFlag;

  /// 災害発生時刻（新MVP要件）。
  final DateTime? disasterOccurredAt;

  /// 無活動判定の閾値（秒、新MVP要件）。
  final int inactiveThresholdSec;

  final DateTime? lastActivityAt;
  final Region? region;

  const WatcheeSummary({
    required this.watcheeId,
    required this.pairId,
    required this.displayName,
    required this.status,
    this.prefecture = '宮崎県',
    this.batteryLevel = 100,
    this.lastActiveAt,
    this.disasterFlag = false,
    this.disasterOccurredAt,
    this.inactiveThresholdSec = defaultInactiveThresholdSec,
    this.lastActivityAt,
    this.region,
  });
}

// ---------------------------------------------------------------------------
// キャッシュ用データクラス
// ---------------------------------------------------------------------------

/// オフライン時にキャッシュから生成する Watchee サマリー。
class _CachedWatcheeSummary {
  final String watcheeId;
  final String displayName;
  final CachedSafetyStatus cached;

  const _CachedWatcheeSummary({
    required this.watcheeId,
    required this.displayName,
    required this.cached,
  });
}

// ---------------------------------------------------------------------------
// ストリーム結合ヘルパー
// ---------------------------------------------------------------------------

/// 複数の Watchee スナップショットストリームを組み合わせて
/// `List<WatcheeSummary>` のストリームに変換する。
///
/// いずれかの Watchee の watchees ドキュメントが更新されると即座に
/// 全 Watchee の最新状態リストを emit する。
/// displayName は初回ロード時に一括並列取得し、キャッシュする。
/// [onDataReceived] は emit のたびに呼ばれ、Hive キャッシュ書き込みに使用する。
Stream<List<WatcheeSummary>> _combineWatcheeStreams({
  required List<Stream<({String watcheeId, DocumentSnapshot snap})>>
      watcheeStreams,
  required List<String> watcheeIds,
  required Map<String, String> pairIdByWatcheeId,
  required FirebaseFirestore firestore,
  void Function(List<WatcheeSummary>)? onDataReceived,
}) {
  final controller = StreamController<List<WatcheeSummary>>();

  final latestSnaps = <String, DocumentSnapshot>{};
  final nameCache = <String, String>{};
  bool namesLoaded = false;

  Future<void> loadNames() async {
    if (namesLoaded) return;
    final futures = watcheeIds.map((id) => firestore
        .collection('users')
        .doc(id)
        .get()
        .then((doc) {
          final name = doc.data()?['displayName'] as String?;
          nameCache[id] =
              (name != null && name.trim().isNotEmpty) ? name.trim() : '登録中';
        })
        .catchError((_) {
          nameCache[id] = '登録中';
        }));
    await Future.wait(futures);
    namesLoaded = true;
  }

  List<WatcheeSummary> buildSummaries() {
    final summaries = <WatcheeSummary>[];
    for (final watcheeId in watcheeIds) {
      final snap = latestSnaps[watcheeId];
      if (snap == null || !snap.exists) continue;
      final data = snap.data() as Map<String, dynamic>?;
      if (data == null) continue;

      final rawStatus = data['safetyStatus'] as String? ?? 'no_region';
      final status = safetyStatusValueFromJson(rawStatus);
      final lastActivityAt =
          (data['lastActivityAt'] as Timestamp?)?.toDate();
      final region = data['region'] != null
          ? Region.fromJson(
              Map<String, dynamic>.from(data['region'] as Map))
          : null;

      // ── 新MVP要件のフィールド ────────────────────────────
      final prefecture = (data['prefecture'] as String?)
              ?.isNotEmpty == true
          ? data['prefecture'] as String
          : region?.prefectureName ?? '宮崎県';
      final batteryLevel = data['battery_level'] as int? ?? 100;
      final lastActiveAt =
          (data['last_active_at'] as Timestamp?)?.toDate() ?? lastActivityAt;
      final disasterFlag = data['disaster_flag'] as bool? ?? false;
      final disasterOccurredAt =
          (data['disaster_occurred_at'] as Timestamp?)?.toDate();
      final inactiveThresholdSec = data['inactive_threshold_sec'] as int? ??
          defaultInactiveThresholdSec;

      summaries.add(WatcheeSummary(
        watcheeId: watcheeId,
        pairId: pairIdByWatcheeId[watcheeId] ?? '',
        displayName: nameCache[watcheeId] ?? '登録中',
        status: status,
        prefecture: prefecture,
        batteryLevel: batteryLevel,
        lastActiveAt: lastActiveAt,
        disasterFlag: disasterFlag,
        disasterOccurredAt: disasterOccurredAt,
        inactiveThresholdSec: inactiveThresholdSec,
        lastActivityAt: lastActivityAt,
        region: region,
      ));
    }
    return summaries;
  }

  final subscriptions = <StreamSubscription>[];
  int readyCount = 0;

  for (final stream in watcheeStreams) {
    final sub = stream.listen(
      (payload) async {
        latestSnaps[payload.watcheeId] = payload.snap;
        readyCount++;

        if (!namesLoaded && readyCount >= watcheeIds.length) {
          await loadNames();
        }

        if (!controller.isClosed) {
          final summaries = buildSummaries();
          onDataReceived?.call(summaries);
          controller.add(summaries);
        }
      },
      onError: (Object e) {
        if (!controller.isClosed) controller.addError(e);
      },
    );
    subscriptions.add(sub);
  }

  controller.onCancel = () {
    for (final sub in subscriptions) {
      sub.cancel();
    }
  };

  return controller.stream;
}

// ---------------------------------------------------------------------------
// ルールステータスの表示ユーティリティ
// ---------------------------------------------------------------------------

/// ルールステータスに対応する色を返す。
Color ruleStatusColor(BuildContext context, SafetyRuleStatus status) {
  final cs = Theme.of(context).colorScheme;
  switch (status) {
    case SafetyRuleStatus.alertDisaster:
      return cs.error;
    case SafetyRuleStatus.alertInactive:
      return Colors.orange.shade700;
    case SafetyRuleStatus.warningBattery:
      return Colors.amber.shade700;
    case SafetyRuleStatus.safe:
      return Colors.green.shade600;
  }
}

/// ルールステータスに対応するアイコンを返す。
IconData ruleStatusIcon(SafetyRuleStatus status) {
  switch (status) {
    case SafetyRuleStatus.alertDisaster:
      return Icons.crisis_alert;
    case SafetyRuleStatus.alertInactive:
      return Icons.warning_amber_outlined;
    case SafetyRuleStatus.warningBattery:
      return Icons.battery_alert_outlined;
    case SafetyRuleStatus.safe:
      return Icons.check_circle_outline;
  }
}

// ---------------------------------------------------------------------------
// WatcherHomeScreen
// ---------------------------------------------------------------------------

/// Watcher 向けホーム画面（ダッシュボード）。
class WatcherHomeScreen extends ConsumerStatefulWidget {
  final String watcherId;

  const WatcherHomeScreen({super.key, required this.watcherId});

  @override
  ConsumerState<WatcherHomeScreen> createState() =>
      _WatcherHomeScreenState();
}

class _WatcherHomeScreenState extends ConsumerState<WatcherHomeScreen> {
  /// 自動再判定タイマー（5秒ごと）。
  ///
  /// 無活動・バッテリー判定は「現在時刻」に依存するため、
  /// DBに変化がなくても定期的に再評価する必要がある。
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final watcheesAsync = ref.watch(watcheeListProvider(widget.watcherId));
    final isOnlineAsync = ref.watch(connectivityProvider);
    final isOnline = isOnlineAsync.valueOrNull ?? true;

    return Scaffold(
      appBar: AppBar(
        title: const Text('見守り一覧'),
        centerTitle: true,
        actions: [
          // ペアリング管理（Pair一覧・解除）
          IconButton(
            icon: const Icon(Icons.manage_accounts_outlined),
            tooltip: 'ペアリング管理',
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => PairListScreen(
                  mode: PairListMode.watcher,
                  userId: widget.watcherId,
                ),
              ));
            },
          ),
          // ログアウト
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'ログアウト',
            onPressed: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('ログアウト'),
                  content: const Text('ログアウトしますか？'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('キャンセル'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('ログアウト'),
                    ),
                  ],
                ),
              );
              if (confirmed == true) {
                await FirebaseAuth.instance.signOut();
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // ── オフライン警告バナー（Requirements 10.3） ──────────
          if (!isOnline) _buildOfflineBanner(context),

          // ── Watchee リスト ─────────────────────────────────────
          Expanded(
            child: _buildBody(context, watcheesAsync, isOnline),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) =>
                WatcherCodeInputScreen(watcherId: widget.watcherId),
          ));
        },
        icon: const Icon(Icons.add_link),
        label: const Text('ペアリング'),
        tooltip: '見守られる方のコードを入力',
      ),
    );
  }

  /// オフライン警告バナーを構築する。
  Widget _buildOfflineBanner(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: colorScheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.wifi_off,
              size: 18, color: colorScheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'オフライン：最後に取得したデータを表示しています',
              style: TextStyle(
                color: colorScheme.onErrorContainer,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// ボディを構築する。オフライン時はキャッシュデータにフォールバックする。
  Widget _buildBody(
    BuildContext context,
    AsyncValue<List<WatcheeSummary>> watcheesAsync,
    bool isOnline,
  ) {
    if (watcheesAsync.hasValue) {
      final watchees = watcheesAsync.value!;
      if (watchees.isEmpty) return _buildEmptyState(context);
      return _buildList(context, watchees);
    }

    if (watcheesAsync.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (!isOnline || watcheesAsync.hasError) {
      final cachedAsync =
          ref.watch(cachedWatcheeListProvider(widget.watcherId));
      return cachedAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => _buildConnectionError(context),
        data: (cached) {
          if (cached.isEmpty) return _buildConnectionError(context);
          return _buildCachedList(context, cached);
        },
      );
    }

    return _buildConnectionError(context);
  }

  /// Firestore からのリアルタイムデータリストを構築する。
  Widget _buildList(BuildContext context, List<WatcheeSummary> watchees) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: watchees.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) => _WatcheeTile(summary: watchees[i]),
    );
  }

  /// Hive キャッシュからのデータリストを構築する。
  Widget _buildCachedList(
      BuildContext context, List<_CachedWatcheeSummary> cached) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: cached.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) =>
          _CachedWatcheeTile(summary: cached[i]),
    );
  }

  /// 空状態画面（Requirements 7.5）。
  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.people_outline,
                size: 72,
                color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 24),
            const Text('まだ見守っている方がいません',
                style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('右下の「ペアリング」ボタンから\n見守られる方のコードを入力してください',
                textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  /// 接続エラー時の表示。
  Widget _buildConnectionError(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off,
                size: 64,
                color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 16),
            const Text('サーバーに接続できません',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(
              'ネットワーク接続を確認してください。\nキャッシュデータも見つかりませんでした。',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color:
                      Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _WatcheeTile — Watchee カード（新MVP要件）
// ---------------------------------------------------------------------------

/// Watchee カードウィジェット。
///
/// 表示項目（新MVP要件）:
/// - 名前
/// - 居住地域（prefecture）
/// - ルールエンジン判定のステータスバッジ（色分け）
/// - 最終活動からの経過時間
/// - バッテリー残量
class _WatcheeTile extends StatelessWidget {
  final WatcheeSummary summary;

  const _WatcheeTile({required this.summary});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();

    // ルールエンジンでステータスを判定（毎ビルドで再評価）
    final status = evaluateSafetyStatus(
      now: now,
      disasterFlag: summary.disasterFlag,
      lastActiveAt: summary.lastActiveAt,
      disasterOccurredAt: summary.disasterOccurredAt,
      batteryLevel: summary.batteryLevel,
      inactiveThresholdSec: summary.inactiveThresholdSec,
    );

    final color = ruleStatusColor(context, status);
    final isAlert = status == SafetyRuleStatus.alertDisaster ||
        status == SafetyRuleStatus.alertInactive;

    final batteryColor =
        summary.batteryLevel <= batteryWarningThresholdPercent
            ? Colors.orange.shade700
            : Colors.green.shade600;

    return GestureDetector(
      onTap: () {
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => WatcheeDetailScreen(
            watcheeId: summary.watcheeId,
            displayName: summary.displayName,
          ),
        ));
      },
      child: Card(
        elevation: isAlert ? 3 : 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color:
                isAlert ? color.withValues(alpha: 0.5) : Colors.transparent,
            width: isAlert ? 1.5 : 0,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              // ── ステータスアイコン ───────────────────────────
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(ruleStatusIcon(status),
                    color: color, size: 28),
              ),
              const SizedBox(width: 14),

              // ── 名前・地域・経過時間 ─────────────────────────
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary.displayName,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(Icons.location_on_outlined,
                            size: 14,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant),
                        const SizedBox(width: 2),
                        Text(
                          summary.prefecture,
                          style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '最終活動: ${formatElapsed(summary.lastActiveAt, now: now)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),

              // ── 右側: バッジ + バッテリー ─────────────────────
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // ステータスバッジ
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: color.withValues(alpha: 0.5)),
                    ),
                    child: Text(
                      status.shortLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: color,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  // バッテリー残量
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        summary.batteryLevel <=
                                batteryWarningThresholdPercent
                            ? Icons.battery_alert
                            : Icons.battery_full,
                        size: 16,
                        color: batteryColor,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        '${summary.batteryLevel}%',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: batteryColor,
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              // ── 詳細画面への遷移インジケータ ─────────────────
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _CachedWatcheeTile — オフライン時のキャッシュ表示タイル
// ---------------------------------------------------------------------------

/// オフライン時に Hive キャッシュから生成するタイルウィジェット。
class _CachedWatcheeTile extends StatelessWidget {
  final _CachedWatcheeSummary summary;

  const _CachedWatcheeTile({required this.summary});

  String _formatCachedAt(DateTime cachedAt) {
    final diff = DateTime.now().difference(cachedAt);
    if (diff.inMinutes < 1) return 'たった今';
    if (diff.inHours < 1) return '${diff.inMinutes}分前';
    if (diff.inDays < 1) return '${diff.inHours}時間前';
    return '${diff.inDays}日前';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isStale = summary.cached.isExpired;
    final borderColor =
        isStale ? colorScheme.error : colorScheme.outlineVariant;

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor, width: isStale ? 1.5 : 0.5),
      ),
      child: Padding(
        padding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.person_outline,
                  color: colorScheme.onSurfaceVariant, size: 28),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(summary.displayName,
                      style:
                          const TextStyle(fontWeight: FontWeight.bold)),
                  Text(
                    summary.cached.value.label,
                    style: TextStyle(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Row(
                    children: [
                      if (isStale) ...[
                        Icon(Icons.warning_amber_outlined,
                            size: 14, color: colorScheme.error),
                        const SizedBox(width: 2),
                      ],
                      Text(
                        '最終更新: ${_formatCachedAt(summary.cached.cachedAt)}${isStale ? '（古いデータ）' : ''}',
                        style: TextStyle(
                          color: isStale
                              ? colorScheme.error
                              : colorScheme.onSurfaceVariant,
                          fontSize: 12,
                          fontWeight: isStale
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Icon(Icons.cloud_off,
                size: 20, color: colorScheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
