/// Watcheeホーム画面（新MVP要件・シンプル1画面）。
///
/// - 画面表示時・フォアグラウンド復帰時・60秒タイマーで
///   `last_active_at` と `battery_level` を自動でDBに書き込む（操作ゼロ設計）
/// - UIは「見守り稼働中（操作不要）」のステータス表示と
///   最終送信時刻・バッテリー残量のみを表示する
/// - デモ用トリガー（無活動閾値の短縮トグル・仮想地震・バッテリースライダー）
///   を画面下部に配置する（FR-6 相当）
library;

import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:app_settings/app_settings.dart';

import '../../core/safety_rule_engine.dart';
import '../pairing/pair_list_screen.dart';
import '../pairing/watchee_code_screen.dart';

// ---------------------------------------------------------------------------
// Provider
// ---------------------------------------------------------------------------

/// Watchee 自身の watchees ドキュメントをリアルタイム購読する。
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

/// Watchee 向けホーム画面。
class WatcheeHomeScreen extends ConsumerStatefulWidget {
  const WatcheeHomeScreen({super.key});

  @override
  ConsumerState<WatcheeHomeScreen> createState() => _WatcheeHomeScreenState();
}

class _WatcheeHomeScreenState extends ConsumerState<WatcheeHomeScreen>
    with WidgetsBindingObserver {
  // ────────────────────────────────────────
  // 内部状態
  // ────────────────────────────────────────

  /// アプリ内ハートビートタイマー（60秒ごとに last_active_at を更新）。
  Timer? _heartbeatTimer;

  /// UI表示刷新タイマー（最終送信時刻の「○○前」表示を更新）。
  Timer? _uiTimer;

  /// 端末のバッテリー残量（取得失敗・非対応プラットフォームでは null）。
  int? _deviceBatteryLevel;

  /// デモ用バッテリー値（端末取得不可時のフォールバック兼スライダー値）。
  double _demoBattery = 100;

  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  // ────────────────────────────────────────
  // ライフサイクル
  // ────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // 端末のバッテリー残量を取得
    _loadDeviceBattery();

    // 画面表示時に生存サインを送信
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sendActiveSignal(trigger: 'app_open');
    });

    // 60秒ごとのハートビート
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      _sendActiveSignal(trigger: 'periodic');
    });

    // 15秒ごとにUI表示を更新（「○○前」表記の刷新）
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
    // フォアグラウンド復帰時に生存サインを送信（新MVP要件）
    if (state == AppLifecycleState.resumed) {
      _sendActiveSignal(trigger: 'app_open');
    }
  }

  // ────────────────────────────────────────
  // バッテリー取得
  // ────────────────────────────────────────

  Future<void> _loadDeviceBattery() async {
    try {
      final battery = Battery();
      final level = await battery.batteryLevel;
      if (level >= 0 && level <= 100 && mounted) {
        setState(() => _deviceBatteryLevel = level);
      }
    } catch (_) {
      // 非対応プラットフォーム等では null のまま（スライダー値を使う）
    }
  }

  /// DBに書き込むバッテリー値。
  int get _batteryForDb =>
      _deviceBatteryLevel ?? _demoBattery.round();

  // ────────────────────────────────────────
  // 生存サイン送信
  // ────────────────────────────────────────

  /// `last_active_at` と `battery_level` を DB に書き込む。
  ///
  /// [trigger] は lastTriggerType に記録するトリガー種別
  /// （app_open / periodic / charging）。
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

  // ────────────────────────────────────────
  // デモ用トリガー
  // ────────────────────────────────────────

  /// 無活動閾値をデモ（15秒）⇔ 通常（24時間）で切り替える。
  Future<void> _toggleInactiveThreshold(bool demo) async {
    if (_uid.isEmpty) return;
    await FirebaseFirestore.instance
        .collection('watchees')
        .doc(_uid)
        .update({
      'inactive_threshold_sec': demo ? demoInactiveThresholdSec : defaultInactiveThresholdSec,
    });
  }

  /// 仮想地震（震度5強）を発生させるデモトリガー。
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

  /// 災害フラグをリセットする（デモ用）。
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

  /// デモ用バッテリー値をDBに書き込む（スライダー操作時）。
  Future<void> _writeDemoBattery(double value) async {
    if (_uid.isEmpty) return;
    await FirebaseFirestore.instance
        .collection('watchees')
        .doc(_uid)
        .update({
      'battery_level': value.round(),
      'is_charging': false,
    });
  }

  // ────────────────────────────────────────
  // ビルド
  // ────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (_uid.isEmpty) {
      return const Scaffold(
          body: Center(child: Text('ログインが必要です')));
    }

    final selfAsync = ref.watch(watcheeSelfDocProvider(_uid));

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        title: const Text('mimamo'),
        centerTitle: true,
        actions: [
          // ペアリングコード表示
          IconButton(
            icon: const Icon(Icons.qr_code_2),
            tooltip: 'ペアリングコード',
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => WatcheeCodeScreen(watcheeId: _uid),
              ));
            },
          ),
          // Pair一覧
          IconButton(
            icon: const Icon(Icons.manage_accounts_outlined),
            tooltip: 'ペアリング管理',
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => PairListScreen(
                  mode: PairListMode.watchee,
                  userId: _uid,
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
                  content: const Text('ログアウトすると見守りが停止します。'),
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
      body: selfAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('エラーが発生しました: $e')),
        data: (data) {
          final lastActiveAt =
              (data?['last_active_at'] as Timestamp?)?.toDate();
          final batteryLevel =
              data?['battery_level'] as int? ?? _batteryForDb;
          final prefecture =
              data?['prefecture'] as String? ?? '宮崎県';
          final disasterFlag = data?['disaster_flag'] as bool? ?? false;
          final disasterOccurredAt =
              (data?['disaster_occurred_at'] as Timestamp?)?.toDate();
          final thresholdSec =
              data?['inactive_threshold_sec'] as int? ??
                  defaultInactiveThresholdSec;

          // 自分の現在ステータス（ルールエンジンで判定）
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
            padding: const EdgeInsets.symmetric(
                horizontal: 24, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── ステータス表示（メイン） ─────────────────────
                _buildStatusCard(context, status, colorScheme),

                const SizedBox(height: 16),

                // ── 情報カード: 最終送信時刻・バッテリー・居住地域 ──
                _buildInfoCards(
                  context,
                  lastActiveAt: lastActiveAt,
                  batteryLevel: batteryLevel,
                  prefecture: prefecture,
                  colorScheme: colorScheme,
                ),

                const SizedBox(height: 24),

                // ── デモ用コントロール ──────────────────────────
                _buildDemoSection(
                  context,
                  isDemoThreshold: isDemoThreshold,
                  batteryLevel: batteryLevel,
                  colorScheme: colorScheme,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ────────────────────────────────────────
  // ステータスカード
  // ────────────────────────────────────────

  Widget _buildStatusCard(
    BuildContext context,
    SafetyRuleStatus status,
    ColorScheme colorScheme,
  ) {
    final isSafe = status == SafetyRuleStatus.safe;
    final color = isSafe ? Colors.green.shade600 : Colors.orange.shade700;

    return Card(
      elevation: 2,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                isSafe
                    ? Icons.verified_user_outlined
                    : Icons.notifications_active_outlined,
                size: 52,
                color: color,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              isSafe ? '見守り稼働中' : status.label,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: color,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              isSafe
                  ? '操作は不要です。このままお使いください。'
                  : status.description,
              style: TextStyle(
                fontSize: 14,
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            // 権限不足（警告・注意）のとき設定アプリへのリンクを表示（Req 9.3）
            if (!isSafe) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () async {
                  // OS の設定アプリを直接開く（Req 9.3）
                  await AppSettings.openAppSettings();
                },
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: const Text('設定を確認する'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ────────────────────────────────────────
  // 情報カード
  // ────────────────────────────────────────

  Widget _buildInfoCards(
    BuildContext context, {
    required DateTime? lastActiveAt,
    required int batteryLevel,
    required String prefecture,
    required ColorScheme colorScheme,
  }) {
    final batteryColor = batteryLevel <= batteryWarningThresholdPercent
        ? Colors.orange.shade700
        : Colors.green.shade600;

    return Card(
      elevation: 1,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _InfoRow(
              icon: Icons.schedule_outlined,
              label: '最終送信時刻',
              value: lastActiveAt != null
                  ? '${formatElapsed(lastActiveAt)}（${lastActiveAt.hour}:${lastActiveAt.minute.toString().padLeft(2, '0')}）'
                  : '未取得',
            ),
            const Divider(height: 20),
            _InfoRow(
              icon: Icons.battery_std_outlined,
              label: 'バッテリー残量',
              value: '$batteryLevel%',
              valueColor: batteryColor,
              trailing: _BatteryIndicator(level: batteryLevel),
            ),
            const Divider(height: 20),
            _InfoRow(
              icon: Icons.location_on_outlined,
              label: '居住地域',
              value: prefecture,
            ),
          ],
        ),
      ),
    );
  }

  // ────────────────────────────────────────
  // デモ用セクション
  // ────────────────────────────────────────

  Widget _buildDemoSection(
    BuildContext context, {
    required bool isDemoThreshold,
    required int batteryLevel,
    required ColorScheme colorScheme,
  }) {
    return Card(
      elevation: 1,
      color: colorScheme.surfaceContainerLow,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.science_outlined,
                    size: 18, color: colorScheme.tertiary),
                const SizedBox(width: 6),
                Text(
                  'デモ・検証用コントロール',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '通常の使用には影響しません。動作確認にご利用ください。',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),

            // ── 無活動閾値トグル ──────────────────────────────
            SwitchListTile(
              title: Text(
                '無活動判定をデモモードにする（15秒）',
                style: const TextStyle(fontSize: 14),
              ),
              subtitle: Text(
                isDemoThreshold ? '現在: 15秒（デモ）' : '現在: 24時間（通常）',
                style: const TextStyle(fontSize: 12),
              ),
              value: isDemoThreshold,
              onChanged: (v) => _toggleInactiveThreshold(v),
              contentPadding: EdgeInsets.zero,
            ),
            const Divider(height: 8),

            // ── 仮想地震ボタン ────────────────────────────────
            FilledButton.icon(
              onPressed: _triggerVirtualEarthquake,
              icon: const Icon(Icons.crisis_alert, size: 18),
              label: const Text('仮想地震（震度5強）を発生させる'),
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _resetDisasterFlag,
              icon: const Icon(Icons.restart_alt, size: 18),
              label: const Text('災害フラグをリセット'),
            ),
            const SizedBox(height: 16),

            // ── バッテリースライダー ──────────────────────────
            Text(
              'バッテリー残量のシミュレーション（端末取得不可時のみ反映）'
              '${_deviceBatteryLevel != null ? ' ※端末値を取得中' : ''}',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            Slider(
              value: _demoBattery,
              min: 0,
              max: 100,
              divisions: 20,
              label: '${_demoBattery.round()}%',
              activeColor: _demoBattery <= batteryWarningThresholdPercent
                  ? Colors.orange.shade700
                  : Colors.green.shade600,
              onChanged: (v) {
                setState(() => _demoBattery = v);
                // 端末のバッテリーが取得できない場合のみDBに反映
                if (_deviceBatteryLevel == null) {
                  _writeDemoBattery(v);
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _InfoRow
// ---------------------------------------------------------------------------

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? valueColor;
  final Widget? trailing;

  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  )),
              Text(
                value,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: valueColor,
                ),
              ),
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// _BatteryIndicator
// ---------------------------------------------------------------------------

class _BatteryIndicator extends StatelessWidget {
  final int level;

  const _BatteryIndicator({required this.level});

  @override
  Widget build(BuildContext context) {
    final color = level <= batteryWarningThresholdPercent
        ? Colors.orange.shade700
        : Colors.green.shade600;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            level <= batteryWarningThresholdPercent
                ? Icons.battery_alert
                : Icons.battery_full,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            '$level%',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
