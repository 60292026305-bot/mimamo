# Implementation Plan: mimamo（見守りアプリ）

## Overview

Flutter（Dart）を用いて、Watchee（見守られる側）とWatcher（見守る側）の2ロールを持つ安否確認アプリを実装する。Firebase（Auth / Firestore / Cloud Functions / FCM）をバックエンドとし、Riverpodで状態管理、Hiveでローカルキャッシュを提供する。実装はプロジェクト基盤→認証→ペアリング→地域設定→行動検知→災害検知→通知→UI→オフライン耐性の順に積み上げ、最後に全体を結線する。

---

## Tasks

- [x] 1. プロジェクト構成・共通基盤のセットアップ
  - [x] 1.1 Flutterプロジェクトを新規作成し、ディレクトリ構造（`lib/core`, `lib/features`, `lib/services`, `lib/models`, `test/`）を確立する
    - `pubspec.yaml` に `firebase_core`, `firebase_auth`, `cloud_firestore`, `firebase_messaging`, `flutter_background_service`, `workmanager`, `sensors_plus`, `screen_state`, `hive_flutter`, `riverpod`, `flutter_riverpod`, `glados`（テスト用）を追加する
    - `lib/core/constants.dart` にアプリ全体の定数（inactivityDefaultHours=8, maxWatchersPerWatchee=5, maxWatcheesPerWatcher=10, pairingCodeLength=6, pairingCodeExpiryMinutes=15, verificationCodeExpiryMinutes=10, verificationMaxAttempts=5, lockoutMinutes=10, noResponseThresholdHours=24, cacheMaxAgeHours=24）を定義する
    - `lib/core/errors.dart` にアプリ固有の例外クラス（`PairingException`, `AuthException`, `RegionException`, `AlertException`）を定義する
    - _Requirements: 1.1_

  - [x] 1.2 Dartデータモデルクラスを実装する
    - `lib/models/` に `SafetyStatusValue`（enum）, `Region`, `CachedSafetyStatus`, `AlertRecord`, `AlertType`（enum）, `PairingCode`, `AlertPayload` を設計書の定義どおりに実装する
    - 各モデルに `toJson` / `fromJson` メソッドを実装してFirestoreとのシリアライズを可能にする
    - `CachedSafetyStatus.isExpired` ゲッターで24時間経過判定を実装する
    - _Requirements: 7.1, 10.4_

  - [x] 1.3 Firestoreセキュリティルールを作成する
    - `firestore.rules` に各コレクション（`users`, `watchees`, `pairs`, `pairingCodes`, `alerts`, `disasterEventsSent`）のread/writeルールを実装する
    - Watcherは自分のPairに紐づくWatcheeのデータのみ読み取り可能、解除済みPairのアクセスは拒否する
    - WatcheeのSafetyStatusはWatcheeのみ書き込み可能（Cloud Functions経由除く）
    - _Requirements: 3.8, 9.4_

  - [ ]* 1.4 Firestoreセキュリティルールのユニットテストを書く
    - `@firebase/rules-unit-testing` を使い、各ロールのアクセス可否パターンを検証する
    - Pair解除後のWatcherアクセスが拒否されることを確認する
    - _Requirements: 3.8_

- [x] 2. ユーザー登録・認証の実装
  - [x] 2.1 入力バリデーション関数を実装する
    - `lib/core/validators.dart` にメール（RFC 5322）, パスワード（8〜128文字・大文字・小文字・数字各1字以上）, 電話番号（E.164）のバリデーション関数を実装する
    - _Requirements: 2.2, 2.6_

  - [ ]* 2.2 認証バリデーションのユニットテストを書く
    - 有効・無効なメール形式、パスワード強度、E.164電話番号の各ケースをテストする
    - _Requirements: 2.2, 2.6_

  - [x] 2.3 `AuthService` を実装する
    - `lib/services/auth_service.dart` に `register`, `verifyCode`, `login`, `logout` メソッドを実装する
    - Firebase Authentication（電話番号 / メール+パスワード）を使用する
    - 検証コードの発行は30秒以内、コードは10分で失効する
    - 5回連続失敗で10分ロックアウト（試行カウントをFirestoreに保持）
    - パスワードはFirebase Authに委譲し、平文保存しない
    - クレデンシャルはiOS Keychain（`flutter_secure_storage`）/ Android EncryptedSharedPreferencesに保存する
    - _Requirements: 2.2, 2.3, 2.4, 2.5, 2.7, 2.8_

  - [ ]* 2.4 認証コードロックアウトのプロパティテストを書く
    - **Property 8: 認証コードのロックアウト**
    - **Validates: Requirements 2.4**
    - `// Feature: mimamo, Property 8: 5回連続失敗後は10分間すべての試行が拒否される`
    - `glados` で0〜4回の失敗では通過、5回以降は常に拒否されることを検証する

  - [x] 2.5 ロール選択・登録・認証UIを実装する
    - `lib/features/auth/` にロール選択画面, 登録画面, 認証コード入力画面を実装する
    - フォームバリデーションはリアルタイムでインラインエラーを表示する
    - 認証コード入力画面にロックアウト残時間カウントダウンを表示する
    - _Requirements: 2.1, 2.3, 2.4, 2.5, 2.6_

- [x] 3. 家族ペアリング（Pair登録）の実装
  - [x] 3.1 `PairingService` を実装する
    - `lib/services/pairing_service.dart` に `generateCode`, `redeemCode`, `dissolve` メソッドを実装する
    - `generateCode`: A-Z・0-9の6文字をランダム生成し、Firestoreの `pairingCodes` コレクションに保存（expiresAt=生成から15分後, used=false）
    - `redeemCode`: 有効期限・使用済みフラグ・Pair上限（Watchee側5, Watcher側10）をすべてチェックしてからPairを確立する
    - `dissolve`: PairのstatusをdissolvedにしてFirestoreに保存し、両者に通知する
    - _Requirements: 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 3.8, 3.9_

  - [ ]* 3.2 PairingCodeの有効性プロパティテストを書く
    - **Property 1: PairingCode は一意で有効期限内にのみ使用可能**
    - **Validates: Requirements 3.2, 3.3, 3.9**
    - `// Feature: mimamo, Property 1: 使用済みまたは期限切れコードでは常にPair確立が失敗する`
    - `glados` で任意の使用済み・期限切れコードに対して `redeemCode` が必ず失敗することを検証する

  - [ ]* 3.3 Pair数制限のプロパティテストを書く
    - **Property 2: Pair数制限の保持**
    - **Validates: Requirements 3.4, 3.5, 3.6, 3.7**
    - `// Feature: mimamo, Property 2: どんなペアリング操作でも上限（Watchee5/Watcher10）を超えない`
    - `glados` で任意のペアリング操作の組み合わせに対して上限を超えないことを検証する

  - [ ]* 3.4 PairingServiceのユニットテストを書く
    - コード生成（文字種・長さ・有効期限）、コード検証、Pair解除の各ケースをテストする
    - _Requirements: 3.1, 3.8_

  - [x] 3.5 ペアリングUIを実装する
    - Watchee向けコード表示画面（6文字コード + 残り時間）とWatcher向けコード入力画面を実装する
    - エラーメッセージ（無効コード・期限切れ・上限超過）を表示する
    - Pair確立・解除後に両者へ通知が届くことをUIで反映する
    - _Requirements: 3.1, 3.2, 3.3, 3.4, 3.5, 3.8_

- [x] 4. Watcheeの居住地域設定の実装
  - [x] 4.1 地域データと `RegionService` を実装する
    - `lib/services/region_service.dart` を実装する
    - JIS X 0401（都道府県コード）とJIS X 0402（市区町村コード）のデータをアセットJSONとして同梱する
    - `saveRegion`: Firestoreの `watchees/{watcheeId}.region` を更新し、全ペアWatcherに変更通知する
    - Region未設定時は `safetyStatus = "no_region"` をFirestoreに保存する
    - _Requirements: 4.1, 4.2, 4.3, 4.4, 4.5, 4.6_

  - [ ]* 4.2 Regionバリデーションのユニットテストを書く
    - 都道府県・市区町村コードの有効な組み合わせ、片方未選択、両方未選択のケースをテストする
    - _Requirements: 4.3_

  - [x] 4.3 地域設定UIを実装する
    - `lib/features/region/` に階層ピッカー（都道府県→市区町村）を実装する
    - 両方選択されるまで保存ボタンを無効化する
    - 初期設定時にスキップボタンを表示し、スキップ時は `no_region` ステータスを設定する
    - _Requirements: 4.1, 4.3, 4.4_

- [x] 5. チェックポイント — 認証・ペアリング・地域設定のテストを全てパスさせる
  - 全テストがパスすることを確認し、疑問点があればユーザーに確認する。

- [x] 6. ActivityMonitor（行動検知）サービスの実装
  - [x] 6.1 ActivityMonitorServiceの中核ロジックを実装する
    - `lib/services/activity_monitor_service.dart` に `ActivityMonitorService` 実装クラスを作成する
    - `sensors_plus` の加速度センサーイベントを購読し、`ambientThreshold` 超過の揺れを活動として記録する
    - `screen_state` パッケージでスクリーンオン/オフイベントを活動として記録する
    - 最終活動時刻とheartbeat時刻をLocalCacheとFirestoreに書き込む
    - ネットワーク未接続時はLocalCacheにキューイングする
    - _Requirements: 5.1, 5.2, 5.5, 5.7_

  - [x] 6.2 Androidバックグラウンドサービス（Foreground Service）を実装する
    - `flutter_background_service` を使ってForeground Serviceを設定する
    - 60秒ごとのループでActivityMonitorServiceのセンサー読み取りとheartbeat送信を実行する
    - `START_STICKY` フラグでOS終了時の60秒以内自動再起動を設定する
    - _Requirements: 1.2, 1.4_

  - [x] 6.3 iOSバックグラウンド実行（BGAppRefreshTask）を実装する
    - `workmanager` で `BGAppRefreshTask` を登録し、heartbeatを送信する
    - Cloud FunctionsからのFCM Silent Pushを受信してバックグラウンドフェッチをトリガーする処理を実装する
    - _Requirements: 1.2, 1.5_

  - [x] 6.4 InactivityAlert判定ロジックをCloud Functionとして実装する
    - `functions/src/checkInactivity.ts` を実装する（Cloud Scheduler: 15分ごと）
    - Firestoreの全Watcheeのheartbeatを走査し、8時間以上無活動かつ07:00〜23:00（Watcheeのタイムゾーン）の条件を判定する
    - 1監視ウィンドウにつき1件のみInactivityAlertを生成する（冪等性）
    - `inactivityThresholdHours` のカスタム値（4〜24時間）を参照する
    - _Requirements: 5.2, 5.3, 5.5_

  - [ ]* 6.5 ActivityMonitorのユニットテストを書く
    - 活動検知ロジック、デフォルト・カスタム閾値、07:00〜23:00ウィンドウ判定のテストを書く
    - _Requirements: 5.2, 5.3, 5.5_

  - [ ]* 6.6 InactivityAlert冪等性のプロパティテストを書く
    - **Property 3: InactivityAlert の冪等性**
    - **Validates: Requirements 5.3**
    - `// Feature: mimamo, Property 3: 同一の8時間監視ウィンドウ内でInactivityAlertが2件以上生成されることはない`
    - `glados` で任意の活動イベント列に対して同一ウィンドウ内のアラート件数が常に1以下であることを検証する

- [x] 7. DisasterDetector（災害検知）サービスの実装
  - [x] 7.1 気象庁XMLポーリングCloud Functionを実装する
    - `functions/src/pollDisasterFeed.ts` を実装する（Cloud Scheduler: 5分ごと）
    - 気象庁防災情報XML（Atomフィード）をfetchし、新規防災電文を解析する
    - 対象イベント: 震度3以上の地震、津波警報、洪水警報、気象警報
    - 指数バックオフでリトライし、30分間接続失敗時はWatcherにサービス低下警告を保存する
    - _Requirements: 6.1, 6.2, 6.3, 6.6_

  - [x] 7.2 DisasterAlertの地域照合・生成ロジックを実装する
    - WatcheeのRegionと災害電文の対象地域コードを照合する
    - 重複チェック: `disasterEventsSent` コレクションで `eventId + watcheeId + pairId` の組み合わせを確認する
    - DisasterAlertを `alerts` コレクションに保存し、解除電文を受信したら `resolvedAt` を更新する
    - Region未設定（`no_region`）のWatcheeに対してはDisasterAlertを生成しない
    - _Requirements: 6.3, 6.4, 6.5, 6.7, 6.8_

  - [ ]* 7.3 DisasterAlert重複防止のプロパティテストを書く
    - **Property 4: DisasterAlert の重複送信防止**
    - **Validates: Requirements 6.5**
    - `// Feature: mimamo, Property 4: 同一eventId+pairIdの組み合わせでDisasterAlert通知が2件以上送信されることはない`
    - `glados` で任意のeventId・pairIdの組み合わせに対して通知が常に1件以下であることを検証する

  - [ ]* 7.4 DisasterDetectorのユニットテストを書く
    - 地域マッチングロジック、XML解析、重複eventIdフィルタリングのテストを書く
    - _Requirements: 6.3, 6.5, 6.8_

- [x] 8. NotificationServiceの実装
  - [x] 8.1 FCMトークン管理と `NotificationService` を実装する
    - `lib/services/notification_service.dart` に `registerToken`, `showLocalNotification`, `onNotificationTap` を実装する
    - FCMトークンをFirestoreの `users/{userId}.fcmTokens` 配列に保存する
    - `flutter_local_notifications` でフォアグラウンド時の通知を表示する
    - 通知タップ時のディープリンク処理（Watcher→該当Watchee詳細画面）を実装する
    - _Requirements: 1.3, 5.4, 6.4_

  - [x] 8.2 `sendNotification` Cloud Functionを実装する
    - `functions/src/sendNotification.ts` を実装する（Firestoreトリガー: alerts コレクション作成時）
    - ペアWatcherのfcmTokensを取得してFCMで通知送信する（2分以内の配信要件）
    - DisasterAlertの場合は災害種別・警戒レベル・地域名を通知ペイロードに含める
    - _Requirements: 5.4, 6.4_

  - [x] 8.3 `sendSilentPing` Cloud FunctionでiOS向けSilent Pushを実装する
    - `functions/src/sendSilentPing.ts` を実装する（Cloud Scheduler: 15分ごと）
    - iOSのWatcheeデバイスへFCM Silent Pushを送信し、バックグラウンドフェッチをトリガーする
    - _Requirements: 1.5_

  - [ ]* 8.4 NotificationServiceのユニットテストを書く
    - FCMトークン登録、ローカル通知表示、通知タップ処理のテストを書く
    - _Requirements: 1.3_

- [x] 9. チェックポイント — バックグラウンドサービスと通知のテストを全てパスさせる
  - 全テストがパスすることを確認し、疑問点があればユーザーに確認する。

- [x] 10. LocalCacheRepositoryとオフライン耐性の実装
  - [x] 10.1 `LocalCacheRepository` をHiveで実装する
    - `lib/repositories/local_cache_repository.dart` に `saveSafetyStatus`, `getSafetyStatus`, `saveAlertHistory`, `enqueueAlert`, `dequeueAlerts` を実装する
    - `CachedSafetyStatus.isExpired` で24時間経過チェックを行い、期限切れの場合は警告フラグを返す
    - ネットワーク復帰時に `dequeueAlerts` を呼び出してキューを自動送信する処理を実装する
    - _Requirements: 5.7, 10.1, 10.3, 10.4, 10.5_

  - [ ]* 10.2 SafetyStatusキャッシュ鮮度管理のプロパティテストを書く
    - **Property 7: SafetyStatus キャッシュの鮮度管理**
    - **Validates: Requirements 10.4**
    - `// Feature: mimamo, Property 7: キャッシュ生成から24時間経過している場合、UIは必ず警告を表示する`
    - `glados` で任意の `cachedAt` 時刻に対して `isExpired` が正しく返ることを検証する

  - [ ]* 10.3 オフラインキュー配信保証のプロパティテストを書く
    - **Property 6: オフラインキューの配信保証**
    - **Validates: Requirements 5.7**
    - `// Feature: mimamo, Property 6: ネットワーク復帰後2分以内にキューされたアラートが配信される`
    - `glados` で任意のキューエントリに対してネットワーク復帰後に必ず `dequeueAlerts` が呼ばれることを検証する

  - [ ]* 10.4 LocalCacheRepositoryのユニットテストを書く
    - キャッシュの保存・取得・期限判定、オフラインキューのenqueue/dequeue操作をテストする
    - _Requirements: 10.3, 10.4, 10.5_

  - [x] 10.5 `no_response` ステータス更新Cloud Functionを実装する
    - `functions/src/checkNoResponse.ts` をCloud Scheduler（15分ごと）またはheartbeatトリガーで実装する
    - Watcheeの `lastHeartbeatAt` が24時間を超えたら `safetyStatus` を `no_response` に更新し、全ペアWatcherに通知する
    - デバイス再接続後はSafetyStatusを現在の状態に更新し、全ペアWatcherに通知する
    - _Requirements: 10.1, 10.2_

- [x] 11. WatcherホームUI・Watchee詳細画面の実装
  - [x] 11.1 WatcherホームUI（Watcheeリスト画面）を実装する
    - `lib/features/watcher/` にWatcheeリスト画面を実装する（Riverpod Provider でFirestoreをリッスン）
    - 各Watcheeエントリに SafetyStatusラベル（normal / inactive_alert / disaster_alert / no_response / no_region / 未取得）, 最終活動時刻, アクティブアラートアイコン, ステータス別カラーを表示する
    - StefyStatusデータ受信後5秒以内にUIを更新する
    - Watcheeが0件の場合は空状態画面（PairingCode入力方法の案内）を表示する
    - _Requirements: 7.1, 7.2, 7.4, 7.5_

  - [x] 11.2 Watchee詳細画面を実装する
    - Watcheeの地域名、最終既知活動時刻、過去7日間のアラート履歴を表示する
    - オフライン時はキャッシュデータを表示し、"最終更新: XX分前" と警告を表示する
    - サービス低下警告（気象庁XML接続失敗30分超過）を永続的に表示する
    - _Requirements: 7.3, 6.6, 10.3, 10.4_

  - [ ]* 11.3 WatcherホームUIのウィジェットテストを書く
    - SafetyStatusラベル・アラートアイコン・カラーコードの表示、空状態画面のウィジェットテストを書く
    - _Requirements: 7.1, 7.4, 7.5_

- [x] 12. WatcheeホームUI・初期設定フローの実装
  - [x] 12.1 Watchee初期設定フロー（3画面以内）を実装する
    - ロール選択 → アカウント作成 → 地域設定（またはスキップ）の3画面フローを実装する（ペアリングコード取得は地域設定後に表示）
    - OS権限ダイアログ前に中学校卒業レベルの日本語で目的を説明する画面を挿入する
    - 権限拒否時は機能不可の説明と設定アプリを開くボタンを表示する
    - _Requirements: 8.1, 8.2, 8.3, 9.1, 9.2, 9.3_

  - [x] 12.2 Watcheeホーム画面（シングルスクリーン）を実装する
    - 監視中・一時停止中を色分けアイコンで表示する
    - 通知カウント・バッジ・アラート履歴はホーム画面に表示しない
    - 権限が取り消された際は監視一時停止の案内を表示する
    - _Requirements: 8.4, 8.5, 9.5_

  - [ ]* 12.3 Watchee初期設定フローのウィジェットテストを書く
    - 3画面以内での完結、権限説明文の表示、スキップ時のno_regionステータスを確認するウィジェットテストを書く
    - _Requirements: 8.2, 4.4_

- [x] 13. Pair解除後アクセス遮断の実装とテスト
  - [x] 13.1 `onPairDissolved` Cloud Functionを実装する
    - `functions/src/onPairDissolved.ts` を実装する（Firestoreトリガー: pairs/{pairId}のstatus=dissolved時）
    - WatcherのFirestoreアクセス権限を即時剥奪し、両者に解除通知を送信する（5秒以内）
    - _Requirements: 3.8_

  - [ ]* 13.2 Pair解除後アクセス遮断のプロパティテストを書く
    - **Property 5: Pair解除後のアクセス遮断**
    - **Validates: Requirements 3.8**
    - `// Feature: mimamo, Property 5: 解除済みpairでのSafetyStatusアクセスは常に拒否される`
    - `glados` で任意の解除済みPair IDに対してSafetyStatusアクセスが常に拒否されることを検証する

- [x] 14. 統合・結線・E2Eテストの実装
  - [x] 14.1 全コンポーネントをRiverpod Providerで結線する
    - `lib/core/providers.dart` に全サービス・リポジトリのProviderを定義し、アプリエントリポイント（`main.dart`）から正しく初期化されるようにする
    - `MaterialApp` のルーティングを設定し、ロール別ホーム画面への遷移を実装する
    - _Requirements: 1.1, 8.1_

  - [x] 14.2 Firebase Emulator Suite統合テストを実装する
    - `test/integration/` にFirebase Emulator（Auth / Firestore / Functions）を使ったE2Eフロー検証テストを実装する
    - ペアリングフロー全体（コード発行 → 入力 → Pair確立 → 通知受信）
    - InactivityAlertフロー（heartbeat停止 → Cloud Functionsトリガー → FCM通知）
    - DisasterAlertフロー（気象庁XMLモック → Cloud Functions → FCM通知）
    - Pair解除フロー（解除 → アクセス権限剥奪 → 両者への通知）
    - _Requirements: 3.2, 5.4, 6.4, 3.8_

  - [ ]* 14.3 Flutter統合テスト（E2E）を実装する
    - `integration_test/` にAndroid/iOSシミュレーターでのバックグラウンドサービス継続動作確認テストを実装する
    - プッシュ通知の受信から画面遷移までのフローを確認する
    - _Requirements: 1.2, 1.4, 1.5_

- [x] 15. 最終チェックポイント — 全テストをパスさせる
  - 全ユニットテスト・プロパティテスト・統合テストがパスすることを確認し、疑問点があればユーザーに確認する。

---

## Notes

- `*` が付いたサブタスクはオプションであり、MVP実装では省略可能
- 各タスクは設計書・要件書の対応箇所を参照しているため、実装時はそれらを確認すること
- Cloud FunctionsはNode.js（TypeScript）で実装し、`functions/src/` に配置する
- プロパティテストには `glados` パッケージを使用し、各テストに `// Feature: mimamo, Property N: ...` のタグを付与する
- Firebase Emulator Suiteのセットアップは統合テスト実行前に完了させること
- Firestore Security Rulesのテストは `@firebase/rules-unit-testing` を使用する

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1"] },
    { "id": 1, "tasks": ["1.2", "1.3"] },
    { "id": 2, "tasks": ["1.4", "2.1", "4.1"] },
    { "id": 3, "tasks": ["2.2", "2.3", "4.2", "6.1"] },
    { "id": 4, "tasks": ["2.4", "2.5", "4.3", "6.2", "6.3", "8.1"] },
    { "id": 5, "tasks": ["3.1", "6.4", "8.2", "8.3", "10.1"] },
    { "id": 6, "tasks": ["3.2", "3.3", "3.4", "6.5", "6.6", "8.4", "10.2", "10.3", "10.4", "10.5"] },
    { "id": 7, "tasks": ["3.5", "7.1", "7.2", "13.1"] },
    { "id": 8, "tasks": ["7.3", "7.4", "11.1", "12.1", "13.2"] },
    { "id": 9, "tasks": ["11.2", "11.3", "12.2"] },
    { "id": 10, "tasks": ["12.3", "14.1"] },
    { "id": 11, "tasks": ["14.2"] },
    { "id": 12, "tasks": ["14.3"] }
  ]
}
```
