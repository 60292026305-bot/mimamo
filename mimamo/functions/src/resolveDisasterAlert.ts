/**
 * resolveDisasterAlert.ts
 *
 * Firestore トリガー: pendingDisasterEvents/{eventId} の onCreate。
 * resolved == true のイベントのみ処理する。
 *
 * 動作:
 *   1. 解除電文の対象地域名を title/content から抽出する
 *   2. その地域に居住する Watchee で safetyStatus == "disaster_alert" のものを検索する
 *   3. safetyStatus を "normal" に更新する
 *   4. alerts コレクションで未解決（resolvedAt == null）の DisasterAlert を閉じる
 *   5. 全ペア Watcher の notifications サブコレクションに "disaster_resolved"
 *      レコードを書き込む（sendPairNotification が FCM 送信を担う）
 *
 * Requirements: 6.7
 */

import * as admin from "firebase-admin";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { Timestamp } from "firebase-admin/firestore";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();

// ---------------------------------------------------------------------------
// 型定義
// ---------------------------------------------------------------------------

interface PendingDisasterEventData {
  entryId: string;
  title: string;
  content: string;
  eventCategory: string;
  resolved: boolean;
  regionName?: string;
}

interface WatcheeRegion {
  prefectureCode: string;
  prefectureName: string;
  municipalityCode: string;
  municipalityName: string;
}

interface WatcheeData {
  region: WatcheeRegion | null;
  safetyStatus: string;
}

// ---------------------------------------------------------------------------
// ヘルパー: 解除電文の対象地域に Watchee の居住地域が含まれるか判定
// ---------------------------------------------------------------------------

/**
 * 解除電文の title/content に Watchee の地域名が含まれるか判定する。
 * processDisasterEvents.ts の regionMatches と同じロジックを使用。
 */
function regionMatchesResolution(
  eventTitle: string,
  eventContent: string,
  prefectureName: string,
  municipalityName: string
): boolean {
  const text = `${eventTitle} ${eventContent}`;
  if (text.includes(prefectureName)) return true;
  if (municipalityName && text.includes(municipalityName)) return true;
  return false;
}

// ---------------------------------------------------------------------------
// ヘルパー: 未解決 DisasterAlert を解消する
// ---------------------------------------------------------------------------

/**
 * watcheeId に紐付く未解決（resolvedAt == null）の DisasterAlert を
 * resolvedAt = now でクローズする。
 */
async function resolveOpenDisasterAlerts(
  watcheeId: string,
  now: Date
): Promise<void> {
  const snap = await db
    .collection("alerts")
    .where("watcheeId", "==", watcheeId)
    .where("type", "==", "disaster")
    .where("resolvedAt", "==", null)
    .get();

  if (snap.empty) return;

  const batch = db.batch();
  for (const doc of snap.docs) {
    batch.update(doc.ref, {
      resolvedAt: Timestamp.fromDate(now),
    });
  }
  await batch.commit();

  console.log(
    `[resolveDisasterAlert] ${snap.size} 件の DisasterAlert を解消: watcheeId=${watcheeId}`
  );
}

// ---------------------------------------------------------------------------
// ヘルパー: Watcher へ解消通知レコードを書き込む
// ---------------------------------------------------------------------------

/**
 * 全ペア Watcher の notifications サブコレクションに
 * "disaster_resolved" レコードを書き込む。
 */
async function notifyWatchersDisasterResolved(
  watcheeId: string,
  regionName: string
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
      type: "disaster_resolved",
      watcheeId,
      regionName,
      createdAt: Timestamp.now(),
      sent: false,
    });
  }
  await batch.commit();

  console.log(
    `[resolveDisasterAlert] ${pairsSnap.size} 名の Watcher へ解消通知を記録: watcheeId=${watcheeId}`
  );
}

/**
 * 全ペア Watcher の notifications サブコレクションに
 * "disaster_recovery_detected" レコードを書き込む（FR-5.3）。
 *
 * 災害発生後に Watchee のスマホが動いて SAFE に復帰した際の安心通知。
 * 「〇〇さんのスマホに動きがありました（災害後の活動を確認）」に相当。
 */
async function notifyWatchersDisasterRecovery(
  watcheeId: string,
  regionName: string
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
      type: "disaster_recovery_detected",
      watcheeId,
      regionName,
      createdAt: Timestamp.now(),
      sent: false,
    });
  }
  await batch.commit();

  console.log(
    `[resolveDisasterAlert] ${pairsSnap.size} 名の Watcher へ安心通知を記録: watcheeId=${watcheeId}`
  );
}

// ---------------------------------------------------------------------------
// Cloud Function
// ---------------------------------------------------------------------------

/**
 * resolveDisasterAlert
 *
 * pendingDisasterEvents/{eventId} が作成され、resolved == true の場合に
 * 対象地域の Watchee の DisasterAlert を解消する。
 *
 * Requirements: 6.7
 */
export const resolveDisasterAlert = onDocumentCreated(
  {
    document: "pendingDisasterEvents/{eventId}",
    region: "asia-northeast1",
  },
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const disasterEvent = snapshot.data() as PendingDisasterEventData;

    // resolved == true の解除電文のみ処理する
    if (!disasterEvent.resolved) return;

    console.log(
      `[resolveDisasterAlert] 解除電文を処理: entryId=${disasterEvent.entryId}, ` +
        `category=${disasterEvent.eventCategory}, title="${disasterEvent.title}"`
    );

    // disaster_alert 状態の Watchee を全件取得して地域照合する
    const watcheesSnap = await db
      .collection("watchees")
      .where("safetyStatus", "==", "disaster_alert")
      .get();

    if (watcheesSnap.empty) {
      console.log("[resolveDisasterAlert] disaster_alert 状態の Watchee なし。終了。");
      return;
    }

    const now = new Date();
    const promises: Promise<void>[] = [];

    for (const watcheeDoc of watcheesSnap.docs) {
      const watcheeId = watcheeDoc.id;
      const data = watcheeDoc.data() as WatcheeData;

      // Region 未設定の Watchee はスキップ
      if (!data.region) continue;

      const { prefectureName, municipalityName } = data.region;
      if (!prefectureName) continue;

      // 地域照合
      const matches = regionMatchesResolution(
        disasterEvent.title,
        disasterEvent.content ?? "",
        prefectureName,
        municipalityName ?? ""
      );

      // 地域が一致しない場合でも、電文に地域情報が含まれていない解除電文
      // （例: 津波全解除）は全 Watchee に適用するため、
      // タイトルが地域名を含まない広域解除電文かどうかを確認する
      const isNationwideResolution =
        /全て|全域|全国|全.*解除|すべて/.test(disasterEvent.title);

      if (!matches && !isNationwideResolution) continue;

      const regionName = `${prefectureName}${municipalityName ?? ""}`;

      promises.push(
        (async () => {
          // 1. safetyStatus を normal に更新
          await db.collection("watchees").doc(watcheeId).update({
            safetyStatus: "normal",
          });

          // 2. 未解決 DisasterAlert を解消
          await resolveOpenDisasterAlerts(watcheeId, now);

          // 3. Watcher へ解消通知（disaster_resolved）と安心通知（disaster_recovery_detected）を記録
          await notifyWatchersDisasterResolved(watcheeId, regionName);
          await notifyWatchersDisasterRecovery(watcheeId, regionName);

          console.log(
            `[resolveDisasterAlert] 解消完了: watcheeId=${watcheeId}, region=${regionName}`
          );
        })()
      );
    }

    await Promise.all(promises);
    console.log("[resolveDisasterAlert] 全処理完了");
  }
);
