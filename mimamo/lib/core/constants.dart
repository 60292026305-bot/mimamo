/// アプリ全体で使用する定数を定義するファイル。
///
/// 設計書の要件（Requirements 1.1）に基づき、以下の定数を定義する。
library;

/// 無活動検知のデフォルト時間（時間単位）。
/// Watcheeが8時間活動なしの場合にInactivityAlertを生成する。
const int inactivityDefaultHours = 8;

/// Watchee1人に対してペアリング可能なWatcherの最大数。
const int maxWatchersPerWatchee = 5;

/// Watcher1人が監視できるWatcheeの最大数。
const int maxWatcheesPerWatcher = 10;

/// PairingCodeの文字数（英大文字A–Zおよび数字0–9の6文字）。
const int pairingCodeLength = 6;

/// PairingCodeの有効期限（分単位）。生成から15分後に失効する。
const int pairingCodeExpiryMinutes = 15;

/// 認証コードの有効期限（分単位）。発行から10分以内に入力する必要がある。
const int verificationCodeExpiryMinutes = 10;

/// 認証コードの最大試行回数。5回連続で失敗するとロックアウトされる。
const int verificationMaxAttempts = 5;

/// ロックアウト時間（分単位）。認証コードを5回連続で誤入力した後のロック時間。
const int lockoutMinutes = 10;

/// Watcheeからの応答がない場合に「no_response」ステータスに更新するまでの時間（時間単位）。
const int noResponseThresholdHours = 24;

/// ローカルキャッシュの最大有効期間（時間単位）。
/// 24時間を超えたキャッシュは古いデータとして警告を表示する。
const int cacheMaxAgeHours = 24;
