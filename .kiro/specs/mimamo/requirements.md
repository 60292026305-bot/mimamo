# Requirements Document

## Introduction

mimamo（見守りアプリ）は、遠方に住む高齢の親や家族の安否を、スマートフォンのセンサーと災害情報を活用してリアルタイムに把握するアプリケーションである。  
ユーザーは「見守る側（Watcher）」と「見守られる側（Watchee）」の2種類に分かれる。Watcheeは難しい操作を一切行わず、アプリをインストールして初期設定を済ませるだけで、安否情報が自動的にWatcherへ送信される。WatcherはWatcheeの状態変化や災害発生時に通知を受け取り、状況を確認できる。

プラットフォームはAndroid・iOSに対応するため、**Flutter**を採用する。PWAはiOSにおけるバックグラウンド実行制限・センサーアクセス制限が大きく、行動検知の継続動作が保証できないため選択しない。

---

## Glossary

- **Watcher**: 見守る側のユーザー（例：家族・子供）。相手の安否を確認する立場。
- **Watchee**: 見守られる側のユーザー（例：遠方の親・高齢者）。安否情報を自動送信する立場。
- **Pair**: WatcherとWatcheeが家族として紐付けられた関係。
- **PairingCode**: PairをペアリングするためにWatcheeが発行する一時的なコード。
- **App**: mimamoアプリケーション全体。
- **ActivityMonitor**: Watcheeのスマートフォンのセンサー（加速度センサー・画面操作など）を監視するバックグラウンドサービス。
- **DisasterDetector**: 気象庁防災情報XMLや外部API（気象警報・地震情報など）を取得し、Watcheeの位置情報と照合するサービス。
- **NotificationService**: Watcher端末にプッシュ通知を送信するサービス。
- **InactivityAlert**: WatcheeのActivityMonitorが一定時間無活動を検知した際に生成されるアラート。
- **DisasterAlert**: DisasterDetectorがWatcheeの居住地域で災害を検知した際に生成されるアラート。
- **SafetyStatus**: Watcheeの最新の安否状態（normal / inactive_alert / disaster_alert / no_response）。
- **Region**: Watcheeが設定した居住地域（都道府県・市区町村レベル）。

---

## Requirements

### Requirement 1: プラットフォームとアーキテクチャ

**User Story:** As a developer, I want the App to run on both Android and iOS, so that all family members can use the same application regardless of device.

#### Acceptance Criteria

1. THE App SHALL be built using Flutter, shall install and launch without error, and shall execute all features on Android 8.0 (API level 26) or later and iOS 14.0 or later.
2. WHILE the App is in the background or terminated state, THE App SHALL keep the ActivityMonitor and DisasterDetector services running such that each service completes its monitoring cycle at least once every 60 seconds on both Android and iOS.
3. THE App SHALL use Firebase Cloud Messaging (FCM) as the NotificationService to deliver push notifications to Watcher devices, where a notification is considered delivered when it appears on the target device within 30 seconds of the FCM send request under normal network conditions.
4. IF a background service is terminated by the OS on Android, THEN THE App SHALL restart the service automatically within 60 seconds.
5. IF a background service is terminated by the OS on iOS, THEN THE App SHALL use a silent push notification to trigger a background fetch, and the background fetch SHALL begin execution within 30 seconds of the silent push being received by the device.

---

### Requirement 2: ユーザー登録・認証

**User Story:** As a new user, I want to create an account, so that I can use the app securely.

#### Acceptance Criteria

1. WHEN a user opens the App for the first time, THE App SHALL present a role selection screen where the user chooses either Watcher or Watchee.
2. WHEN a user submits a phone number in E.164 format or an email address conforming to RFC 5322, and a password between 8 and 128 characters containing at least one uppercase letter, one lowercase letter, and one digit, THE App SHALL create a new account and send a 6-digit numeric verification code to the provided contact within 30 seconds.
3. WHEN a user enters the correct 6-digit verification code within 10 minutes of its issuance, THE App SHALL authenticate the user and transition to the home screen.
4. IF a user enters an incorrect verification code 5 or more consecutive times, THEN THE App SHALL lock the verification attempt for 10 minutes, display an error message indicating the lockout duration, and reject all further verification attempts during that period.
5. IF a verification code is not entered within 10 minutes of its issuance, THEN THE App SHALL invalidate the code and display an error message indicating that the code has expired.
6. IF a user submits a phone number or email address that does not conform to the required format, THEN THE App SHALL display an error message indicating the invalid field and SHALL NOT proceed with account creation.
7. THE App SHALL store user credentials using the platform keychain on iOS and EncryptedSharedPreferences on Android.
8. THE App SHALL NOT store plaintext passwords at any point during or after account creation.

---

### Requirement 3: 家族ペアリング（Pair登録）

**User Story:** As a Watcher, I want to pair with a Watchee, so that I can monitor their safety.

#### Acceptance Criteria

1. WHEN a Watchee requests a PairingCode, THE App SHALL generate a unique 6-character alphanumeric PairingCode (uppercase letters A–Z and digits 0–9) that expires exactly 15 minutes after generation, and display it to the Watchee.
2. WHEN a Watcher enters a valid PairingCode, THE App SHALL establish a Pair relationship between the Watcher and Watchee and notify both parties within 5 seconds.
3. IF a Watcher enters an expired or invalid PairingCode, THEN THE App SHALL display an error message indicating the code is expired or invalid, prompt the user to request a new PairingCode, and leave no partial Pair relationship in place.
4. IF a Watchee already has 5 active Watchers and a Watcher submits a valid PairingCode for that Watchee, THEN THE App SHALL reject the pairing request and display an error message indicating the Watchee's Watcher limit of 5 has been reached.
5. IF a Watcher already monitors 10 active Watchees and submits a valid PairingCode, THEN THE App SHALL reject the pairing request and display an error message indicating the Watcher's Watchee limit of 10 has been reached.
6. THE App SHALL allow a single Watchee to be paired with up to 5 Watchers simultaneously.
7. THE App SHALL allow a single Watcher to monitor up to 10 Watchees simultaneously.
8. WHEN either party dissolves a Pair, THE App SHALL immediately revoke the Watcher's access to that Watchee's SafetyStatus and notify both parties within 5 seconds.
9. IF a PairingCode has already been used to establish a Pair, THEN THE App SHALL treat that code as invalid for any subsequent pairing attempt.

---

### Requirement 4: Watcheeの居住地域設定

**User Story:** As a Watchee, I want to set my residential region, so that relevant disaster alerts can be sent to my Watchers.

#### Acceptance Criteria

1. WHEN a Watchee completes account creation, THE App SHALL prompt the Watchee to select a Region by choosing a prefecture and then a municipality from a hierarchical picker requiring no free-text input.
2. WHEN a Watchee saves a Region, THE App SHALL store the Region and use it for all subsequent DisasterDetector queries within 10 seconds of confirmation.
3. IF a Watchee attempts to save without selecting both a prefecture and a municipality, THEN THE App SHALL display an error message and prevent progression until both values are selected.
4. IF a Watchee chooses to skip Region selection during initial setup, THEN THE App SHALL set the SafetyStatus to "no_region" and disable DisasterAlert generation until a Region is saved.
5. WHEN a Watchee updates the Region, THE App SHALL apply the new Region to DisasterDetector queries within 60 seconds of confirmation.
6. WHEN a Watchee's Region is updated, THE App SHALL notify all paired Watchers of the new Region name within 60 seconds.

---

### Requirement 5: 行動検知（InactivityAlert）

**User Story:** As a Watcher, I want to receive an alert when my Watchee has been inactive for an unusual length of time, so that I can check on them.

#### Acceptance Criteria

1. WHILE the App is installed on a Watchee device, THE ActivityMonitor SHALL continuously monitor device usage signals; a qualifying activity event is defined as any single accelerometer movement above the device's ambient threshold, a screen on or off event, or any app interaction event.
2. WHEN the ActivityMonitor detects no qualifying activity event for a continuous period of 8 hours, and that period falls entirely or partially within the window of 07:00 to 23:00 in the Watchee's local timezone, THE App SHALL generate an InactivityAlert.
3. THE App SHALL generate at most one InactivityAlert per Watchee per 8-hour monitoring window; the 8-hour window resets at 07:00 in the Watchee's local timezone each day.
4. WHEN an InactivityAlert is generated, THE NotificationService SHALL deliver a push notification to all paired Watchers within 2 minutes.
5. WHERE the Watchee has configured a custom inactivity threshold between 4 hours and 24 hours inclusive, THE ActivityMonitor SHALL use the configured threshold instead of the default 8-hour threshold.
6. WHEN the ActivityMonitor detects a qualifying activity event after an InactivityAlert has been sent, THE App SHALL update the Watchee's SafetyStatus to "normal" and send a resolution notification to all paired Watchers within 2 minutes.
7. IF the Watchee device has no network connection when an InactivityAlert is generated, THEN THE App SHALL queue the alert and deliver it within 2 minutes of network connectivity being restored.

---

### Requirement 6: 災害通知（DisasterAlert）

**User Story:** As a Watcher, I want to receive a notification when a disaster occurs in my Watchee's region, so that I can check on their safety immediately.

#### Acceptance Criteria

1. WHILE the App is in the foreground or background, THE DisasterDetector SHALL poll disaster information sources (気象庁防災情報XML等) at intervals not exceeding 5 minutes.
2. IF the App is in the terminated state, THE DisasterDetector SHALL rely on OS-delivered silent push notifications from the backend to trigger a background fetch for disaster data retrieval.
3. WHEN a disaster event (earthquake of seismic intensity 3 or higher, tsunami warning, flood warning, or severe weather warning) is issued for the Watchee's Region, THE App SHALL generate a DisasterAlert within 5 minutes of the official announcement timestamp in the disaster data source.
4. WHEN a DisasterAlert is generated, THE NotificationService SHALL deliver a push notification to all paired Watchers within 2 minutes, including the disaster type, severity level, and the Watchee's Region name.
5. THE App SHALL identify duplicate disaster events by the event identifier provided by the disaster data source; IF a DisasterAlert for a given event identifier and Watchee-Watcher Pair has already been sent, THEN THE App SHALL NOT send another DisasterAlert for that same event identifier and Pair.
6. IF the DisasterDetector cannot reach disaster information sources for more than 30 minutes, THEN THE App SHALL display a persistent in-app service degradation warning to all paired Watchers until connectivity is restored.
7. WHEN a disaster warning is lifted for the Watchee's Region, THE App SHALL send a resolution notification to all paired Watchers within 10 minutes of the lift being recorded in the disaster data source.
8. IF the Watchee has not set a Region (SafetyStatus is "no_region"), THEN THE DisasterDetector SHALL NOT generate a DisasterAlert and SHALL NOT send a notification to paired Watchers.

---

### Requirement 7: 安否ステータスの確認（Watcher向けホーム画面）

**User Story:** As a Watcher, I want to see the current safety status of all my Watchees at a glance, so that I can quickly identify who needs attention.

#### Acceptance Criteria

1. WHEN a Watcher opens the App, THE App SHALL display a list of all paired Watchees, each showing the Watchee's SafetyStatus label (normal, inactive_alert, disaster_alert, no_response, or no_region), last activity timestamp, and any active alert type; WHEN no SafetyStatus has been recorded for a Watchee, THE App SHALL display "未取得" as the status label.
2. WHEN new SafetyStatus data is received from the server, THE App SHALL update the displayed status for the affected Watchee within 5 seconds of receipt.
3. WHEN a Watcher taps a Watchee entry, THE App SHALL show a detail screen with the Watchee's Region, last known activity time, and a history of alerts for the past 7 days.
4. WHEN an active InactivityAlert or DisasterAlert exists for a Watchee, THE App SHALL display that Watchee's entry with a status-specific color and an alert icon that is visually distinct from entries with no active alert.
5. WHEN a Watcher has no paired Watchees, THE App SHALL display an empty-state screen with instructions on how to add a Watchee by entering a PairingCode.

---

### Requirement 8: WatcheeのシンプルなUX

**User Story:** As a Watchee, I want the app to work automatically without requiring me to interact with it, so that I am not burdened with complex operations.

#### Acceptance Criteria

1. WHEN a Watchee completes initial setup (role selection, account creation, region setting, pairing), THE App SHALL begin transmitting activity data and receiving alerts without requiring any manual action from the Watchee.
2. THE App SHALL require no more than 3 screens of interaction for Watchee initial setup, not counting OS permission dialogs.
3. THE App SHALL present all Watchee-facing text in plain Japanese at a reading level consistent with middle-school graduation (中学校卒業程度) with no technical jargon.
4. THE App SHALL NOT display push notification counts, badge numbers, or alert histories on the Watchee's home screen unless the Watchee explicitly navigates to a settings menu.
5. WHEN a Watchee opens the App after initial setup, THE App SHALL display only a single-screen status view; WHEN monitoring is active, THE App SHALL display a status-specific color-coded icon that is visually distinct from the icon displayed when monitoring is suspended.

---

### Requirement 9: プライバシーと権限管理

**User Story:** As a Watchee, I want to control what data is shared and with whom, so that my privacy is protected.

#### Acceptance Criteria

1. WHEN the App first requires access to device sensors or location services, THE App SHALL display a plain-language explanation of why the permission is needed, written at a reading level consistent with middle-school graduation (中学校卒業程度), before requesting the OS permission dialog.
2. THE App SHALL request only the minimum permissions required: motion/activity recognition and notification permissions for Watchee; notification permission only for Watcher.
3. IF a Watchee denies a required OS permission during initial setup, THEN THE App SHALL display an explanation of which feature will be unavailable and provide a button to open the device Settings app directly.
4. THE App SHALL NOT collect or transmit GPS location coordinates; Region SHALL be used exclusively as a self-reported municipality-level setting.
5. WHEN a Watchee revokes a granted permission after initial setup, THE App SHALL notify the paired Watchers that monitoring is temporarily suspended within 5 minutes of the revocation, and display an in-app prompt to the Watchee explaining which permission is missing.
6. THE App SHALL store all personal data in compliance with the Act on the Protection of Personal Information (個人情報保護法) and SHALL delete all Watchee data within 30 days of account deletion.

---

### Requirement 10: オフライン耐性と接続エラー処理

**User Story:** As a Watcher, I want to be informed if the app cannot reach a Watchee's device, so that I know when data may be stale.

#### Acceptance Criteria

1. WHEN the Watchee device has been unreachable (no heartbeat received) for more than 24 hours, THE App SHALL update the Watchee's SafetyStatus to "no_response" and notify all paired Watchers within 5 minutes of the 24-hour threshold being reached.
2. WHEN the Watchee device reconnects after a "no_response" period, THE App SHALL update the SafetyStatus to the current state and notify all paired Watchers within 5 minutes.
3. IF the App cannot connect to the backend server on startup, THEN THE App SHALL display the last cached SafetyStatus with a visible "last updated" timestamp and a connectivity warning.
4. THE App SHALL cache the most recent SafetyStatus and alert history locally so that Watchers can view data when offline, with a maximum cache age of 24 hours; WHEN the cached data is older than 24 hours, THE App SHALL display a visible warning indicating that the data may be outdated.
5. IF the App starts for the first time with no network connection and no cached data, THEN THE App SHALL display a message indicating that connectivity is required to load Watchee status, and SHALL NOT display placeholder or fabricated status data.
