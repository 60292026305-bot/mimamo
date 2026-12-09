/// ルールベース安否判定エンジン（新MVP要件）。
///
/// AI・機械学習を一切使わない、完全に決定論的な if 文による4段階判定。
/// 以下の優先順位（上から順）でステータスを決定する:
///
/// 優先1 [緊急: 災害発生・未確認] (ALERT_DISASTER)
///   disaster_flag == true かつ last_active_at < disaster_occurred_at
///
/// 優先2 [警告: 長時間無活動] (ALERT_INACTIVE)
///   (現在時刻 - last_active_at) >= inactive_threshold_sec
///
/// 優先3 [注意: バッテリー低下] (WARNING_BATTERY)
///   battery_level <= 15
///
/// 優先4 [無事] (SAFE)
///   上記以外。災害発生後に last_active_at が disaster_occurred_at を
///   超えて更新された場合も自動的に SAFE へ復帰する。
library;

/// ルールベース判定による Watchee の安否ステータス。
enum SafetyRuleStatus {
  /// 優先1: 災害発生後、生存サイン未確認。
  alertDisaster,

  /// 優先2: 設定された閾値以上、活動が検知されていない。
  alertInactive,

  /// 優先3: バッテリー残量が15%以下（非充電中想定）。
  warningBattery,

  /// 優先4: 異常なし。
  safe,
}

/// [SafetyRuleStatus] の表示用ユーティリティ。
extension SafetyRuleStatusExtension on SafetyRuleStatus {
  /// UI 表示用の日本語ラベル。
  String get label {
    switch (this) {
      case SafetyRuleStatus.alertDisaster:
        return '災害発生・未確認';
      case SafetyRuleStatus.alertInactive:
        return '長時間無活動';
      case SafetyRuleStatus.warningBattery:
        return 'バッテリー低下';
      case SafetyRuleStatus.safe:
        return '無事';
    }
  }

  /// バッジの短縮ラベル。
  String get shortLabel {
    switch (this) {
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

  /// 説明文（Watcher向け）。
  String get description {
    switch (this) {
      case SafetyRuleStatus.alertDisaster:
        return '居住地域で災害が発生し、その後のスマホの動きが確認できていません。安否を確認してください。';
      case SafetyRuleStatus.alertInactive:
        return '設定した時間以上、スマホの利用が確認できていません。';
      case SafetyRuleStatus.warningBattery:
        return 'スマホのバッテリー残量が少なく、見守りが途切れる可能性があります。';
      case SafetyRuleStatus.safe:
        return '問題は検知されていません。';
    }
  }
}

/// バッテリー低下警告の閾値（%）。
const int batteryWarningThresholdPercent = 15;

/// 無活動判定のデフォルト閾値（秒）: 24時間。
const int defaultInactiveThresholdSec = 86400;

/// デモモード用の短縮閾値（秒）。
const int demoInactiveThresholdSec = 15;

// ---------------------------------------------------------------------------
// 判定関数
// ---------------------------------------------------------------------------

/// ルールベースで Watchee の安否ステータスを判定する。
///
/// 判定は完全に決定論的な if 文の連鎖であり、判定結果は入力のみに依存する。
///
/// - [now]: 判定基準時刻（通常は DateTime.now()）
/// - [disasterFlag]: 災害発生フラグ
/// - [lastActiveAt]: 最終活動検知時刻（未取得可）
/// - [disasterOccurredAt]: 災害発生時刻（未設定可）
/// - [batteryLevel]: バッテリー残量（0〜100）
/// - [inactiveThresholdSec]: 無活動判定の閾値（秒）
///
/// 優先1: disaster_flag == true かつ last_active_at < disaster_occurred_at
///        （last_active_at が null の場合も「未確認」として緊急扱い）
/// 優先2: (now - last_active_at) >= inactive_threshold_sec
///        （last_active_at が null の場合も無活動扱い）
/// 優先3: battery_level <= 15
/// 優先4: 上記以外（SAFE）
SafetyRuleStatus evaluateSafetyStatus({
  required DateTime now,
  required bool disasterFlag,
  DateTime? lastActiveAt,
  DateTime? disasterOccurredAt,
  required int batteryLevel,
  required int inactiveThresholdSec,
}) {
  // ── 優先1: 災害発生・未確認 ──────────────────────────────────────
  // disaster_flag が立っており、かつ災害発生以降に活動が確認されていない場合。
  // last_active_at が disaster_occurred_at より後なら、活動が確認できている
  // （= 災害後にスマホが動いた）ので緊急からは外れる。
  if (disasterFlag) {
    final hasActivityAfterDisaster = lastActiveAt != null &&
        disasterOccurredAt != null &&
        lastActiveAt.isAfter(disasterOccurredAt);

    if (!hasActivityAfterDisaster) {
      return SafetyRuleStatus.alertDisaster;
    }
    // 災害後に活動が確認できている場合は以降のルールで判定を続ける
    // （FR-4: 災害発生後に last_active_at が更新されたら自動的に SAFE へ復帰）
  }

  // ── 優先2: 長時間無活動 ─────────────────────────────────────────
  if (lastActiveAt == null) {
    // 一度も活動が記録されていない場合も無活動とみなす
    return SafetyRuleStatus.alertInactive;
  }

  final elapsedSec = now.difference(lastActiveAt).inSeconds;
  if (elapsedSec >= inactiveThresholdSec) {
    return SafetyRuleStatus.alertInactive;
  }

  // ── 優先3: バッテリー低下 ───────────────────────────────────────
  if (batteryLevel <= batteryWarningThresholdPercent) {
    return SafetyRuleStatus.warningBattery;
  }

  // ── 優先4: 無事 ────────────────────────────────────────────────
  return SafetyRuleStatus.safe;
}

/// 経過時間を表示用の文字列に整形する（例: 「たった今」「5分前」「2時間前」「3日前」）。
String formatElapsed(DateTime? lastActiveAt, {DateTime? now}) {
  if (lastActiveAt == null) return '未取得';
  final n = now ?? DateTime.now();
  final diff = n.difference(lastActiveAt);
  if (diff.isNegative) return 'たった今';
  if (diff.inMinutes < 1) return 'たった今';
  if (diff.inHours < 1) return '${diff.inMinutes}分前';
  if (diff.inDays < 1) return '${diff.inHours}時間前';
  return '${diff.inDays}日前';
}
