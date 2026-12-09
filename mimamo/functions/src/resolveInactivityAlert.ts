/**
 * resolveInactivityAlert.ts
 *
 * Firestore トリガー: watchees/{watcheeId} の lastActivityAt フィールドが
 * 更新されたとき（onDocumentUpdated）に起動する Cloud Function。
 *
 * 動作:
 *   1. safetyStatus が "inactive_alert" の場合のみ処理する
 *   2. safetyStatus を "normal" に更新する
 *   3. alerts コレクションで未解決（resolvedAt == null）の InactivityAlert を
 *      resolvedAt = now で閉じる
 *   4. 全ペア Watcher の notifications サブコレクションに "inactivity_resolved"
 *      レコードを書き込む（sendPairNotification が FCM 送信を担う）
 *
 * Requirements: 5.6
 */

import * as admin from "firebase-admin";
import { onDocumentUpdated } from "firebase-functions/v2/firestore";
import { Timestamp } from "firebase-admin/firestore";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();

// ---------------------------------------------------------------------------
// ヘルパー: 未解決 InactivityAlert を解消する
// ---------------------------------------------------------------------------

/**
 * watcheeId に紐付く未解決（resolvedAt == null）の InactivityAlert を
 * すべて resolvedAt = now でクローズする。
 *
 * @param watcheeId - Watchee の Firestore ドキュメント ID
 * @param now       - 解消時刻
 */
async function resolveOpenAlerts(watcheeId: string, now: Date): Promise<void> {
  const alertsSnap = await db
    .collection("alerts")
    .where("watcheeId", "==", watcheeId)
    .where("type", "==", "inactivity")
    .where("resolvedAt", "==", null)
    .get();

  if (alertsSnap.empty) return;

  const batch = db.batch();
  for (const alertDoc of alertsSnap.docs) {
    batch.update(alertDoc.ref, {
      resolvedAt: Timestamp.fromDate(now),
    });
  }
  await batch.commit();

  console.log(
    `[resolveInactivityAlert] ${alertsSnap.size} 件のアラートを解消: watcheeId=${watcheeId}`
  );
}

// ---------------------------------------------------------------------------
// ヘルパー: Watcher へ解消通知レコードを書き込む
// ---------------------------------------------------------------------------

/**
 * 全ペア Watcher の notifications サブコレクションに
 * "inactivity_resolved" レコードを書き込む。
 * sendPairNotification トリガーが実際の FCM 送信を担う。
 *
 * @param watcheeId - Watchee の Firestore ドキュメント ID
 */
async function notifyWatchersResolved(watcheeId: string): Promise<void> {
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
      type: "inactivity_resolved",
      watcheeId,
      createdAt: Timestamp.now(),
      sent: false,
    });
  }
  await batch.commit();

  console.log(
    `[resolveInactivityAlert] ${pairsSnap.size} 名の Watcher へ解消通知を記録: watcheeId=${watcheeId}`
  );
}

// ---------------------------------------------------------------------------
// Cloud Function
// ---------------------------------------------------------------------------

/**
 * resolveInactivityAlert
 *
 * watchees/{watcheeId} が更新されたとき、lastActivityAt が新しくなっており
 * かつ safetyStatus が "inactive_alert" であれば解消処理を行う。
 *
 * Requirements: 5.6
 */
export const resolveInactivityAlert = onDocumentUpdated(
  {
    document: "watchees/{watcheeId}",
    region: "asia-northeast1",
  },
  async (event) => {
    const before = event.data?.before?.data();
    const after = event.data?.after?.data();

    if (!before || !after) return;

    const watcheeId = event.params.watcheeId;

    // safetyStatus が inactive_alert でなければ何もしない
    if (after.safetyStatus !== "inactive_alert") return;

    // lastActivityAt が更新されていなければ何もしない
    const beforeActivity = before.lastActivityAt as Timestamp | undefined;
    const afterActivity = after.lastActivityAt as Timestamp | undefined;

    if (!afterActivity) return;

    // 更新前と同じタイムスタンプならスキップ（他フィールドの更新）
    if (
      beforeActivity &&
      beforeActivity.toMillis() === afterActivity.toMillis()
    ) {
      return;
    }

    // 活動時刻が直近（更新から5分以内）であることを確認する
    // （古い lastActivityAt への書き戻しで誤発火しないようにする）
    const now = new Date();
    const activityAge = now.getTime() - afterActivity.toDate().getTime();
    const FIVE_MINUTES_MS = 5 * 60 * 1000;

    if (activityAge > FIVE_MINUTES_MS) {
      console.log(
        `[resolveInactivityAlert] lastActivityAt が古すぎるためスキップ: ` +
          `watcheeId=${watcheeId}, age=${Math.round(activityAge / 1000)}s`
      );
      return;
    }

    console.log(
      `[resolveInactivityAlert] InactivityAlert 解消処理開始: watcheeId=${watcheeId}`
    );

    // 1. safetyStatus を normal に更新
    await db.collection("watchees").doc(watcheeId).update({
      safetyStatus: "normal",
    });

    // 2. 未解決アラートを解消
    await resolveOpenAlerts(watcheeId, now);

    // 3. Watcher へ解消通知を記録
    await notifyWatchersResolved(watcheeId);

    console.log(
      `[resolveInactivityAlert] 解消処理完了: watcheeId=${watcheeId}`
    );
  }
);
