/**
 * checkNoResponse.ts
 *
 * Cloud Scheduler（毎15分）でトリガー。
 * 24時間以上ハートビートが届かない Watchee を検知し、
 * safetyStatus を "no_response" に更新して全ペア Watcher に通知する。
 * デバイス再接続後は safetyStatus を現在の状態に更新する。
 *
 * Requirements: 10.1, 10.2
 */

import * as admin from "firebase-admin";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { Timestamp } from "firebase-admin/firestore";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();

/** no_response 判定閾値（ミリ秒）: 24時間 */
const NO_RESPONSE_THRESHOLD_MS = 24 * 60 * 60 * 1000;

/**
 * Watchee の全ペア Watcher に通知レコードを書き込む（Cloud Functions が FCM 送信）。
 */
async function notifyWatchers(
  watcheeId: string,
  type: string,
  safetyStatus: string
): Promise<void> {
  const pairsSnapshot = await db
    .collection("pairs")
    .where("watcheeId", "==", watcheeId)
    .where("status", "==", "active")
    .get();

  const batch = db.batch();
  for (const pairDoc of pairsSnapshot.docs) {
    const watcherId = pairDoc.data().watcherId as string;
    const notifRef = db.collection("users").doc(watcherId)
      .collection("notifications").doc();
    batch.set(notifRef, {
      type,
      watcheeId,
      safetyStatus,
      createdAt: Timestamp.now(),
      sent: false,
    });
  }
  await batch.commit();
}

/**
 * checkNoResponse
 *
 * 毎15分に実行。
 * - lastHeartbeatAt が 24 時間以上前: safetyStatus を "no_response" に更新
 * - 再接続を検知（no_response → heartbeat が新しくなった）: safetyStatus を "normal" に更新
 */
export const checkNoResponse = onSchedule(
  {
    schedule: "every 15 minutes",
    timeZone: "UTC",
    region: "asia-northeast1",
  },
  async () => {
    const now = new Date();
    const thresholdDate = new Date(now.getTime() - NO_RESPONSE_THRESHOLD_MS);

    const watcheesSnapshot = await db.collection("watchees").get();
    if (watcheesSnapshot.empty) return;

    const promises: Promise<void>[] = [];

    for (const watcheeDoc of watcheesSnapshot.docs) {
      const watcheeId = watcheeDoc.id;
      const data = watcheeDoc.data();
      const currentStatus: string = data.safetyStatus ?? "normal";
      const lastHeartbeatAt: Timestamp | undefined = data.lastHeartbeatAt;

      if (!lastHeartbeatAt) continue;

      const lastHeartbeatDate = lastHeartbeatAt.toDate();
      const isUnresponsive = lastHeartbeatDate < thresholdDate;

      promises.push((async () => {
        if (isUnresponsive && currentStatus !== "no_response") {
          // 24時間以上ハートビートなし → no_response に更新
          await db.collection("watchees").doc(watcheeId).update({
            safetyStatus: "no_response",
          });
          await notifyWatchers(watcheeId, "no_response_detected", "no_response");
          console.log(`[checkNoResponse] no_response 検知: watcheeId=${watcheeId}`);

        } else if (!isUnresponsive && currentStatus === "no_response") {
          // ハートビートが復活 → normal に更新
          await db.collection("watchees").doc(watcheeId).update({
            safetyStatus: "normal",
          });
          await notifyWatchers(watcheeId, "no_response_resolved", "normal");
          console.log(`[checkNoResponse] 接続回復: watcheeId=${watcheeId}`);
        }
      })());
    }

    await Promise.all(promises);
  }
);
