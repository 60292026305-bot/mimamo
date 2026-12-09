/// アプリ固有の例外クラスを定義するファイル。
///
/// 各例外は [Exception] を実装し、ドメインごとに分類される。
library;

/// ペアリング操作に関する例外の基底クラス。
///
/// 使用例：
/// - 無効または期限切れのPairingCode入力
/// - Watcheeのペア数上限（5人）超過
/// - WatcherのWatchee監視数上限（10人）超過
/// - 使用済みのPairingCodeによる再利用試行
class PairingException implements Exception {
  /// エラーの詳細メッセージ。
  final String message;

  const PairingException(this.message);

  @override
  String toString() => 'PairingException: $message';
}

/// 認証操作に関する例外の基底クラス。
///
/// 使用例：
/// - 認証コードの連続誤入力によるロックアウト
/// - 認証コードの有効期限切れ
/// - 無効なメールアドレス・電話番号形式
/// - パスワード強度不足
class AuthException implements Exception {
  /// エラーの詳細メッセージ。
  final String message;

  const AuthException(this.message);

  @override
  String toString() => 'AuthException: $message';
}

/// 地域設定操作に関する例外の基底クラス。
///
/// 使用例：
/// - 都道府県または市区町村が未選択のまま保存しようとした場合
/// - 無効な都道府県コード・市区町村コードの組み合わせ
class RegionException implements Exception {
  /// エラーの詳細メッセージ。
  final String message;

  const RegionException(this.message);

  @override
  String toString() => 'RegionException: $message';
}

/// アラート生成・配信に関する例外の基底クラス。
///
/// 使用例：
/// - オフライン時のアラートキュー操作エラー
/// - FCM通知送信失敗
/// - 重複アラートの検出
class AlertException implements Exception {
  /// エラーの詳細メッセージ。
  final String message;

  const AlertException(this.message);

  @override
  String toString() => 'AlertException: $message';
}
