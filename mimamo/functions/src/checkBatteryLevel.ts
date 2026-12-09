/**
 * checkBatteryLevel.ts
 *
 * Cloud Scheduler（毎15分）でトリガーされる Cloud Function。
 * 全 Watchee を走査し、battery_level <= 15% かつ is_charging == false の場合、
 * safetyStatus を "warning_battery" に更新し、Watcher へ通知する。
 *
 * バッテリー回復時（充電開始 or battery_level > 15%）は safetyStatus を "normal"
 * に戻し、Watcher へ通知する。
 *
 * 新仕様書 FR-4 参照。
 */

import * as admin from "firebase-admin";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { Timestamp } from "firebase-admin/firestore";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();

/** バッテリー低下警告の閾値（%） */
const BATTERY_WARNING_THRESHOLD = 15;

// ---------------------------------------------------------------------------
// ヘルパー: Watcher へ通知レコードを書き込む
// ---------------------------------------------------------------------------

async function notifyWatchers(
  watcheeId: string,
  type: "battery_low" | "battery_recovered"
): Promise<void> {
  const pairsSnap = await db
    .collection("pairs")
    .where("watcheeId", "==", watcheeId)
    .where("status", "==", "active")
    .get();

  if (pairsSnap.empty) return;

  const batch = db.batch();
  for (const pairDoc of pairsSnap.docs) {
    const watcherId = pairDoc.data().watcherId as string;
    const notifRef = db
      .collection("users")
      .doc(watcherId)
      .collection("notifications")
      .doc();
    batch.set(notifRef, {
      type,
      watcheeId,
      createdAt: Timestamp.now(),
      sent: false,
    });
  }
  await batch.commit();
}

// ---------------------------------------------------------------------------
// Cloud Function
// ---------------------------------------------------------------------------

/**
 * checkBatteryLevel
 *
 * 毎15分に実行。
 * - battery_level <= 15% かつ is_charging == false:
 *     safetyStatus が warning_battery 以外なら "warning_battery" に更新
 * - battery_level > 15% または is_charging == true:
 *     safetyStatus が warning_battery の場合は "normal" に戻す
 *
 * 新仕様書 FR-4: WARNING_BATTERY ステータス判定
 */
export const checkBatteryLevel = onSchedule(
  {
    schedule: "every 15 minutes",
    timeZone: "UTC",
    region: "asia-northeast1",
  },
  async () => {
    const watcheesSnapshot = await db.collection("watchees").get();
    if (watcheesSnapshot.empty) return;

    const promises: Promise<void>[] = [];

    for (const watcheeDoc of watcheesSnapshot.docs) {
      const watcheeId = watcheeDoc.id;
      const data = watcheeDoc.data();
      const currentStatus: string = data.safetyStatus ?? "normal";

      // batteryLevel / isCharging が未設定の場合はスキップ
      if (data.batteryLevel === undefined || data.batteryLevel === null) {
        continue;
      }

      const batteryLevel: number = data.batteryLevel;
      const isCharging: boolean = data.isCharging ?? false;

      const isLowBattery = batteryLevel <= BATTERY_WARNING_THRESHOLD && !isCharging;

      promises.push(
        (async () => {
          if (isLowBattery && currentStatus !== "warning_battery") {
            // バッテリー低下 → warning_battery に更新
            // ただし disaster_alert / no_response などより重大なステータスは上書きしない
            if (
              currentStatus === "disaster_alert" ||
              currentStatus === "no_response"
            ) {
              return;
            }

            await db.collection("watchees").doc(watcheeId).update({
              safetyStatus: "warning_battery",
            });
            await notifyWatchers(watcheeId, "battery_low");
            console.log(
              `[checkBatteryLevel] バッテリー低下検知: watcheeId=${watcheeId}, level=${batteryLevel}%`
            );
          } else if (
            !isLowBattery &&
            currentStatus === "warning_battery"
          ) {
            // バッテリー回復 → normal に戻す
            await db.collection("watchees").doc(watcheeId).update({
              safetyStatus: "normal",
            });
            await notifyWatchers(watcheeId, "battery_recovered");
            console.log(
              `[checkBatteryLevel] バッテリー回復: watcheeId=${watcheeId}, level=${batteryLevel}%`
            );
          }
        })()
      );
    }

    await Promise.all(promises);
  }
);
