/**
 * onMonitoringActiveChanged.ts
 *
 * Firestore トリガー: watchees/{watcheeId} が更新されたとき。
 * monitoringActive フィールドの変化を検知し、全ペア Watcher へ通知する。
 *
 * 動作:
 *   - monitoringActive: true  → false: 全 Watcher へ "monitoring_suspended" を送信
 *   - monitoringActive: false → true:  全 Watcher へ "monitoring_resumed"  を送信
 *
 * Requirements: 9.5
 */

import * as admin from "firebase-admin";
import { onDocumentUpdated } from "firebase-functions/v2/firestore";
import { Timestamp } from "firebase-admin/firestore";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();

// ---------------------------------------------------------------------------
// ヘルパー: 全ペア Watcher へ通知レコードを書き込む
// ---------------------------------------------------------------------------

/**
 * 全ペア Watcher の notifications サブコレクションに通知レコードを書き込む。
 * sendPairNotification トリガーが実際の FCM 送信を担う。
 *
 * @param watcheeId - Watchee の Firestore ドキュメント ID
 * @param type      - 通知タイプ ("monitoring_suspended" | "monitoring_resumed")
 */
async function notifyWatchers(
  watcheeId: string,
  type: "monitoring_suspended" | "monitoring_resumed"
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

  console.log(
    `[onMonitoringActiveChanged] ${pairsSnap.size} 名の Watcher へ ` +
      `${type} 通知を記録: watcheeId=${watcheeId}`
  );
}

// ---------------------------------------------------------------------------
// Cloud Function
// ---------------------------------------------------------------------------

/**
 * onMonitoringActiveChanged
 *
 * watchees/{watcheeId} の monitoringActive フィールドが変化したとき、
 * 全ペア Watcher へ監視停止 / 再開通知を送る。
 *
 * Requirements: 9.5
 */
export const onMonitoringActiveChanged = onDocumentUpdated(
  {
    document: "watchees/{watcheeId}",
    region: "asia-northeast1",
  },
  async (event) => {
    const before = event.data?.before?.data();
    const after = event.data?.after?.data();

    if (!before || !after) return;

    const watcheeId = event.params.watcheeId;

    const wasActive = before.monitoringActive as boolean | undefined;
    const isActive = after.monitoringActive as boolean | undefined;

    // monitoringActive に変化がない場合はスキップ
    if (wasActive === isActive) return;

    if (isActive === false && wasActive === true) {
      // true → false: 権限取り消しまたはサービス停止
      console.log(
        `[onMonitoringActiveChanged] 監視停止を検知: watcheeId=${watcheeId}`
      );
      await notifyWatchers(watcheeId, "monitoring_suspended");
    } else if (isActive === true && wasActive === false) {
      // false → true: 監視再開
      console.log(
        `[onMonitoringActiveChanged] 監視再開を検知: watcheeId=${watcheeId}`
      );
      await notifyWatchers(watcheeId, "monitoring_resumed");
    }
  }
);
