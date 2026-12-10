/// Watchee詳細画面（ナチュラルグリーンデザイン）。
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/mimamo_colors.dart';
import '../../core/providers.dart' show connectivityProvider, localCacheProvider;
import '../../core/safety_rule_engine.dart';
import '../../models/models.dart';
import '../../repositories/local_cache_repository.dart';

// ---------------------------------------------------------------------------
// Provider
// ---------------------------------------------------------------------------

final watcheeDetailProvider =
    StreamProvider.family<WatcheeDetail?, String>((ref, watcheeId) {
  return FirebaseFirestore.instance
      .collection('watchees')
      .doc(watcheeId)
      .snapshots()
      .asyncMap((snap) async {
    if (!snap.exists) return null;
    final data = snap.data()!;
    final lastActivityAt = (data['lastActivityAt'] as Timestamp?)?.toDate();
    final lastActiveAt =
        (data['last_active_at'] as Timestamp?)?.toDate() ?? lastActivityAt;
    final region = data['region'] != null
        ? Region.fromJson(Map<String, dynamic>.from(data['region'] as Map))
        : null;
    final rawStatus = data['safetyStatus'] as String? ?? 'no_region';
    final status = safetyStatusValueFromJson(rawStatus);
    final prefecture = (data['prefecture'] as String?)?.isNotEmpty == true
        ? data['prefecture'] as String
        : region?.prefectureName ?? '宮崎県';
    return WatcheeDetail(
      watcheeId: watcheeId,
      status: status,
      lastActivityAt: lastActiveAt,
      region: region,
      prefecture: prefecture,
      batteryLevel: data['battery_level'] as int? ?? 100,
      disasterFlag: data['disaster_flag'] as bool? ?? false,
      disasterOccurredAt:
          (data['disaster_occurred_at'] as Timestamp?)?.toDate(),
      inactiveThresholdSec:
          data['inactive_threshold_sec'] as int? ?? defaultInactiveThresholdSec,
    );
  });
});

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
  final String prefecture;
  final int batteryLevel;
  final bool disasterFlag;
  final DateTime? disasterOccurredAt;
  final int inactiveThresholdSec;

  const WatcheeDetail({
    required this.watcheeId,
    required this.status,
    this.lastActivityAt,
    this.region,
    this.prefecture = '宮崎県',
    this.batteryLevel = 100,
    this.disasterFlag = false,
    this.disasterOccurredAt,
    this.inactiveThresholdSec = defaultInactiveThresholdSec,
  });
}

// ---------------------------------------------------------------------------
// WatcheeDetailScreen
// ---------------------------------------------------------------------------

class WatcheeDetailScreen extends ConsumerWidget {
  final String watcheeId;
  final String displayName;

  const WatcheeDetailScreen({
    super.key,
    required this.watcheeId,
    required this.displayName,
  });

  Color _ruleColor(SafetyRuleStatus s) {
    switch (s) {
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

  String _fmtDt(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'たった今';
    if (diff.inHours < 1) return '${diff.inMinutes}分前';
    if (diff.inDays < 1) {
      return '${dt.hour}:${dt.minute.toString().padLeft(2, '0')}';
    }
    return '${dt.month}月${dt.day}日 ${dt.hour}:${dt.minute.toString().padLeft(2, '0')}';
  }

  String _fmtAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'たった今';
    if (diff.inHours < 1) return '${diff.inMinutes}分前';
    if (diff.inDays < 1) return '${diff.inHours}時間前';
    return '${diff.inDays}日前';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(watcheeDetailProvider(watcheeId));
    final degradedAsync = ref.watch(disasterFeedStatusProvider);
    final isOnline = ref.watch(connectivityProvider).valueOrNull ?? true;

    return Scaffold(
      backgroundColor: MimamoColors.background,
      appBar: AppBar(title: Text(displayName)),
      body: detailAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) {
          if (!isOnline) return _buildCachedView(context, ref, degradedAsync);
          return Center(child: Text('エラー: $e'));
        },
        data: (detail) {
          if (detail == null) {
            return const Center(child: Text('データが見つかりません'));
          }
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

  Widget _buildOnlineView(
    BuildContext context,
    WidgetRef ref,
    WatcheeDetail detail,
    AsyncValue<bool> degradedAsync,
  ) {
    final now = DateTime.now();
    final ruleStatus = evaluateSafetyStatus(
      now: now,
      disasterFlag: detail.disasterFlag,
      lastActiveAt: detail.lastActivityAt,
      disasterOccurredAt: detail.disasterOccurredAt,
      batteryLevel: detail.batteryLevel,
      inactiveThresholdSec: detail.inactiveThresholdSec,
    );
    final statusColor = _ruleColor(ruleStatus);
    final batteryColor = detail.batteryLevel <= batteryWarningThresholdPercent
        ? MimamoColors.alertWarning
        : MimamoColors.safe;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: [
        degradedAsync.when(
          data: (d) => d ? _DegradedBanner() : const SizedBox.shrink(),
          loading: () => const SizedBox.shrink(),
          error: (_, _) => const SizedBox.shrink(),
        ),
        _SummaryCard(
          ruleStatus: ruleStatus,
          statusColor: statusColor,
          lastActivityAt: detail.lastActivityAt,
          now: now,
        ),
        const SizedBox(height: 12),
        _DetailInfoCard(children: [
          _DetailRow(icon: Icons.location_on_outlined, label: '居住地域',
              value: '${detail.prefecture}${detail.region?.municipalityName ?? ''}'),
          const _Divider(),
          _DetailRow(icon: Icons.access_time, label: '最終活動',
              value: detail.lastActivityAt != null ? _fmtDt(detail.lastActivityAt!) : '未取得'),
          const _Divider(),
          _DetailRow(
            icon: detail.batteryLevel <= batteryWarningThresholdPercent
                ? Icons.battery_alert
                : Icons.battery_full,
            label: 'バッテリー残量',
            value: '${detail.batteryLevel}%',
            valueColor: batteryColor,
          ),
        ]),
        const SizedBox(height: 20),
        const _SectionTitle('アラート履歴（過去7日間）'),
        _AlertHistoryList(watcheeId: watcheeId),
      ],
    );
  }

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
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
          children: [
            _OfflineBanner(cached: cached, fmtAgo: _fmtAgo),
            degradedAsync.when(
              data: (d) => d ? _DegradedBanner() : const SizedBox.shrink(),
              loading: () => const SizedBox.shrink(),
              error: (_, _) => const SizedBox.shrink(),
            ),
            if (cached != null) ...[
              _DetailInfoCard(children: [
                _DetailRow(icon: Icons.shield_outlined,
                    label: '安否ステータス（キャッシュ）', value: cached.value.label),
                const _Divider(),
                _DetailRow(icon: Icons.access_time,
                    label: '最終活動（キャッシュ）', value: _fmtDt(cached.lastActivityAt)),
              ]),
              const SizedBox(height: 20),
            ] else
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Text('キャッシュデータがありません。\nネットワーク接続を確認してください。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: MimamoColors.textSecondary)),
                ),
              ),
            const _SectionTitle('アラート履歴（過去7日間）'),
            _AlertHistoryList(watcheeId: watcheeId),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 共通ウィジェット
// ---------------------------------------------------------------------------

class _DegradedBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: MimamoColors.alertDanger.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: MimamoColors.alertDanger.withValues(alpha: 0.3)),
    ),
    child: const Row(children: [
      Icon(Icons.warning_amber, color: MimamoColors.alertDanger, size: 16),
      SizedBox(width: 8),
      Expanded(child: Text('災害情報の取得が一時的に停止しています。',
          style: TextStyle(fontSize: 13, color: MimamoColors.alertDanger))),
    ]),
  );
}

class _OfflineBanner extends StatelessWidget {
  final CachedSafetyStatus? cached;
  final String Function(DateTime) fmtAgo;

  const _OfflineBanner({required this.cached, required this.fmtAgo});

  @override
  Widget build(BuildContext context) {
    final isStale = cached?.isExpired ?? false;
    final bgColor = isStale
        ? MimamoColors.alertCaution.withValues(alpha: 0.12)
        : MimamoColors.surfaceVariant;
    final fgColor = isStale ? MimamoColors.alertCaution : MimamoColors.textSecondary;
    final cachedAtText =
        cached != null ? '最終更新: ${fmtAgo(cached!.cachedAt)}' : 'キャッシュなし';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: fgColor.withValues(alpha: 0.3)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(isStale ? Icons.warning_amber : Icons.wifi_off, size: 16, color: fgColor),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'オフライン: キャッシュデータを表示\n$cachedAtText${isStale ? '（古いデータ）' : ''}',
            style: TextStyle(fontSize: 13, color: fgColor, height: 1.4),
          ),
        ),
      ]),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final SafetyRuleStatus ruleStatus;
  final Color statusColor;
  final DateTime? lastActivityAt;
  final DateTime now;

  const _SummaryCard({
    required this.ruleStatus,
    required this.statusColor,
    required this.lastActivityAt,
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final isSafe = ruleStatus == SafetyRuleStatus.safe;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isSafe
            ? MimamoColors.primaryContainer.withValues(alpha: 0.4)
            : statusColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: statusColor.withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: Icon(
            isSafe ? Icons.verified_user_outlined : Icons.warning_amber_outlined,
            size: 26,
            color: statusColor,
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ruleStatus.label,
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.bold, color: statusColor)),
            const SizedBox(height: 4),
            Text('最終活動: ${formatElapsed(lastActivityAt, now: now)}',
                style: const TextStyle(
                    fontSize: 13, color: MimamoColors.textSecondary)),
          ]),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: statusColor.withValues(alpha: 0.4)),
          ),
          child: Text(ruleStatus.shortLabel,
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.bold, color: statusColor)),
        ),
      ]),
    );
  }
}

class _DetailInfoCard extends StatelessWidget {
  final List<Widget> children;
  const _DetailInfoCard({required this.children});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: MimamoColors.surface,
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [
        BoxShadow(color: MimamoColors.shadow, blurRadius: 6, offset: Offset(0, 2)),
      ],
    ),
    child: Column(children: children),
  );
}

class _Divider extends StatelessWidget {
  const _Divider();
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 10),
    child: Divider(height: 1, color: MimamoColors.divider),
  );
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? valueColor;

  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) => Row(children: [
    Icon(icon, size: 18, color: MimamoColors.primary),
    const SizedBox(width: 12),
    Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: const TextStyle(fontSize: 11, color: MimamoColors.textSecondary)),
        const SizedBox(height: 2),
        Text(value,
            style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: valueColor ?? MimamoColors.textPrimary)),
      ]),
    ),
  ]);
}

class _SectionTitle extends StatelessWidget {
  final String title;
  const _SectionTitle(this.title);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 10),
    child: Text(title,
        style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: MimamoColors.textPrimary)),
  );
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
        setState(() { _records = cached; _loading = false; });
        return;
      }
      final cutoff = DateTime.now().subtract(const Duration(days: 7));
      final snap = await FirebaseFirestore.instance
          .collection('alerts')
          .where('watcheeId', isEqualTo: widget.watcheeId)
          .where('generatedAt',
              isGreaterThanOrEqualTo: Timestamp.fromDate(cutoff))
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
      if (mounted) setState(() { _records = records; _loading = false; });
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_records.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: MimamoColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Center(
          child: Text('アラート履歴はありません',
              style: TextStyle(color: MimamoColors.textSecondary)),
        ),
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
    final color = isDisaster ? MimamoColors.alertDanger : MimamoColors.alertWarning;
    final bg = color.withValues(alpha: 0.08);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: Icon(
            isDisaster ? Icons.crisis_alert : Icons.warning_amber_outlined,
            size: 18,
            color: color,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(record.type.label,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: color)),
            const SizedBox(height: 2),
            Text(
              record.regionName != null
                  ? '${record.regionName} · ${_fmt(record.generatedAt)}'
                  : _fmt(record.generatedAt),
              style: const TextStyle(
                  fontSize: 12, color: MimamoColors.textSecondary),
            ),
          ]),
        ),
        if (record.isResolved)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: MimamoColors.safe.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text('解消',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: MimamoColors.safe)),
          ),
      ]),
    );
  }

  String _fmt(DateTime dt) =>
      '${dt.month}月${dt.day}日 ${dt.hour}:${dt.minute.toString().padLeft(2, '0')}';
}
