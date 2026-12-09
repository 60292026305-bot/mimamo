/**
 * sendPairNotification.ts
 *
 * Firestore トリガー: users/{userId}/notifications/{notifId} が作成されたとき。
 *
 * checkNoResponse・onPairDissolved・pairing_service.dart が書き込む
 * notifications サブコレクションのレコードを FCM で実際に送信する。
 *
 * 対応する通知タイプ:
 *   - "pair_established"   : ペアリング確立通知
 *   - "pair_dissolved"     : ペアリング解除通知
 *   - "no_response_detected"  : 応答なし検知通知（Watcher 宛）
 *   - "no_response_resolved"  : 接続回復通知（Watcher 宛）
 *   - "region_changed"     : 地域変更通知（Watcher 宛）
 *
 * Requirements: 3.8, 10.1, 10.2
 */

import * as admin from "firebase-admin";
import { onDocumentCreated } from "firebase-functions/v2/firestore";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();
const messaging = admin.messaging();

// ---------------------------------------------------------------------------
// 型定義
// ---------------------------------------------------------------------------

interface NotificationRecord {
  type: string;
  pairId?: string;
  watcherId?: string;
  watcheeId?: string;
  safetyStatus?: string;
  sent: boolean;
}

// ---------------------------------------------------------------------------
// 通知テキスト生成
// ---------------------------------------------------------------------------

function buildTitle(type: string): string {
  switch (type) {
    case "pair_established":
      return "ペアリングが完了しました";
    case "pair_dissolved":
      return "ペアリングが解除されました";
    case "no_response_detected":
      return "応答がありません";
    case "no_response_resolved":
      return "接続が回復しました";
    case "region_changed":
      return "地域情報が更新されました";
    case "inactivity_resolved":
      return "安否が確認できました";
    case "disaster_resolved":
      return "災害警報が解除されました";
    case "monitoring_suspended":
      return "見守りが一時停止しています";
    case "monitoring_resumed":
      return "見守りが再開されました";
    case "battery_low":
      return "バッテリーが低下しています";
    case "battery_recovered":
      return "バッテリーが回復しました";
    case "disaster_recovery_detected":
      return "災害後の活動を確認しました";
    default:
      return "mimamo からのお知らせ";
  }
}

function buildBody(type: string, watcheeName: string): string {
  switch (type) {
    case "pair_established":
      return `${watcheeName}さんとのペアリングが完了しました。安否情報を確認できます。`;
    case "pair_dissolved":
      return `${watcheeName}さんとのペアリングが解除されました。`;
    case "no_response_detected":
      return `${watcheeName}さんから24時間以上応答がありません。安否を確認してください。`;
    case "no_response_resolved":
      return `${watcheeName}さんの接続が回復しました。`;
    case "region_changed":
      return `${watcheeName}さんの地域情報が更新されました。`;
    case "inactivity_resolved":
      return `${watcheeName}さんの活動が確認されました。安否アラートが解消されました。`;
    case "disaster_resolved":
      return `${watcheeName}さんの地域の災害警報が解除されました。`;
    case "monitoring_suspended":
      return `${watcheeName}さんの見守りが一時停止されています。権限設定を確認するよう伝えてください。`;
    case "monitoring_resumed":
      return `${watcheeName}さんの見守りが再開されました。`;
    case "battery_low":
      return `${watcheeName}さんのスマホのバッテリーが低下しています。充電が必要かもしれません。`;
    case "battery_recovered":
      return `${watcheeName}さんのスマホのバッテリーが回復しました。`;
    case "disaster_recovery_detected":
      return `${watcheeName}さんのスマホに動きがありました（災害後の活動を確認）。`;
    default:
      return "mimamoからお知らせがあります。";
  }
}

// ---------------------------------------------------------------------------
// FCM トークン取得
// ---------------------------------------------------------------------------

async function getFcmTokens(userId: string): Promise<string[]> {
  const userDoc = await db.collection("users").doc(userId).get();
  if (!userDoc.exists) return [];
  return (userDoc.data()?.fcmTokens as string[]) ?? [];
}

// ---------------------------------------------------------------------------
// Watchee の表示名取得
// ---------------------------------------------------------------------------

async function getDisplayName(userId: string): Promise<string> {
  try {
    const userDoc = await db.collection("users").doc(userId).get();
    const name = userDoc.data()?.displayName as string | undefined;
    return name && name.trim().length > 0 ? name.trim() : "見守られる方";
  } catch {
    return "見守られる方";
  }
}

// ---------------------------------------------------------------------------
// Cloud Function
// ---------------------------------------------------------------------------

/**
 * sendPairNotification
 *
 * users/{userId}/notifications/{notifId} の onCreate でトリガー。
 * sent フラグが false のレコードを FCM で送信し、sent を true に更新する。
 */
export const sendPairNotification = onDocumentCreated(
  {
    document: "users/{userId}/notifications/{notifId}",
    region: "asia-northeast1",
  },
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const notif = snapshot.data() as NotificationRecord;

    // 既に送信済みの場合はスキップ（冪等性）
    if (notif.sent) {
      console.log(`[sendPairNotification] 送信済みのためスキップ: ${event.params.notifId}`);
      return;
    }

    const userId = event.params.userId;
    const notifId = event.params.notifId;
    const type = notif.type;

    console.log(`[sendPairNotification] 通知処理開始: userId=${userId}, type=${type}, notifId=${notifId}`);

    // Watchee の表示名を取得（watcheeId があれば使用、なければ userId を相手とする）
    const watcheeId = notif.watcheeId ?? userId;
    const watcheeName = await getDisplayName(watcheeId);

    // 送信先 FCM トークン取得
    const tokens = await getFcmTokens(userId);
    if (tokens.length === 0) {
      console.log(`[sendPairNotification] FCM トークンなし: userId=${userId}`);
      // sent を true にしてスキップ（リトライを防ぐ）
      await snapshot.ref.update({ sent: true });
      return;
    }

    const title = buildTitle(type);
    const body = buildBody(type, watcheeName);

    // FCM データペイロード
    const dataPayload: Record<string, string> = {
      notifType: type,
      watcheeId,
      watcheeName,
    };
    if (notif.pairId) dataPayload.pairId = notif.pairId;
    if (notif.safetyStatus) dataPayload.safetyStatus = notif.safetyStatus;

    // FCM 送信（最大 500 トークンずつチャンク処理）
    const chunkSize = 500;
    let successCount = 0;
    let failureCount = 0;

    for (let i = 0; i < tokens.length; i += chunkSize) {
      const tokenChunk = tokens.slice(i, i + chunkSize);
      try {
        const response = await messaging.sendEachForMulticast({
          tokens: tokenChunk,
          notification: { title, body },
          data: dataPayload,
          android: {
            priority: "high",
            notification: { channelId: "safety_alerts" },
          },
          apns: {
            payload: {
              aps: {
                alert: { title, body },
                sound: "default",
                badge: 1,
              },
            },
          },
        });
        successCount += response.successCount;
        failureCount += response.failureCount;
      } catch (err) {
        console.error(`[sendPairNotification] FCM 送信エラー: notifId=${notifId}`, err);
        failureCount += tokenChunk.length;
      }
    }

    console.log(
      `[sendPairNotification] 送信完了: userId=${userId}, type=${type}, ` +
      `success=${successCount}, failure=${failureCount}`
    );

    // sent フラグを true に更新（再送防止）
    await snapshot.ref.update({ sent: true });
  }
);
