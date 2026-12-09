/**
 * sendSilentPing.ts
 *
 * Cloud Scheduler（毎15分）でトリガー。
 * iOS の Watchee デバイスに FCM Silent Push を送信し、
 * BGAppRefreshTask / workmanager のバックグラウンドフェッチを促す。
 *
 * Requirements: 1.5
 */

import * as admin from "firebase-admin";
import { onSchedule } from "firebase-functions/v2/scheduler";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();
const messaging = admin.messaging();

/**
 * sendSilentPing
 *
 * Watchee ロールのユーザー全員の iOS デバイスに Silent Push を送信する。
 * Flutter 側の workmanager / BGAppRefreshTask がこれを受信してハートビートを送信する。
 */
export const sendSilentPing = onSchedule(
  {
    schedule: "every 15 minutes",
    timeZone: "UTC",
    region: "asia-northeast1",
  },
  async () => {
    console.log("[sendSilentPing] Silent Push 送信開始");

    // watchee ロールのユーザーを取得
    const usersSnapshot = await db
      .collection("users")
      .where("role", "==", "watchee")
      .get();

    if (usersSnapshot.empty) {
      console.log("[sendSilentPing] Watchee ユーザーが存在しないため終了");
      return;
    }

    let totalSent = 0;

    for (const userDoc of usersSnapshot.docs) {
      const userData = userDoc.data();
      const fcmTokens: string[] = userData.fcmTokens ?? [];

      if (fcmTokens.length === 0) continue;

      // FCM Silent Push（content-available: 1）を各トークンに送信
      const chunkSize = 500;
      for (let i = 0; i < fcmTokens.length; i += chunkSize) {
        const tokenChunk = fcmTokens.slice(i, i + chunkSize);
        try {
          const response = await messaging.sendEachForMulticast({
            tokens: tokenChunk,
            // Silent Push: notification なし、data のみ
            data: {
              type: "silent_heartbeat_ping",
              timestamp: new Date().toISOString(),
            },
            apns: {
              headers: {
                // content-available: 1 が iOS の BGAppRefreshTask をトリガー
                "apns-push-type": "background",
                "apns-priority": "5",
              },
              payload: {
                aps: {
                  "content-available": 1,
                },
              },
            },
            android: {
              priority: "normal",
            },
          });

          totalSent += response.successCount;
          if (response.failureCount > 0) {
            console.warn(
              `[sendSilentPing] 失敗トークンあり: uid=${userDoc.id}, ` +
                `failure=${response.failureCount}`
            );
          }
        } catch (err) {
          console.error(
            `[sendSilentPing] 送信エラー: uid=${userDoc.id}`,
            err
          );
        }
      }
    }

    console.log(`[sendSilentPing] 完了: 合計 ${totalSent} デバイスに送信`);
  }
);
