/// WatcherホームUI（Watcheeリスト画面・新MVP要件）。
///
/// ペアリング済み全 Watchee のカード一覧を表示する。
/// 参考デザイン: 深緑×クリームのナチュラル系、カード左端カラーバー、ステータスバッジ
///
/// 参照要件: 新MVP要件（Watcherダッシュボード）、Requirements 7.1, 7.2, 10.3, 10.4
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/mimamo_colors.dart';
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

final watcheeListProvider =
    StreamProvider.family<List<WatcheeSummary>, String>((ref, watcherId) {
  final firestore = FirebaseFirestore.instance;
  final cache = ref.read(localCacheProvider);

  final pairsStream = firestore
      .collection('pairs')
      .where('watcherId', isEqualTo: watcherId)
      .where('status', isEqualTo: 'active')
      .snapshots();

  // switchMap 相当: pairs が変わるたびに下流ストリームを切り替える
  // asyncExpand は古いサブストリームをキャンセルしないため
  // StreamController を使って明示的に切り替える
  final controller = StreamController<List<WatcheeSummary>>();
  StreamSubscription? pairsSub;
  StreamSubscription? innerSub;

  pairsSub = pairsStream.listen((pairsSnap) {
    // 古い watchees ストリームをキャンセル
    innerSub?.cancel();
    innerSub = null;

    if (pairsSnap.docs.isEmpty) {
      if (!controller.isClosed) controller.add(<WatcheeSummary>[]);
      return;
    }

    final watcheeIds = pairsSnap.docs
        .map((d) => d.data()['watcheeId'] as String)
        .toList();
    final pairIdByWatcheeId = <String, String>{
      for (final d in pairsSnap.docs)
        d.data()['watcheeId'] as String: d.id,
    };
    final watcheeStreams = watcheeIds.map((id) => firestore
        .collection('watchees')
        .doc(id)
        .snapshots()
        .map((snap) => (watcheeId: id, snap: snap)));

    final innerStream = _combineWatcheeStreams(
      watcheeStreams: watcheeStreams.toList(),
      watcheeIds: watcheeIds,
      pairIdByWatcheeId: pairIdByWatcheeId,
      firestore: firestore,
      onDataReceived: (summaries) {
        for (final s in summaries) {
          cache
              .saveSafetyStatus(
                  s.watcheeId, s.status, s.lastActivityAt ?? DateTime.now())
              .catchError((_) {});
        }
      },
    );

    innerSub = innerStream.listen(
      (data) {
        if (!controller.isClosed) controller.add(data);
      },
      onError: (Object e) {
        if (!controller.isClosed) controller.addError(e);
      },
    );
  }, onError: (Object e) {
    if (!controller.isClosed) controller.addError(e);
  });

  controller.onCancel = () {
    pairsSub?.cancel();
    innerSub?.cancel();
  };

  return controller.stream;
});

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
          cached: cached));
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
  final String prefecture;
  final int batteryLevel;
  final DateTime? lastActiveAt;
  final bool disasterFlag;
  final DateTime? disasterOccurredAt;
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

class _CachedWatcheeSummary {
  final String watcheeId;
  final String displayName;
  final CachedSafetyStatus cached;
  const _CachedWatcheeSummary(
      {required this.watcheeId,
      required this.displayName,
      required this.cached});
}

// ---------------------------------------------------------------------------
// ストリーム結合ヘルパー
// ---------------------------------------------------------------------------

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
          ? Region.fromJson(Map<String, dynamic>.from(data['region'] as Map))
          : null;
      final prefecture = (data['prefecture'] as String?)?.isNotEmpty == true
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
// ステータスユーティリティ
// ---------------------------------------------------------------------------

Color _ruleStatusColor(SafetyRuleStatus status) {
  switch (status) {
    case SafetyRuleStatus.alertDisaster:
      return MimamoColors.alertDanger;
    case SafetyRuleStatus.alertInactive:
      return MimamoColors.alertWarning;
    case SafetyRuleStatus.warningBattery:
      return MimamoColors.alertCaution;
    case SafetyRuleStatus.safe:
      return MimamoColors.safe;
  }
}

Color _ruleStatusBgColor(SafetyRuleStatus status) {
  switch (status) {
    case SafetyRuleStatus.alertDisaster:
      return const Color(0xFFFFF1F0);
    case SafetyRuleStatus.alertInactive:
      return const Color(0xFFFFF8F0);
    case SafetyRuleStatus.warningBattery:
      return const Color(0xFFFFFBF0);
    case SafetyRuleStatus.safe:
      return MimamoColors.surface;
  }
}

String _ruleStatusLabel(SafetyRuleStatus status) {
  switch (status) {
    case SafetyRuleStatus.alertDisaster:
      return '緊急';
    case SafetyRuleStatus.alertInactive:
      return '警告';
    case SafetyRuleStatus.warningBattery:
      return '注意';
    case SafetyRuleStatus.safe:
      return '無事';
  }
}

// ---------------------------------------------------------------------------
// WatcherHomeScreen
// ---------------------------------------------------------------------------

class WatcherHomeScreen extends ConsumerStatefulWidget {
  final String watcherId;
  const WatcherHomeScreen({super.key, required this.watcherId});

  @override
  ConsumerState<WatcherHomeScreen> createState() =>
      _WatcherHomeScreenState();
}

class _WatcherHomeScreenState extends ConsumerState<WatcherHomeScreen> {
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _refreshTimer =
        Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  /// Watcher の表示名を編集するダイアログ（4: Watcher 側にも追加）。
  Future<void> _showDisplayNameDialog(BuildContext context) async {
    String currentName = '';
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.watcherId)
          .get();
      currentName = doc.data()?['displayName'] as String? ?? '';
    } catch (_) {}

    if (!context.mounted) return;

    final controller = TextEditingController(text: currentName);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('表示名を設定'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '見守られる方に表示される名前です。',
              style: TextStyle(fontSize: 13, color: MimamoColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                labelText: 'お名前',
                hintText: '例：山田 太郎',
                border: OutlineInputBorder(),
              ),
              autofocus: true,
              maxLength: 30,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || result.isEmpty) return;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.watcherId)
          .update({'displayName': result});
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('表示名を「$result」に設定しました'),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('保存に失敗しました。もう一度お試しください。'),
          backgroundColor: MimamoColors.alertDanger,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final watcheesAsync = ref.watch(watcheeListProvider(widget.watcherId));
    final isOnline = ref.watch(connectivityProvider).valueOrNull ?? true;

    return Scaffold(
      backgroundColor: MimamoColors.background,
      appBar: AppBar(
        title: const Text('mimamo'),
        actions: [
          // 表示名設定ボタン（4: Watcher 側にも追加）
          IconButton(
            icon: const Icon(Icons.person_outline),
            tooltip: '表示名を設定',
            onPressed: () => _showDisplayNameDialog(context),
          ),
          IconButton(
            icon: const Icon(Icons.manage_accounts_outlined),
            tooltip: 'ペアリング管理',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => PairListScreen(
                  mode: PairListMode.watcher, userId: widget.watcherId),
            )),
          ),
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
                        child: const Text('キャンセル')),
                    FilledButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: const Text('ログアウト')),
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
          if (!isOnline) _buildOfflineBanner(context),
          Expanded(child: _buildBody(context, watcheesAsync, isOnline)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) =>
              WatcherCodeInputScreen(watcherId: widget.watcherId),
        )),
        icon: const Icon(Icons.add_link),
        label: const Text('ペアリング'),
      ),
    );
  }

  Widget _buildOfflineBanner(BuildContext context) {
    return Container(
      color: MimamoColors.alertWarning.withValues(alpha: 0.15),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          const Icon(Icons.wifi_off,
              size: 16, color: MimamoColors.alertWarning),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'オフライン：最後に取得したデータを表示しています',
              style: TextStyle(
                  fontSize: 12, color: MimamoColors.alertWarning),
            ),
          ),
        ],
      ),
    );
  }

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

  Widget _buildList(BuildContext context, List<WatcheeSummary> watchees) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: watchees.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) => _WatcheeTile(summary: watchees[i]),
    );
  }

  Widget _buildCachedList(
      BuildContext context, List<_CachedWatcheeSummary> cached) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: cached.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) =>
          _CachedWatcheeTile(summary: cached[i]),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: MimamoColors.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.people_outline,
                  size: 40, color: MimamoColors.primary),
            ),
            const SizedBox(height: 20),
            const Text('まだ見守っている方がいません',
                style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: MimamoColors.textPrimary)),
            const SizedBox(height: 8),
            const Text(
              '右下の「ペアリング」ボタンから\n見守られる方のコードを入力してください',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 14, color: MimamoColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectionError(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off,
                size: 56, color: MimamoColors.textSecondary),
            const SizedBox(height: 16),
            const Text('サーバーに接続できません',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: MimamoColors.textPrimary)),
            const SizedBox(height: 8),
            const Text(
              'ネットワーク接続を確認してください',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 14, color: MimamoColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _WatcheeTile — 参考デザイン準拠カード
// ---------------------------------------------------------------------------

class _WatcheeTile extends StatelessWidget {
  final WatcheeSummary summary;
  const _WatcheeTile({required this.summary});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final status = evaluateSafetyStatus(
      now: now,
      disasterFlag: summary.disasterFlag,
      lastActiveAt: summary.lastActiveAt,
      disasterOccurredAt: summary.disasterOccurredAt,
      batteryLevel: summary.batteryLevel,
      inactiveThresholdSec: summary.inactiveThresholdSec,
    );

    final statusColor = _ruleStatusColor(status);
    final bgColor = _ruleStatusBgColor(status);
    final isAlert = status == SafetyRuleStatus.alertDisaster ||
        status == SafetyRuleStatus.alertInactive;

    final batteryColor = summary.batteryLevel <= batteryWarningThresholdPercent
        ? MimamoColors.alertWarning
        : MimamoColors.textSecondary;

    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => WatcheeDetailScreen(
          watcheeId: summary.watcheeId,
          displayName: summary.displayName,
        ),
      )),
      child: Container(
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: isAlert
                  ? statusColor.withValues(alpha: 0.15)
                  : MimamoColors.shadow,
              blurRadius: isAlert ? 8 : 4,
              offset: const Offset(0, 2),
            ),
          ],
          border: isAlert
              ? Border.all(
                  color: statusColor.withValues(alpha: 0.3), width: 1)
              : null,
        ),
        child: Row(
          children: [
            // ── 左端カラーバー ───────────────────────────────
            Container(
              width: 5,
              height: 90,
              decoration: BoxDecoration(
                color: statusColor,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(16),
                  bottomLeft: Radius.circular(16),
                ),
              ),
            ),
            const SizedBox(width: 14),

            // ── メインコンテンツ ─────────────────────────────
            Expanded(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 名前 ＋ ステータスバッジ
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Text(
                            summary.displayName,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: MimamoColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        // ステータスバッジ
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                                color: statusColor.withValues(alpha: 0.5),
                                width: 1),
                          ),
                          child: Text(
                            _ruleStatusLabel(status),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    // 居住地域
                    Row(
                      children: [
                        const Icon(Icons.location_on_outlined,
                            size: 13,
                            color: MimamoColors.textSecondary),
                        const SizedBox(width: 3),
                        Text(
                          summary.prefecture,
                          style: const TextStyle(
                            fontSize: 12,
                            color: MimamoColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),

                    // 最終活動 ＋ バッテリー
                    Row(
                      children: [
                        const Icon(Icons.access_time_outlined,
                            size: 13,
                            color: MimamoColors.textSecondary),
                        const SizedBox(width: 3),
                        Text(
                          '最終活動: ${formatElapsed(summary.lastActiveAt, now: now)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: MimamoColors.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        // バッテリー
                        Icon(
                          summary.batteryLevel <= batteryWarningThresholdPercent
                              ? Icons.battery_alert
                              : Icons.battery_full,
                          size: 14,
                          color: batteryColor,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '${summary.batteryLevel}%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: batteryColor,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // ── 右矢印 ─────────────────────────────────────
            const Padding(
              padding: EdgeInsets.only(right: 12),
              child: Icon(Icons.chevron_right,
                  color: MimamoColors.textSecondary, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _CachedWatcheeTile — オフライン時キャッシュタイル
// ---------------------------------------------------------------------------

class _CachedWatcheeTile extends StatelessWidget {
  final _CachedWatcheeSummary summary;
  const _CachedWatcheeTile({required this.summary});

  String _fmtCachedAt(DateTime cachedAt) {
    final diff = DateTime.now().difference(cachedAt);
    if (diff.inMinutes < 1) return 'たった今';
    if (diff.inHours < 1) return '${diff.inMinutes}分前';
    if (diff.inDays < 1) return '${diff.inHours}時間前';
    return '${diff.inDays}日前';
  }

  @override
  Widget build(BuildContext context) {
    final isStale = summary.cached.isExpired;
    final barColor = isStale ? MimamoColors.alertCaution : MimamoColors.noResponse;

    return Container(
      decoration: BoxDecoration(
        color: MimamoColors.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(color: MimamoColors.shadow, blurRadius: 4, offset: Offset(0, 2)),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 5,
            height: 80,
            decoration: BoxDecoration(
              color: barColor,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16),
                bottomLeft: Radius.circular(16),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(summary.displayName,
                            style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: MimamoColors.textPrimary)),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: MimamoColors.surfaceVariant,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.cloud_off,
                                size: 11,
                                color: MimamoColors.textSecondary),
                            const SizedBox(width: 3),
                            const Text('オフライン',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: MimamoColors.textSecondary)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    summary.cached.value.label,
                    style: const TextStyle(
                        fontSize: 13, color: MimamoColors.textSecondary),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (isStale)
                        const Icon(Icons.warning_amber_outlined,
                            size: 12, color: MimamoColors.alertCaution),
                      if (isStale) const SizedBox(width: 3),
                      Text(
                        '最終更新: ${_fmtCachedAt(summary.cached.cachedAt)}${isStale ? '（古いデータ）' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          color: isStale
                              ? MimamoColors.alertCaution
                              : MimamoColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
