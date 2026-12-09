/**
 * sendNotification.ts
 *
 * Firestore トリガー: alerts/{alertId} への onCreate。
 * 新規アラートが作成されたとき、ペア済み Watcher 全員に FCM プッシュ通知を送信する。
 *
 * Requirements: 5.4, 6.4
 */

import * as admin from "firebase-admin";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { Timestamp } from "firebase-admin/firestore";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();
const messaging = admin.messaging();

interface AlertData {
  watcheeId: string;
  type: "inactivity" | "disaster";
  generatedAt: Timestamp;
  resolvedAt: Timestamp | null;
  disasterEventId?: string;
  severity?: string;
  regionName?: string;
  notifiedWatcherIds: string[];
}

interface UserData {
  displayName?: string;
  fcmTokens?: string[];
  role?: string;
}

/**
 * 通知タイトルを生成する。
 */
function buildTitle(
  alert: AlertData,
  watcheeName: string
): string {
  if (alert.type === "inactivity") {
    return `${watcheeName}さんの安否を確認してください`;
  }
  const region = alert.regionName ?? "お住まいの地域";
  const severity = alert.severity ?? "災害";
  return `${region}で${severity}が発生しました`;
}

/**
 * 通知本文を生成する。
 */
function buildBody(
  alert: AlertData,
  watcheeName: string
): string {
  if (alert.type === "inactivity") {
    return `${watcheeName}さんから長時間応答がありません。`;
  }
  return `${watcheeName}さんの地域に影響があります。安否を確認してください。`;
}

/**
 * sendNotification
 *
 * alerts/{alertId} が作成されたときにトリガーされる。
 * ペア済み全 Watcher デバイスに FCM 通知を送信する。
 */
export const sendNotification = onDocumentCreated(
  {
    document: "alerts/{alertId}",
    region: "asia-northeast1",
  },
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const alertId = event.params.alertId;
    const alert = snapshot.data() as AlertData;
    const { watcheeId } = alert;

    if (!watcheeId) {
      console.warn(`[sendNotification] watcheeId が空のためスキップ: alertId=${alertId}`);
      return;
    }

    // Watchee の表示名を取得
    const watcheeUserDoc = await db.collection("users").doc(watcheeId).get();
    const watcheeUser = watcheeUserDoc.data() as UserData | undefined;
    const watcheeName = watcheeUser?.displayName ?? "見守られる方";

    // アクティブなペアを取得
    const pairsSnapshot = await db
      .collection("pairs")
      .where("watcheeId", "==", watcheeId)
      .where("status", "==", "active")
      .get();

    if (pairsSnapshot.empty) {
      console.log(`[sendNotification] アクティブなペアなし: watcheeId=${watcheeId}`);
      return;
    }

    // 各 Watcher の FCM トークンを収集
    const allTokens: string[] = [];
    const watcherIds: string[] = [];

    for (const pairDoc of pairsSnapshot.docs) {
      const watcherId = pairDoc.data().watcherId as string;
      watcherIds.push(watcherId);

      const watcherUserDoc = await db.collection("users").doc(watcherId).get();
      const watcherUser = watcherUserDoc.data() as UserData | undefined;
      const tokens = watcherUser?.fcmTokens ?? [];
      allTokens.push(...tokens);
    }

    if (allTokens.length === 0) {
      console.log(`[sendNotification] 送信先 FCM トークンなし: alertId=${alertId}`);
      return;
    }

    const title = buildTitle(alert, watcheeName);
    const body = buildBody(alert, watcheeName);

    // FCM データペイロード (Flutter 側の AlertPayload.fromMap() が読める形式)
    const dataPayload: Record<string, string> = {
      alertId,
      type: alert.type,
      watcheeName,
      regionName: alert.regionName ?? "",
      severity: alert.severity ?? "",
      timestamp: alert.generatedAt.toDate().toISOString(),
    };

    // FCM Multicast 送信 (最大 500 トークンずつ)
    const chunkSize = 500;
    for (let i = 0; i < allTokens.length; i += chunkSize) {
      const tokenChunk = allTokens.slice(i, i + chunkSize);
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
        console.log(
          `[sendNotification] 送信結果: success=${response.successCount}, ` +
            `failure=${response.failureCount}, alertId=${alertId}`
        );
      } catch (err) {
        console.error(`[sendNotification] FCM 送信エラー: alertId=${alertId}`, err);
      }
    }

    // notifiedWatcherIds を更新
    await db.collection("alerts").doc(alertId).update({
      notifiedWatcherIds: admin.firestore.FieldValue.arrayUnion(...watcherIds),
    });

    console.log(`[sendNotification] 完了: alertId=${alertId}`);
  }
);
