/**
 * onPairDissolved.ts
 *
 * Firestore トリガー: pairs/{pairId} の status が "dissolved" に更新されたとき。
 * 元 Watcher の Firestore アクセス権限はセキュリティルールで即時剥奪されるため、
 * ここでは両者への通知レコードを書き込む。
 *
 * Requirements: 3.8
 */

import * as admin from "firebase-admin";
import { onDocumentUpdated } from "firebase-functions/v2/firestore";
import { Timestamp } from "firebase-admin/firestore";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();

/**
 * onPairDissolved
 *
 * pairs/{pairId}.status が "dissolved" に変更されたときに起動する。
 * 両者へ解除通知レコードを書き込む（FCM 送信は sendNotification トリガーとは別に
 * notifications サブコレクション経由で行う設計）。
 */
export const onPairDissolved = onDocumentUpdated(
  {
    document: "pairs/{pairId}",
    region: "asia-northeast1",
  },
  async (event) => {
    const before = event.data?.before?.data();
    const after = event.data?.after?.data();

    // status が dissolved に変わった場合のみ処理
    if (!before || !after) return;
    if (before.status === after.status) return;
    if (after.status !== "dissolved") return;

    const pairId = event.params.pairId;
    const watcherId = after.watcherId as string;
    const watcheeId = after.watcheeId as string;

    console.log(`[onPairDissolved] Pair 解除を検知: pairId=${pairId}, watcherId=${watcherId}, watcheeId=${watcheeId}`);

    const batch = db.batch();

    // Watchee への通知
    const watcheeNotifRef = db.collection("users")
      .doc(watcheeId).collection("notifications").doc();
    batch.set(watcheeNotifRef, {
      type: "pair_dissolved",
      pairId,
      watcherId,
      watcheeId,
      createdAt: Timestamp.now(),
      sent: false,
    });

    // Watcher への通知
    const watcherNotifRef = db.collection("users")
      .doc(watcherId).collection("notifications").doc();
    batch.set(watcherNotifRef, {
      type: "pair_dissolved",
      pairId,
      watcherId,
      watcheeId,
      createdAt: Timestamp.now(),
      sent: false,
    });

    await batch.commit();
    console.log(`[onPairDissolved] 両者への通知レコードを書き込みました: pairId=${pairId}`);
  }
);
