/// Watchee詳細画面。
///
/// 地域名・最終活動時刻・過去7日アラート履歴を表示する。
/// Firestore 接続失敗時はキャッシュデータを表示し「最終更新: ○○分前」を表示する。
/// キャッシュが24時間超の場合は警告を表示する。
///
/// 参照要件: Requirements 7.3, 6.6, 10.3, 10.4
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart' show connectivityProvider, localCacheProvider;
import '../../models/models.dart';
import '../../repositories/local_cache_repository.dart';

// ---------------------------------------------------------------------------
// Provider
// ---------------------------------------------------------------------------

/// Watchee 詳細データを Firestore からストリームで提供する。
final watcheeDetailProvider =
    StreamProvider.family<WatcheeDetail?, String>((ref, watcheeId) {
  final firestore = FirebaseFirestore.instance;
  return firestore
      .collection('watchees')
      .doc(watcheeId)
      .snapshots()
      .asyncMap((snap) async {
    if (!snap.exists) return null;
    final data = snap.data()!;
    final lastActivityAt =
        (data['lastActivityAt'] as Timestamp?)?.toDate();
    final region = data['region'] != null
        ? Region.fromJson(Map<String, dynamic>.from(data['region'] as Map))
        : null;
    final rawStatus = data['safetyStatus'] as String? ?? 'no_region';
    final status = safetyStatusValueFromJson(rawStatus);
    return WatcheeDetail(
      watcheeId: watcheeId,
      status: status,
      lastActivityAt: lastActivityAt,
      region: region,
    );
  });
});

/// Firestore のサービス低下ステータスを監視する。
final disasterFeedStatusProvider = StreamProvider<bool>((ref) {
  return FirebaseFirestore.instance
      .collection('systemStatus')
      .doc('disasterFeedStatus')
      .snapshots()
      .map((snap) => snap.data()?['degraded'] as bool? ?? false);
});

// ---------------------------------------------------------------------------
// データクラス
// ---------------------------------------------------------------------------

class WatcheeDetail {
  final String watcheeId;
  final SafetyStatusValue status;
  final DateTime? lastActivityAt;
  final Region? region;

  const WatcheeDetail({
    required this.watcheeId,
    required this.status,
    this.lastActivityAt,
    this.region,
  });
}

// ---------------------------------------------------------------------------
// WatcheeDetailScreen
// ---------------------------------------------------------------------------

/// Watchee 詳細画面。
class WatcheeDetailScreen extends ConsumerWidget {
  final String watcheeId;
  final String displayName;

  const WatcheeDetailScreen({
    super.key,
    required this.watcheeId,
    required this.displayName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(watcheeDetailProvider(watcheeId));
    final degradedAsync = ref.watch(disasterFeedStatusProvider);
    final isOnline = ref.watch(connectivityProvider).valueOrNull ?? true;

    return Scaffold(
      appBar: AppBar(title: Text(displayName)),
      body: detailAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) {
          // Firestore 接続失敗 → キャッシュにフォールバック（Requirements 10.3）
          if (!isOnline) {
            return _buildCachedView(context, ref, degradedAsync);
          }
          return Center(child: Text('エラー: $e'));
        },
        data: (detail) {
          if (detail == null) {
            return const Center(child: Text('データが見つかりません'));
          }
          // オンライン取得成功 → キャッシュを更新する（Requirements 10.4）
          WidgetsBinding.instance.addPostFrameCallback((_) {
            ref.read(localCacheProvider).saveSafetyStatus(
                  watcheeId,
                  detail.status,
                  detail.lastActivityAt ?? DateTime.now(),
                ).catchError((_) {});
          });
          return _buildOnlineView(context, ref, detail, degradedAsync);
        },
      ),
    );
  }

  /// オンライン時のビュー。
  Widget _buildOnlineView(
    BuildContext context,
    WidgetRef ref,
    WatcheeDetail detail,
    AsyncValue<bool> degradedAsync,
  ) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // サービス低下警告
        degradedAsync.when(
          data: (degraded) => degraded
              ? _buildDegradedBanner(context)
              : const SizedBox.shrink(),
          loading: () => const SizedBox.shrink(),
          error: (_, _) => const SizedBox.shrink(),
        ),

        // 地域
        _InfoCard(
          icon: Icons.location_on_outlined,
          label: '居住地域',
          value: detail.region != null
              ? '${detail.region!.prefectureName}${detail.region!.municipalityName}'
              : '未設定',
        ),
        const SizedBox(height: 8),

        // 最終活動
        _InfoCard(
          icon: Icons.access_time,
          label: '最終活動',
          value: detail.lastActivityAt != null
              ? _formatDateTime(detail.lastActivityAt!)
              : '未取得',
        ),
        const SizedBox(height: 16),

        // アラート履歴
        const Text('アラート履歴（過去7日間）',
            style:
                TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        const SizedBox(height: 8),
        _AlertHistoryList(watcheeId: watcheeId),
      ],
    );
  }

  /// オフライン時のキャッシュビュー（Requirements 10.3, 10.4）。
  Widget _buildCachedView(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<bool> degradedAsync,
  ) {
    final cache = ref.read(localCacheProvider);
    return FutureBuilder<CachedSafetyStatus?>(
      future: cache.getSafetyStatus(watcheeId),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        final cached = snapshot.data;

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // オフライン警告バナー（Requirements 10.3）
            _buildOfflineBanner(context, cached),
            const SizedBox(height: 8),

            // サービス低下警告
            degradedAsync.when(
              data: (degraded) => degraded
                  ? _buildDegradedBanner(context)
                  : const SizedBox.shrink(),
              loading: () => const SizedBox.shrink(),
              error: (_, _) => const SizedBox.shrink(),
            ),

            if (cached != null) ...[
              // キャッシュからのステータス表示
              _InfoCard(
                icon: Icons.shield_outlined,
                label: '安否ステータス（キャッシュ）',
                value: cached.value.label,
              ),
              const SizedBox(height: 8),

              // 最終活動（キャッシュ）
              _InfoCard(
                icon: Icons.access_time,
                label: '最終活動（キャッシュ）',
                value: _formatDateTime(cached.lastActivityAt),
              ),
              const SizedBox(height: 16),
            ] else ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'キャッシュデータがありません。\nネットワーク接続を確認してください。',
                  textAlign: TextAlign.center,
                ),
              ),
            ],

            // アラート履歴（ローカルキャッシュから）
            const Text('アラート履歴（過去7日間）',
                style: TextStyle(
                    fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            _AlertHistoryList(watcheeId: watcheeId),
          ],
        );
      },
    );
  }

  /// オフライン警告バナー（Requirements 10.3, 10.4）。
  Widget _buildOfflineBanner(
      BuildContext context, CachedSafetyStatus? cached) {
    final colorScheme = Theme.of(context).colorScheme;
    final isStale = cached?.isExpired ?? false;
    final bgColor = isStale
        ? colorScheme.errorContainer
        : colorScheme.tertiaryContainer;
    final fgColor = isStale
        ? colorScheme.onErrorContainer
        : colorScheme.onTertiaryContainer;

    final cachedAtText = cached != null
        ? '最終更新: ${_formatCachedAt(cached.cachedAt)}'
        : 'キャッシュなし';
    final staleText = isStale ? '（24時間以上前のデータです）' : '';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isStale ? Icons.warning_amber : Icons.wifi_off,
            size: 18,
            color: fgColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'オフライン: キャッシュデータを表示しています\n$cachedAtText$staleText',
              style: TextStyle(color: fgColor, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  String _formatCachedAt(DateTime cachedAt) {
    final diff = DateTime.now().difference(cachedAt);
    if (diff.inMinutes < 1) return 'たった今';
    if (diff.inHours < 1) return '${diff.inMinutes}分前';
    if (diff.inDays < 1) return '${diff.inHours}時間前';
    return '${diff.inDays}日前';
  }

  Widget _buildDegradedBanner(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber,
              color: Theme.of(context).colorScheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '災害情報の取得が一時的に停止しています。',
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDateTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'たった今';
    if (diff.inHours < 1) return '${diff.inMinutes}分前';
    if (diff.inDays < 1) return '${dt.hour}:${dt.minute.toString().padLeft(2, "0")}';
    return '${dt.month}月${dt.day}日 ${dt.hour}:${dt.minute.toString().padLeft(2, "0")}';
  }
}

// ---------------------------------------------------------------------------
// _InfoCard
// ---------------------------------------------------------------------------

class _InfoCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _InfoCard(
      {required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(label,
            style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
        subtitle: Text(value,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _AlertHistoryList
// ---------------------------------------------------------------------------

class _AlertHistoryList extends StatefulWidget {
  final String watcheeId;
  const _AlertHistoryList({required this.watcheeId});

  @override
  State<_AlertHistoryList> createState() => _AlertHistoryListState();
}

class _AlertHistoryListState extends State<_AlertHistoryList> {
  List<AlertRecord> _records = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final cache = HiveLocalCacheRepository();
      final cached = await cache.getAlertHistory(widget.watcheeId);
      if (cached.isNotEmpty) {
        setState(() {
          _records = cached;
          _loading = false;
        });
        return;
      }
      // キャッシュなし → Firestore から取得
      final cutoff = DateTime.now().subtract(const Duration(days: 7));
      final snap = await FirebaseFirestore.instance
          .collection('alerts')
          .where('watcheeId', isEqualTo: widget.watcheeId)
          .where('generatedAt',
              isGreaterThanOrEqualTo:
                  Timestamp.fromDate(cutoff))
          .orderBy('generatedAt', descending: true)
          .limit(50)
          .get();

      final records = snap.docs.map((d) {
        final data = d.data();
        return AlertRecord(
          alertId: d.id,
          type: alertTypeFromJson(data['type'] as String? ?? 'inactivity'),
          generatedAt: (data['generatedAt'] as Timestamp).toDate(),
          resolvedAt: (data['resolvedAt'] as Timestamp?)?.toDate(),
          regionName: data['regionName'] as String?,
          severity: data['severity'] as String?,
        );
      }).toList();

      await cache.saveAlertHistory(widget.watcheeId, records);
      if (mounted) {
        setState(() {
          _records = records;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_records.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('アラート履歴はありません', textAlign: TextAlign.center),
      );
    }
    return Column(
      children: _records.map((r) => _AlertTile(record: r)).toList(),
    );
  }
}

class _AlertTile extends StatelessWidget {
  final AlertRecord record;
  const _AlertTile({required this.record});

  @override
  Widget build(BuildContext context) {
    final isDisaster = record.type == AlertType.disaster;
    final color =
        isDisaster ? Theme.of(context).colorScheme.error : Colors.orange;
    return ListTile(
      leading: Icon(
        isDisaster ? Icons.crisis_alert : Icons.warning_amber_outlined,
        color: color,
      ),
      title: Text(record.type.label),
      subtitle: Text(
        record.regionName != null
            ? '${record.regionName} · ${_fmt(record.generatedAt)}'
            : _fmt(record.generatedAt),
      ),
      trailing: record.isResolved
          ? const Icon(Icons.check, color: Colors.green)
          : null,
    );
  }

  String _fmt(DateTime dt) =>
      '${dt.month}月${dt.day}日 ${dt.hour}:${dt.minute.toString().padLeft(2, "0")}';
}
