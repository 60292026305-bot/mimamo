/**
 * processDisasterEvents.ts
 *
 * Firestore トリガー: pendingDisasterEvents/{eventId} への onCreate。
 * 各 Watchee の居住地域と防災電文の対象地域を照合し、一致した Watchee に
 * DisasterAlert を生成する。
 *
 * Requirements: 6.3, 6.4, 6.5, 6.7, 6.8
 */

import * as admin from "firebase-admin";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { Timestamp } from "firebase-admin/firestore";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();

interface WatcheeRegion {
  prefectureCode: string;
  prefectureName: string;
  municipalityCode: string;
  municipalityName: string;
}

interface WatcheeData {
  userId: string;
  region: WatcheeRegion | null;
  safetyStatus: string;
}

interface PendingDisasterEvent {
  entryId: string;
  title: string;
  content: string;
  eventCategory: string;
  updatedAt: Timestamp;
  fetchedAt: Timestamp;
  rawXmlTitle: string;
}

/**
 * 防災電文の title/content に地域名が含まれているか判定する。
 */
function regionMatches(
  eventTitle: string,
  eventContent: string,
  prefectureName: string,
  municipalityName: string
): boolean {
  const text = `${eventTitle} ${eventContent}`;
  // 都道府県名レベルでマッチ（例: "東京都", "大阪府", "北海道"）
  if (text.includes(prefectureName)) return true;
  // 市区町村名でもマッチ
  if (municipalityName && text.includes(municipalityName)) return true;
  return false;
}

/**
 * 重複送信チェック: disasterEventsSent/{entryId}_{watcheeId} が存在するか確認する。
 * Requirements 6.5
 */
async function isAlreadySent(entryId: string, watcheeId: string): Promise<boolean> {
  const docId = `${encodeURIComponent(entryId)}_${watcheeId}`.substring(0, 500);
  const doc = await db.collection("disasterEventsSent").doc(docId).get();
  return doc.exists;
}

/**
 * DisasterAlert を生成し、Watchee の safetyStatus を更新する。
 */
async function createDisasterAlert(
  watcheeId: string,
  event: PendingDisasterEvent,
  regionName: string
): Promise<void> {
  const entryId = event.entryId;
  const batch = db.batch();

  // alerts コレクションに DisasterAlert を追加
  const alertRef = db.collection("alerts").doc();
  batch.set(alertRef, {
    watcheeId,
    type: "disaster",
    generatedAt: Timestamp.now(),
    resolvedAt: null,
    disasterEventId: entryId,
    severity: event.eventCategory,
    regionName,
    notifiedWatcherIds: [],
  });

  // Watchee の safetyStatus を disaster_alert に更新
  const watcheeRef = db.collection("watchees").doc(watcheeId);
  batch.update(watcheeRef, { safetyStatus: "disaster_alert" });

  // 重複防止レコードを記録
  const sentDocId = `${encodeURIComponent(entryId)}_${watcheeId}`.substring(0, 500);
  const sentRef = db.collection("disasterEventsSent").doc(sentDocId);
  batch.set(sentRef, {
    eventId: entryId,
    watcheeId,
    sentAt: Timestamp.now(),
  });

  await batch.commit();
}

/**
 * processDisasterEvents
 *
 * pendingDisasterEvents/{eventId} が作成されたときにトリガーされる。
 * 全 Watchee の居住地域と照合し、一致した Watchee に DisasterAlert を生成する。
 */
export const processDisasterEvents = onDocumentCreated(
  {
    document: "pendingDisasterEvents/{eventId}",
    region: "asia-northeast1",
  },
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) {
      console.warn("[processDisasterEvents] スナップショットが null のためスキップします");
      return;
    }

    const disasterEvent = snapshot.data() as PendingDisasterEvent;
    console.log(
      `[processDisasterEvents] 処理開始: entryId=${disasterEvent.entryId}, ` +
        `category=${disasterEvent.eventCategory}, title="${disasterEvent.title}"`
    );

    // watchees コレクション全件を取得
    const watcheesSnapshot = await db.collection("watchees").get();
    if (watcheesSnapshot.empty) {
      console.log("[processDisasterEvents] Watchee が存在しないため終了");
      return;
    }

    const promises: Promise<void>[] = [];

    for (const watcheeDoc of watcheesSnapshot.docs) {
      const watcheeId = watcheeDoc.id;
      const data = watcheeDoc.data() as WatcheeData;

      // Region 未設定の Watchee はスキップ (Requirements 6.8)
      if (!data.region || data.safetyStatus === "no_region") {
        continue;
      }

      const { prefectureName, municipalityName } = data.region;
      if (!prefectureName) continue;

      // 地域照合
      const matches = regionMatches(
        disasterEvent.title,
        disasterEvent.content ?? "",
        prefectureName,
        municipalityName ?? ""
      );

      if (!matches) continue;

      // 重複チェック (Requirements 6.5)
      promises.push(
        (async () => {
          const alreadySent = await isAlreadySent(disasterEvent.entryId, watcheeId);
          if (alreadySent) {
            console.log(
              `[processDisasterEvents] 重複スキップ: watcheeId=${watcheeId}, entryId=${disasterEvent.entryId}`
            );
            return;
          }

          const regionName = `${prefectureName}${municipalityName ?? ""}`;
          await createDisasterAlert(watcheeId, disasterEvent, regionName);
          console.log(
            `[processDisasterEvents] DisasterAlert 生成: watcheeId=${watcheeId}, ` +
              `region=${regionName}, category=${disasterEvent.eventCategory}`
          );
        })()
      );
    }

    await Promise.all(promises);
    console.log("[processDisasterEvents] 処理完了");
  }
);
