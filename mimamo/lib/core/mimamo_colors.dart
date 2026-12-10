/// mimamo アプリのカラーパレット定義。
///
/// 参考デザインに合わせた深緑×クリーム白のナチュラルグリーン系テーマ。
/// アプリ全体からこのファイルを参照してカラーを統一する。
library;

import 'package:flutter/material.dart';

/// mimamo アプリのカラーパレット。
///
/// 参考デザイン: 深緑（ダークグリーン）×白×薄いベージュ/クリームのナチュラル系。
class MimamoColors {
  MimamoColors._();

  // ─── プライマリ ─────────────────────────────────────────────────

  /// プライマリ（深緑）: ボタン・アクティブ要素・チェックマーク
  static const Color primary = Color(0xFF3D6B2C);

  /// プライマリ明るめ（ミドルグリーン）: FAB・強調ボタン
  static const Color primaryLight = Color(0xFF4E8A39);

  /// プライマリ暗め（ダークグリーン）: AppBar 背景
  static const Color primaryDark = Color(0xFF2A4A1D);

  /// プライマリコンテナ（薄い緑）: 選択状態・チップ背景
  static const Color primaryContainer = Color(0xFFD4E8C2);

  /// アクセント（明るい黄緑）: バッジ・ハイライト
  static const Color accent = Color(0xFF7CB859);

  // ─── 背景・サーフェス ────────────────────────────────────────────

  /// アプリ背景（ごく薄いクリーム）
  static const Color background = Color(0xFFF5F4F0);

  /// カード・シート背景（白）
  static const Color surface = Color(0xFFFFFFFF);

  /// 区切り・低コントラスト背景
  static const Color surfaceVariant = Color(0xFFEEEDE8);

  // ─── アラートステータス ──────────────────────────────────────────

  /// 緊急アラート（ALERT_DISASTER / ALERT_INACTIVE）
  static const Color alertDanger = Color(0xFFD93025);

  /// 警告（ALERT_INACTIVE の軽いもの・WARNING_BATTERY）
  static const Color alertWarning = Color(0xFFE8821A);

  /// 注意（WARNING_BATTERY）
  static const Color alertCaution = Color(0xFFF5B800);

  /// 安全（SAFE）
  static const Color safe = Color(0xFF3D6B2C);

  /// 応答なし・グレー
  static const Color noResponse = Color(0xFF9E9E9E);

  // ─── テキスト ───────────────────────────────────────────────────

  /// メインテキスト
  static const Color textPrimary = Color(0xFF1C1C1E);

  /// サブテキスト・ラベル
  static const Color textSecondary = Color(0xFF6B7280);

  /// 無効テキスト
  static const Color textDisabled = Color(0xFFB0B0A8);

  // ─── ユーティリティ ─────────────────────────────────────────────

  /// 区切り線
  static const Color divider = Color(0xFFE0DFDA);

  /// ボーダー（入力欄・カード枠線）
  static const Color border = Color(0xFFCCCCC8);

  /// シャドウカラー
  static const Color shadow = Color(0x1A000000);
}
