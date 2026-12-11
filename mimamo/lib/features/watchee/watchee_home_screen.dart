/// Watcheeホーム画面（新MVP要件・シンプル1画面・ナチュラルグリーンデザイン）。
library;

import 'dart:async';

import 'package:app_settings/app_settings.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/mimamo_colors.dart';
import '../../core/safety_rule_engine.dart';
import '../pairing/pair_list_screen.dart';
import '../pairing/watchee_code_screen.dart';

// ---------------------------------------------------------------------------
// Provider
// ---------------------------------------------------------------------------

final watcheeSelfDocProvider =
    StreamProvider.autoDispose.family<Map<String, dynamic>?, String>(
        (ref, uid) {
  return FirebaseFirestore.instance
      .collection('watchees')
      .doc(uid)
      .snapshots()
      .map((s) => s.exists ? s.data() : null);
});

// ---------------------------------------------------------------------------
// WatcheeHomeScreen
// ---------------------------------------------------------------------------

class WatcheeHomeScreen extends ConsumerStatefulWidget {
  const WatcheeHomeScreen({super.key});

  @override
  ConsumerState<WatcheeHomeScreen> createState() => _WatcheeHomeScreenState();
}

class _WatcheeHomeScreenState extends ConsumerState<WatcheeHomeScreen>
    with WidgetsBindingObserver {
  Timer? _heartbeatTimer;
  Timer? _uiTimer;
  int? _deviceBatteryLevel;
  double _demoBattery = 100;

  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadDeviceBattery();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sendActiveSignal(trigger: 'app_open');
    });
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      _sendActiveSignal(trigger: 'periodic');
    });
    _uiTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heartbeatTimer?.cancel();
    _uiTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _sendActiveSignal(trigger: 'app_open');
    }
  }

  Future<void> _showDisplayNameDialog(BuildContext context) async {
    String currentName = '';
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(_uid)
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
              '見守る方に表示される名前です。',
              style: TextStyle(fontSize: 13, color: MimamoColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                labelText: 'お名前',
                hintText: '例：田中 太郎',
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
          .doc(_uid)
          .update({'displayName': result});
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('表示名を「$result」に設定しました'),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ));
      }
    } catch (e) {
      debugPrint('[WatcheeHome] displayName 更新失敗: $e');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('保存に失敗しました。もう一度お試しください。'),
          backgroundColor: MimamoColors.alertDanger,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  Future<void> _loadDeviceBattery() async {
    try {
      final level = await Battery().batteryLevel;
      if (level >= 0 && level <= 100 && mounted) {
        setState(() => _deviceBatteryLevel = level);
      }
    } catch (_) {}
  }

  int get _batteryForDb => _deviceBatteryLevel ?? _demoBattery.round();

  Future<void> _sendActiveSignal({required String trigger}) async {
    if (_uid.isEmpty) return;
    try {
      await FirebaseFirestore.instance
          .collection('watchees')
          .doc(_uid)
          .update({
        'last_active_at': Timestamp.fromDate(DateTime.now()),
        'last_trigger_type': trigger,
        'battery_level': _batteryForDb,
      });
    } catch (e) {
      debugPrint('[WatcheeHome] 生存サイン送信失敗: $e');
    }
  }

  Future<void> _toggleInactiveThreshold(bool demo) async {
    if (_uid.isEmpty) return;
    await FirebaseFirestore.instance
        .collection('watchees')
        .doc(_uid)
        .update({
      'inactive_threshold_sec':
          demo ? demoInactiveThresholdSec : defaultInactiveThresholdSec,
    });
  }

  Future<void> _triggerVirtualEarthquake() async {
    if (_uid.isEmpty) return;
    await FirebaseFirestore.instance
        .collection('watchees')
        .doc(_uid)
        .update({
      'disaster_flag': true,
      'disaster_occurred_at': Timestamp.fromDate(DateTime.now()),
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('仮想地震（震度5強）を発生させました'),
        duration: Duration(seconds: 2),
      ));
    }
  }

  Future<void> _resetDisasterFlag() async {
    if (_uid.isEmpty) return;
    await FirebaseFirestore.instance
        .collection('watchees')
        .doc(_uid)
        .update({
      'disaster_flag': false,
      'disaster_occurred_at': null,
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('災害フラグをリセットしました'),
        duration: Duration(seconds: 2),
      ));
    }
  }

  Future<void> _writeDemoBattery(double value) async {
    if (_uid.isEmpty) return;
    await FirebaseFirestore.instance
        .collection('watchees')
        .doc(_uid)
        .update({'battery_level': value.round(), 'is_charging': false});
  }

  // ────────────────────────────────────────────────────────────────
  // ステータス色・アイコン変換
  // ────────────────────────────────────────────────────────────────

  Color _statusColor(SafetyRuleStatus s) {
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

  Color _statusBgColor(SafetyRuleStatus s) {
    switch (s) {
      case SafetyRuleStatus.alertDisaster:
        return const Color(0xFFFFF1F0);
      case SafetyRuleStatus.alertInactive:
        return const Color(0xFFFFF8F0);
      case SafetyRuleStatus.warningBattery:
        return const Color(0xFFFFFBF0);
      case SafetyRuleStatus.safe:
        return MimamoColors.primaryContainer;
    }
  }

  IconData _statusIcon(SafetyRuleStatus s) {
    switch (s) {
      case SafetyRuleStatus.alertDisaster:
        return Icons.crisis_alert;
      case SafetyRuleStatus.alertInactive:
        return Icons.warning_amber_outlined;
      case SafetyRuleStatus.warningBattery:
        return Icons.battery_alert_outlined;
      case SafetyRuleStatus.safe:
        return Icons.verified_user_outlined;
    }
  }

  // ────────────────────────────────────────────────────────────────
  // ビルド
  // ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_uid.isEmpty) {
      return const Scaffold(body: Center(child: Text('ログインが必要です')));
    }
    final selfAsync = ref.watch(watcheeSelfDocProvider(_uid));

    return Scaffold(
      backgroundColor: MimamoColors.background,
      appBar: AppBar(
        title: const Text('mimamo'),
        actions: [
          // 表示名設定ボタン
          IconButton(
            icon: const Icon(Icons.person_outline),
            tooltip: '表示名を設定',
            onPressed: () => _showDisplayNameDialog(context),
          ),
          IconButton(
            icon: const Icon(Icons.qr_code_2),
            tooltip: 'ペアリングコード',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => WatcheeCodeScreen(watcheeId: _uid),
            )),
          ),
          IconButton(
            icon: const Icon(Icons.manage_accounts_outlined),
            tooltip: 'ペアリング管理',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  PairListScreen(mode: PairListMode.watchee, userId: _uid),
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
                  content: const Text('ログアウトすると見守りが停止します。'),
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
              if (confirmed == true) await FirebaseAuth.instance.signOut();
            },
          ),
        ],
      ),
      body: selfAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('エラーが発生しました: $e')),
        data: (data) {
          final lastActiveAt =
              (data?['last_active_at'] as Timestamp?)?.toDate();
          final batteryLevel =
              data?['battery_level'] as int? ?? _batteryForDb;
          final prefecture = data?['prefecture'] as String? ?? '宮崎県';
          final disasterFlag = data?['disaster_flag'] as bool? ?? false;
          final disasterOccurredAt =
              (data?['disaster_occurred_at'] as Timestamp?)?.toDate();
          final thresholdSec = data?['inactive_threshold_sec'] as int? ??
              defaultInactiveThresholdSec;

          final status = evaluateSafetyStatus(
            now: DateTime.now(),
            disasterFlag: disasterFlag,
            lastActiveAt: lastActiveAt,
            disasterOccurredAt: disasterOccurredAt,
            batteryLevel: batteryLevel,
            inactiveThresholdSec: thresholdSec,
          );
          final isDemoThreshold = thresholdSec == demoInactiveThresholdSec;

          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildStatusCard(status),
                const SizedBox(height: 16),
                _buildInfoCard(
                    lastActiveAt: lastActiveAt,
                    batteryLevel: batteryLevel,
                    prefecture: prefecture),
                const SizedBox(height: 20),
                _buildDemoSection(
                    isDemoThreshold: isDemoThreshold,
                    batteryLevel: batteryLevel),
              ],
            ),
          );
        },
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────
  // ステータスカード
  // ────────────────────────────────────────────────────────────────

  Widget _buildStatusCard(SafetyRuleStatus status) {
    final isSafe = status == SafetyRuleStatus.safe;
    final statusColor = isSafe ? MimamoColors.safe : _statusColor(status);
    final bgColor = isSafe
        ? MimamoColors.primaryContainer.withValues(alpha: 0.4)
        : _statusBgColor(status);

    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
            color: statusColor.withValues(alpha: 0.3), width: 1.5),
        boxShadow: [
          BoxShadow(
              color: statusColor.withValues(alpha: 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4)),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isSafe ? Icons.verified_user_outlined : _statusIcon(status),
              size: 36,
              color: statusColor,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isSafe ? '見守り稼働中' : status.label,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: statusColor,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isSafe ? '操作は不要です。このままお使いください。' : status.description,
            style: const TextStyle(
                fontSize: 13, color: MimamoColors.textSecondary, height: 1.5),
            textAlign: TextAlign.center,
          ),
          if (!isSafe) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () async => AppSettings.openAppSettings(),
              icon: const Icon(Icons.settings_outlined, size: 16),
              label: const Text('設定を確認する'),
              style: OutlinedButton.styleFrom(
                foregroundColor: statusColor,
                side: BorderSide(color: statusColor, width: 1.5),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────
  // 情報カード
  // ────────────────────────────────────────────────────────────────

  Widget _buildInfoCard({
    required DateTime? lastActiveAt,
    required int batteryLevel,
    required String prefecture,
  }) {
    final batteryColor = batteryLevel <= batteryWarningThresholdPercent
        ? MimamoColors.alertWarning
        : MimamoColors.safe;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: MimamoColors.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
              color: MimamoColors.shadow,
              blurRadius: 6,
              offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        children: [
          _InfoRow(
            icon: Icons.schedule_outlined,
            label: '最終送信時刻',
            value: lastActiveAt != null
                ? '${formatElapsed(lastActiveAt)}  '
                    '（${lastActiveAt.hour}:${lastActiveAt.minute.toString().padLeft(2, '0')}）'
                : '未取得',
          ),
          _divider(),
          Row(
            children: [
              Icon(
                batteryLevel <= batteryWarningThresholdPercent
                    ? Icons.battery_alert
                    : Icons.battery_full,
                size: 18,
                color: MimamoColors.primary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('バッテリー残量',
                        style: TextStyle(
                            fontSize: 11,
                            color: MimamoColors.textSecondary)),
                    const SizedBox(height: 2),
                    Text('$batteryLevel%',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: batteryColor)),
                  ],
                ),
              ),
              _BatteryBar(level: batteryLevel, color: batteryColor),
            ],
          ),
          _divider(),
          _InfoRow(
            icon: Icons.location_on_outlined,
            label: '居住地域',
            value: prefecture,
          ),
        ],
      ),
    );
  }

  Widget _divider() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 10),
      child: Divider(height: 1, color: MimamoColors.divider),
    );
  }

  // ────────────────────────────────────────────────────────────────
  // デモセクション
  // ────────────────────────────────────────────────────────────────

  Widget _buildDemoSection({
    required bool isDemoThreshold,
    required int batteryLevel,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: MimamoColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: MimamoColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Icon(Icons.science_outlined,
                size: 16, color: MimamoColors.textSecondary),
            const SizedBox(width: 6),
            const Text('デモ・検証用',
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: MimamoColors.textPrimary)),
          ]),
          const SizedBox(height: 4),
          const Text('通常の使用には影響しません',
              style: TextStyle(
                  fontSize: 12, color: MimamoColors.textSecondary)),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('無活動判定',
                        style: TextStyle(
                            fontSize: 13,
                            color: MimamoColors.textPrimary)),
                    Text(isDemoThreshold ? '15秒（デモ）' : '24時間（通常）',
                        style: const TextStyle(
                            fontSize: 12,
                            color: MimamoColors.textSecondary)),
                  ],
                ),
              ),
              Switch(
                value: isDemoThreshold,
                onChanged: _toggleInactiveThreshold,
                activeThumbColor: MimamoColors.primary,
                activeTrackColor: MimamoColors.primaryContainer,
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: MimamoColors.divider),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _triggerVirtualEarthquake,
            icon: const Icon(Icons.crisis_alert, size: 16),
            label: const Text('仮想地震（震度5強）を発生'),
            style: FilledButton.styleFrom(
              backgroundColor: MimamoColors.alertDanger,
              foregroundColor: Colors.white,
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _resetDisasterFlag,
            icon: const Icon(Icons.restart_alt, size: 16),
            label: const Text('災害フラグをリセット'),
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: MimamoColors.divider),
          const SizedBox(height: 10),
          Text(
            'バッテリーシミュレーション${_deviceBatteryLevel != null ? '（端末値取得中）' : ''}',
            style: const TextStyle(
                fontSize: 12, color: MimamoColors.textSecondary),
          ),
          SliderTheme(
            data: SliderThemeData(
              activeTrackColor:
                  _demoBattery <= batteryWarningThresholdPercent
                      ? MimamoColors.alertWarning
                      : MimamoColors.primary,
              thumbColor:
                  _demoBattery <= batteryWarningThresholdPercent
                      ? MimamoColors.alertWarning
                      : MimamoColors.primary,
              inactiveTrackColor: MimamoColors.surfaceVariant,
            ),
            child: Slider(
              value: _demoBattery,
              min: 0,
              max: 100,
              divisions: 20,
              label: '${_demoBattery.round()}%',
              onChanged: (v) {
                setState(() => _demoBattery = v);
                if (_deviceBatteryLevel == null) _writeDemoBattery(v);
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 共通ウィジェット（トップレベル）
// ---------------------------------------------------------------------------

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: MimamoColors.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 11, color: MimamoColors.textSecondary)),
              const SizedBox(height: 2),
              Text(value,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: MimamoColors.textPrimary,
                  )),
            ],
          ),
        ),
      ],
    );
  }
}

class _BatteryBar extends StatelessWidget {
  final int level;
  final Color color;

  const _BatteryBar({required this.level, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            level <= batteryWarningThresholdPercent
                ? Icons.battery_alert
                : Icons.battery_full,
            size: 14,
            color: color,
          ),
          const SizedBox(width: 4),
          Text('$level%',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: color)),
        ],
      ),
    );
  }
}
