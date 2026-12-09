# Design Document: mimamo（見守りアプリ）

## Overview

mimamoは、高齢者（Watchee）の安否を遠方の家族（Watcher）がリアルタイムに把握するFlutterアプリケーションである。Watcheeのスマートフォンのセンサーデータと気象庁の防災情報を活用し、異常を検知した際にはプッシュ通知でWatcherに知らせる。

**設計の核心原則**

- **Watchee負担ゼロ**: 初期設定後はWatcheeが一切操作しなくても安否情報が自動送信される
- **バックグラウンド継続性**: アプリがフォアグラウンドにない状態でも ActivityMonitor と DisasterDetector が継続動作する
- **信頼性優先**: アラートの遅延・消失は許容しない。ネットワーク切断時はキューイングにより確実に配信する
- **プライバシー保護**: GPS位置情報は取得せず、市区町村レベルの自己申告地域のみを使用する

**技術スタック**

| レイヤー | 採用技術 |
|---|---|
| クライアント | Flutter 3.x（Dart） |
| 認証 | Firebase Authentication（電話番号 / メール+パスワード） |
| データベース | Cloud Firestore |
| サーバーサイドロジック | Cloud Functions for Firebase（Node.js） |
| プッシュ通知 | Firebase Cloud Messaging（FCM） |
| バックグラウンド実行（Android） | `flutter_background_service`（Foreground Service） |
| バックグラウンド実行（iOS） | `workmanager`（BGAppRefreshTask） + FCM Silent Push |
| センサー | `sensors_plus`（加速度センサー） |
| ローカルDB | `hive` または `sqflite`（オフラインキャッシュ） |
| 状態管理 | Riverpod |
| 災害情報ソース | 気象庁防災情報XML（PULL型 Atomフィード） |

---

## Architecture

システム全体を **クライアント（Flutter）**・**Firebase バックエンド**・**外部サービス（気象庁XML / FCM）** の3層で構成する。

```mermaid
graph TB
    subgraph Client["クライアント（Flutter App）"]
        direction TB
        UI["UI Layer\n(Watcher画面 / Watchee画面)"]
        BL["Business Logic\n(Riverpod Providers)"]
        BGS["Background Services\n(ActivityMonitor / DisasterDetector)"]
        LC["Local Cache\n(Hive)"]

        UI --> BL
        BL --> BGS
        BL --> LC
        BGS --> LC
    end

    subgraph Firebase["Firebase Backend"]
        direction TB
        FA["Firebase Auth"]
        FS["Cloud Firestore"]
        CF["Cloud Functions"]
        FCM["Firebase Cloud Messaging"]

        CF --> FS
        CF --> FCM
    end

    subgraph External["外部サービス"]
        JMA["気象庁防災情報XML\n(xml.kishou.go.jp)"]
        APNs["Apple APNs"]
        GCM["Google FCM Gateway"]
    end

    BL <--> FA
    BL <--> FS
    BGS --> FS
    CF --> JMA
    FCM --> APNs
    FCM --> GCM
    APNs --> Client
    GCM --> Client
```

### データフロー

**InactivityAlert フロー**

```mermaid
sequenceDiagram
    participant AM as ActivityMonitor<br/>(Watchee端末)
    participant FS as Cloud Firestore
    participant CF as Cloud Functions
    participant FCM as FCM
    participant W as Watcher端末

    loop 60秒ごと（Androidフォアグラウンドサービス）
        AM->>AM: センサーイベント確認
    end
    AM->>FS: 最終活動時刻を更新（heartbeat）
    CF-->>FS: Firestoreトリガー監視
    Note over CF: 8時間以上 heartbeat なし かつ 07:00-23:00
    CF->>FS: InactivityAlert を生成・保存
    CF->>FCM: Watcher へ通知送信リクエスト
    FCM->>W: プッシュ通知を配信（2分以内）
```

**DisasterAlert フロー**

```mermaid
sequenceDiagram
    participant CF as Cloud Functions<br/>（定期実行 5分ごと）
    participant JMA as 気象庁XML
    participant FS as Cloud Firestore
    participant FCM as FCM
    participant W as Watcher端末

    CF->>JMA: Atomフィードをポーリング
    JMA-->>CF: 新規防災電文 XML
    CF->>CF: Watcheeのリージョンと照合
    alt 該当地域に災害あり
        CF->>FS: DisasterAlert を保存（重複チェック済み）
        CF->>FCM: 全ペアWatcherへ通知
        FCM->>W: 災害種別・警戒レベル・地域名を含む通知
    end
```

### バックグラウンド実行戦略

**Android**
- `flutter_background_service` を使いForeground Serviceとして常駐。60秒ごとのループでセンサー読み取りとheartbeatをFirestoreに書き込む。
- OS終了時は `START_STICKY` フラグにより60秒以内に自動再起動する。

**iOS**
- `workmanager` の `BGAppRefreshTask` でバックグラウンドフェッチを登録（iOSが実行を許可するたびに最低限のheartbeatを送信）。
- CleanサイクルのギャップはサーバーサイドのCloud FunctionsがFCM Silent Pushを定期送信することで補完し、iOSのバックグラウンドフェッチをトリガーする。

---

## Components and Interfaces

### Flutter クライアントコンポーネント

#### ActivityMonitorService

Watchee端末で動作するバックグラウンドサービス。

```dart
abstract class ActivityMonitorService {
  /// サービスを開始する（Foreground Service / BGAppRefreshTask として登録）
  Future<void> start();

  /// サービスを停止する
  Future<void> stop();

  /// 現在のサービス稼働状態を返す
  Stream<ServiceStatus> get status;
}

enum ServiceStatus { running, suspended, stopped }
```

**責務**
- `sensors_plus` の加速度センサーイベントを購読し、`ambientThreshold` を超えた揺れを活動として記録する
- 画面オン/オフイベント（`screen_state` パッケージ）を活動として記録する
- 最終活動時刻とheartbeat時刻をLocalCacheとFirestoreに書き込む
- ネットワーク未接続時はLocalCacheにキューイングし、復帰時に一括送信する

#### DisasterDetectorService

バックグラウンドで気象庁XMLを定期取得するサービス。クライアント側とCloud Functions側の両方に実装が存在する。

クライアント側は主にフォアグラウンド状態でのリアルタイム更新を担当し、バックグラウンド時はCloud FunctionsのCron（5分ごと）が主体となる。

#### NotificationService

```dart
abstract class NotificationService {
  /// FCMトークンを取得・更新してFirestoreに保存する
  Future<void> registerToken();

  /// フォアグラウンド時の通知を表示する（flutter_local_notifications）
  Future<void> showLocalNotification(AlertPayload payload);

  /// 通知タップ時のディープリンク処理
  Stream<AlertPayload> get onNotificationTap;
}
```

#### PairingService

```dart
abstract class PairingService {
  /// Watcheeがペアリングコードを発行する
  Future<PairingCode> generateCode();

  /// WatcherがコードでPairを確立する
  Future<void> redeemCode(String code);

  /// Pairを解除する
  Future<void> dissolve(String pairId);
}
```

#### LocalCacheRepository

```dart
abstract class LocalCacheRepository {
  /// SafetyStatusをローカルに保存する
  Future<void> saveSafetyStatus(String watcheeId, SafetyStatus status);

  /// キャッシュ済みSafetyStatusを取得する（最大24時間）
  Future<CachedSafetyStatus?> getSafetyStatus(String watcheeId);

  /// アラート履歴を保存する（過去7日分）
  Future<void> saveAlertHistory(List<AlertRecord> records);

  /// オフライン用アラートキューを追加する
  Future<void> enqueueAlert(AlertRecord record);

  /// 未送信キューを取得して削除する
  Future<List<AlertRecord>> dequeueAlerts();
}
```

### Cloud Functions コンポーネント

| 関数名 | トリガー | 責務 |
|---|---|---|
| `checkInactivity` | Cloud Scheduler（15分ごと） | Firestoreの全Watcheeのheartbeatを走査し、8時間無活動を検知してInactivityAlertを生成 |
| `pollDisasterFeed` | Cloud Scheduler（5分ごと） | 気象庁XMLをポーリング、Watcheeの地域と照合してDisasterAlertを生成 |
| `sendNotification` | Firestore Trigger（alert作成時） | FCMでペアWatcherへ通知送信 |
| `sendSilentPing` | Cloud Scheduler（15分ごと） | iOSのWatcheeへFCM Silent Pushを送信しバックグラウンドフェッチを促す |
| `onPairDissolved` | Firestore Trigger（pair削除時） | WatcherのFirestoreアクセス権限を即時剥奪 |
| `cleanupExpiredCodes` | Cloud Scheduler（5分ごと） | 期限切れPairingCodeを削除 |

---

## Data Models

### Firestore コレクション設計

```
users/{userId}
  - uid: string
  - role: "watcher" | "watchee"
  - displayName: string
  - createdAt: timestamp
  - fcmTokens: string[]          // 複数デバイス対応

watchees/{watcheeId}
  - userId: string               // users/{userId} への参照
  - region: Region | null
  - safetyStatus: SafetyStatusValue
  - lastActivityAt: timestamp
  - lastHeartbeatAt: timestamp
  - inactivityThresholdHours: number  // デフォルト 8、範囲 4-24
  - monitoringActive: boolean

pairs/{pairId}
  - watcherId: string
  - watcheeId: string
  - createdAt: timestamp
  - status: "active" | "dissolved"

pairingCodes/{code}
  - watcheeId: string
  - expiresAt: timestamp
  - used: boolean
  - createdAt: timestamp

alerts/{alertId}
  - watcheeId: string
  - type: "inactivity" | "disaster"
  - severity: string
  - regionName: string | null     // DisasterAlertのみ
  - disasterEventId: string | null // DisasterAlert重複防止用
  - generatedAt: timestamp
  - resolvedAt: timestamp | null
  - notifiedWatcherIds: string[]

disasterEventsSent/{docId}
  - eventId: string              // 気象庁XMLのeventId
  - watcheeId: string
  - pairId: string
  - sentAt: timestamp
```

### Dart データクラス

```dart
// 安否状態の列挙
enum SafetyStatusValue {
  normal,
  inactiveAlert,
  disasterAlert,
  noResponse,
  noRegion,
}

// Watcheeの居住地域
class Region {
  final String prefectureCode;  // JIS X 0401 都道府県コード
  final String prefectureName;
  final String municipalityCode; // JIS X 0402 市区町村コード
  final String municipalityName;

  const Region({
    required this.prefectureCode,
    required this.prefectureName,
    required this.municipalityCode,
    required this.municipalityName,
  });
}

// キャッシュ済みSafetyStatus（有効期限付き）
class CachedSafetyStatus {
  final SafetyStatusValue value;
  final DateTime lastActivityAt;
  final DateTime cachedAt;
  final bool isStale; // cachedAt から24時間経過したらtrue

  bool get isExpired =>
      DateTime.now().difference(cachedAt).inHours >= 24;
}

// アラートレコード（ローカルキャッシュ用）
class AlertRecord {
  final String alertId;
  final AlertType type;
  final DateTime generatedAt;
  final DateTime? resolvedAt;
  final String? regionName;
  final String? severity;
}

enum AlertType { inactivity, disaster }

// ペアリングコード
class PairingCode {
  final String code;         // 6文字英数字（A-Z, 0-9）
  final DateTime expiresAt;  // 生成から15分後
}

// 通知ペイロード
class AlertPayload {
  final String alertId;
  final AlertType type;
  final String watcheeName;
  final String? regionName;
  final String? severity;
  final DateTime timestamp;
}
```

---

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Property 1: PairingCode は一意で有効期限内にのみ使用可能

*For any* PairingCode、そのコードが使用済み（`used: true`）または期限切れ（`expiresAt < now`）の場合、Pair確立リクエストは必ず拒否され、Pairレコードが生成されることはない。

**Validates: Requirements 3.2, 3.3, 3.9**

### Property 2: Pair数制限の保持

*For any* ペアリング操作において、Watcheeのアクティブなペア数が5を超えること、またはWatcherのアクティブなペア数が10を超えることはない。

**Validates: Requirements 3.4, 3.5, 3.6, 3.7**

### Property 3: InactivityAlert の冪等性

*For any* Watcheeについて、同一の8時間監視ウィンドウ内においてInactivityAlertが2件以上生成されることはない。

**Validates: Requirements 5.3**

### Property 4: DisasterAlert の重複送信防止

*For any* 気象庁XMLのeventIdとWatchee-WatcherペアのPairIdの組み合わせについて、DisasterAlert通知が2件以上送信されることはない。

**Validates: Requirements 6.5**

### Property 5: Pair解除後のアクセス遮断

*For any* 解除済みPair（`status: "dissolved"`）について、元WatcherはそのWatcheeのSafetyStatus・アラート履歴・位置情報に一切アクセスできない。

**Validates: Requirements 3.8**

### Property 6: オフラインキューの配信保証

*For any* ネットワーク未接続時に生成されたInactivityAlert について、ネットワーク復帰後2分以内に対応するプッシュ通知が配信される。

**Validates: Requirements 5.7**

### Property 7: SafetyStatus キャッシュの鮮度管理

*For any* ローカルキャッシュされたSafetyStatusについて、キャッシュ生成から24時間が経過している場合、UIは必ず「データが古い可能性がある」という警告を表示する。

**Validates: Requirements 10.4**

### Property 8: 認証コードのロックアウト

*For any* ユーザーが5回連続で誤った認証コードを入力した場合、その後10分間はすべての認証試行が拒否される。

**Validates: Requirements 2.4**

---

## Error Handling

### ネットワークエラー

| シナリオ | 対応方針 |
|---|---|
| Watchee端末のネットワーク切断 | heartbeat/アラートをLocalCacheにキューイング。復帰後に自動再送 |
| Watcher端末のネットワーク切断 | 最後にキャッシュされたSafetyStatusを表示し、"最終更新: XX分前" と警告を表示 |
| Cloud Functionsから気象庁XMLへの接続失敗 | 指数バックオフでリトライ（最大30分間）。30分超過時は全ペアWatcherにアプリ内サービス低下警告を表示 |
| バックエンドサーバーへの接続失敗（起動時） | キャッシュデータを表示。初回起動でキャッシュなしの場合は「接続が必要」メッセージを表示 |

### バックグラウンドサービスエラー

| シナリオ | 対応方針 |
|---|---|
| AndroidでOSがForeground Serviceを終了 | `START_STICKY` により60秒以内に自動再起動 |
| iOSでBGAppRefreshTaskが未実行 | Cloud FunctionsのSilent Pushが最長15分以内にトリガー |
| センサーへのアクセス権限拒否 | Watcheeにどの機能が利用不可になるかを説明し、設定アプリを開くボタンを表示 |
| heartbeatが24時間届かない | Cloud FunctionsがSafetyStatusを `no_response` に更新し、全ペアWatcherへ通知 |

### 認証エラー

| シナリオ | 対応方針 |
|---|---|
| 認証コード5回連続ミス | 10分間ロックアウト、残り時間をカウントダウン表示 |
| 認証コード有効期限切れ（10分） | コード無効化、再送信を促すメッセージ表示 |
| 無効な電話番号/メール形式 | フィールドの入力直下にインラインエラーを表示 |

### ペアリングエラー

| シナリオ | 対応方針 |
|---|---|
| 無効/期限切れコード入力 | "コードが無効または期限切れです。Watcheeに新しいコードを発行してもらってください" を表示 |
| Watchee側のPair上限（5人） | "この方はすでに5名のWatcherと連携しています" を表示 |
| Watcher側のPair上限（10人） | "監視できるWatcheeの上限（10名）に達しています" を表示 |

### 入力バリデーション

- メールアドレス: RFC 5322 準拠チェック（フロントエンド + Cloud Functionsでの二重検証）
- パスワード: 8〜128文字、大文字・小文字・数字を各1文字以上含むことをクライアントサイドでリアルタイム検証
- PairingCode: A-Z および 0-9 の6文字であることを入力時に検証（それ以外の文字は入力不可）
- Region: 都道府県・市区町村の両方が選択されていることを保存ボタン押下時に検証

---

## Testing Strategy

### テスト全体方針

**デュアルテストアプローチ**:
- **ユニットテスト**: 具体的な入力例・エッジケース・エラー条件を検証
- **プロパティベーステスト（PBT）**: 全入力に対して成立すべき普遍的な性質を検証

両者は補完的であり、ユニットテストは具体的なバグを捉え、プロパティテストは汎用的な正しさを保証する。

### PBTライブラリ

Dart の **`proptest`** または **`fast_check`** に相当する Dart パッケージである **[`glados`](https://pub.dev/packages/glados)** を採用する。各プロパティテストは最低100回以上のイテレーションで実行する。

### プロパティテスト（Correctness Properties の実装）

各テストは設計書のプロパティを参照するコメントタグを付与する。  
タグ形式: `// Feature: mimamo, Property N: <property_text>`

| プロパティ | テスト内容 | テストタイプ |
|---|---|---|
| P1: PairingCode有効性 | 使用済みまたは期限切れコードでは常にPair確立が失敗する | Property |
| P2: Pair数制限 | どんなペアリング操作でも上限（Watchee5/Watcher10）を超えない | Property |
| P3: InactivityAlert冪等性 | 同一ウィンドウ内でアラートが重複生成されない | Property |
| P4: DisasterAlert重複防止 | 同一eventId+pairIdの組み合わせで通知が2件以上送信されない | Property |
| P5: Pair解除後アクセス遮断 | 解除済みpairでのSafetyStatusアクセスは常に拒否される | Property |
| P6: オフラインキュー配信 | キューされたアラートは復帰後に必ず配信される | Property |
| P7: キャッシュ鮮度管理 | 24時間超過のキャッシュには必ず警告フラグが立つ | Property |
| P8: 認証コードロックアウト | 5回連続失敗後は10分間すべての試行が拒否される | Property |

### ユニットテスト

**対象コンポーネント**

- `PairingService`: コード生成（文字種・長さ・有効期限）、コード検証、Pair解除
- `ActivityMonitorService`: 活動検知ロジック、閾値判定（デフォルト8時間・カスタム4〜24時間）、07:00〜23:00ウィンドウ判定
- `DisasterDetector`: 地域マッチングロジック、XML解析、重複eventIdフィルタリング
- `LocalCacheRepository`: キャッシュの保存・取得・期限判定、オフラインキュー操作
- `Region` バリデーション: 都道府県・市区町村コードの組み合わせ検証
- 認証バリデーション: メール形式、パスワード強度、電話番号E.164形式

### 統合テスト

- Firebase Emulator Suite（Auth / Firestore / Functions）を使用したE2Eフロー検証
- ペアリングフロー全体（コード発行 → 入力 → Pair確立 → 通知受信）
- InactivityAlertフロー（heartbeat停止 → Cloud Functionsトリガー → FCM通知）
- DisasterAlertフロー（気象庁XMLモック → Cloud Functions → FCM通知）
- Pair解除フロー（解除 → アクセス権限剥奪 → 両者への通知）

### ウィジェットテスト（Flutter）

- Watcherホーム画面: SafetyStatusラベル・アラートアイコン・カラーコードの表示
- Watchee初期設定フロー: 3画面以内での完結、OS権限ダイアログ前の説明文
- 地域ピッカー: 都道府県選択後に市区町村リストが更新されること
- オフライン表示: キャッシュデータと「最終更新」タイムスタンプの表示

### E2Eテスト（Flutter Integration Test）

- Android実機/シミュレーターでのバックグラウンドサービス継続動作確認
- iOSシミュレーターでのFCM Silent Pushによるバックグラウンドフェッチ動作確認
- プッシュ通知の受信から画面遷移まで

### 非機能テスト

- **パフォーマンス**: Watcherホーム画面の表示まで3秒以内（初回ロード）
- **バッテリー消費**: AndroidでのForeground Serviceによるバッテリー消費を定量測定
- **セキュリティ**: Firestore Security Rulesのユニットテスト（`@firebase/rules-unit-testing`）
