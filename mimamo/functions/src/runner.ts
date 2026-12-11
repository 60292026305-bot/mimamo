/**
 * runner.ts
 *
 * GitHub Actions から直接呼び出すスタンドアロン実行スクリプト。
 * Cloud Functions のトリガーを使わず、コアロジックを順番に実行する。
 *
 * 実行コマンド:
 *   npx ts-node src/runner.ts
 *   または
 *   node lib/runner.js  （tsc ビルド後）
 */

import * as admin from "firebase-admin";
import { Timestamp } from "firebase-admin/firestore";
import fetch from "node-fetch";
import * as xml2js from "xml2js";

// ─── Firebase Admin 初期化 ───────────────────────────────────────────────────
// 環境変数 GOOGLE_APPLICATION_CREDENTIALS または
// FIREBASE_SERVICE_ACCOUNT_JSON (JSON文字列) から認証情報を読み込む

if (admin.apps.length === 0) {
  const serviceAccountJson = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
  if (serviceAccountJson) {
    const serviceAccount = JSON.parse(serviceAccountJson);
    admin.initializeApp({
      credential: admin.credential.cert(serviceAccount),
    });
    console.log("[runner] Firebase を ServiceAccount JSON で初期化しました");
  } else {
    // GOOGLE_APPLICATION_CREDENTIALS 環境変数で認証する場合
    admin.initializeApp();
    console.log("[runner] Firebase をデフォルト認証情報で初期化しました");
  }
}

const db = admin.firestore();
const messaging = admin.messaging();

// ─── 定数 ────────────────────────────────────────────────────────────────────

const DEFAULT_INACTIVITY_THRESHOLD_HOURS = 8;
const DEFAULT_TIMEZONE = "Asia/Tokyo";
const ALERT_WINDOW_START_HOUR = 7;
const ALERT_WINDOW_END_HOUR = 23;
const NO_RESPONSE_THRESHOLD_MS = 24 * 60 * 60 * 1000;
const BATTERY_WARNING_THRESHOLD = 15;
const JMA_FEED_URL = "https://www.data.jma.go.jp/developer/xml/feed/extra.xml";

// ─── FCM 送信ヘルパー ────────────────────────────────────────────────────────

interface FcmPayload {
  watcheeId: string;
  notifType: string;
  title: string;
  body: string;
  data?: Record<string, string>;
}

/**
 * Watchee にペアリングされている全 Watcher に FCM プッシュ通知を送る。
 * fcmTokens が空のユーザーはスキップする。
 */
async function sendFcmToWatchers(payload: FcmPayload): Promise<void> {
  const { watcheeId, notifType, title, body, data = {} } = payload;

  // アクティブなペアを取得
  const pairsSnap = await db
    .collection("pairs")
    .where("watcheeId", "==", watcheeId)
    .where("status", "==", "active")
    .get();

  if (pairsSnap.empty) return;

  // Watchee の表示名を取得
  let watcheeName = "見守られる方";
  try {
    const userDoc = await db.collection("users").doc(watcheeId).get();
    const name = userDoc.data()?.displayName as string | undefined;
    if (name && name.trim().length > 0) watcheeName = name.trim();
  } catch { /* 無視 */ }

  const dataPayload: Record<string, string> = {
    notifType,
    watcheeId,
    watcheeName,
    ...data,
  };

  for (const pairDoc of pairsSnap.docs) {
    const watcherId = pairDoc.data().watcherId as string;
    try {
      const watcherDoc = await db.collection("users").doc(watcherId).get();
      const fcmTokens: string[] = watcherDoc.data()?.fcmTokens ?? [];
      if (fcmTokens.length === 0) continue;

      // 500 トークンずつチャンク送信
      const chunkSize = 500;
      for (let i = 0; i < fcmTokens.length; i += chunkSize) {
        const tokenChunk = fcmTokens.slice(i, i + chunkSize);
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
                aps: { alert: { title, body }, sound: "default", badge: 1 },
              },
            },
          });
          console.log(
            `[FCM] 送信: watcherId=${watcherId}, success=${response.successCount}, failure=${response.failureCount}`
          );
        } catch (err) {
          console.error(`[FCM] 送信エラー: watcherId=${watcherId}`, err);
        }
      }
    } catch (err) {
      console.error(`[FCM] Watcher 情報取得エラー: watcherId=${watcherId}`, err);
    }
  }
}

/**
 * 通知タイプから FCM のタイトル・本文を生成する。
 */
function buildFcmMessage(
  notifType: string,
  watcheeName: string
): { title: string; body: string } {
  switch (notifType) {
    case "inactivity_alert":
      return {
        title: `${watcheeName}さんの安否を確認してください`,
        body: `${watcheeName}さんから長時間応答がありません。`,
      };
    case "inactivity_resolved":
      return {
        title: "安否が確認できました",
        body: `${watcheeName}さんの活動が確認されました。`,
      };
    case "disaster_alert":
      return {
        title: "災害が発生しました",
        body: `${watcheeName}さんの地域で災害が発生しています。`,
      };
    case "disaster_resolved":
      return {
        title: "災害警報が解除されました",
        body: `${watcheeName}さんの地域の警報が解除されました。`,
      };
    case "no_response_detected":
      return {
        title: "応答がありません",
        body: `${watcheeName}さんから24時間以上応答がありません。`,
      };
    case "no_response_resolved":
      return {
        title: "接続が回復しました",
        body: `${watcheeName}さんの接続が回復しました。`,
      };
    case "battery_low":
      return {
        title: "バッテリーが低下しています",
        body: `${watcheeName}さんのスマホのバッテリーが少なくなっています。`,
      };
    case "battery_recovered":
      return {
        title: "バッテリーが回復しました",
        body: `${watcheeName}さんのスマホのバッテリーが回復しました。`,
      };
    case "monitoring_suspended":
      return {
        title: "見守りが一時停止しています",
        body: `${watcheeName}さんの見守りが一時停止されています。`,
      };
    case "monitoring_resumed":
      return {
        title: "見守りが再開されました",
        body: `${watcheeName}さんの見守りが再開されました。`,
      };
    default:
      return {
        title: "mimamo からのお知らせ",
        body: `${watcheeName}さんに関するお知らせがあります。`,
      };
  }
}

// ─── 1. checkInactivity ──────────────────────────────────────────────────────

function getLocalHour(now: Date, timezone: string): number {
  const formatter = new Intl.DateTimeFormat("en-US", {
    timeZone: timezone,
    hour: "numeric",
    hour12: false,
  });
  const h = parseInt(formatter.format(now), 10);
  return h === 24 ? 0 : h;
}

async function runCheckInactivity(): Promise<void> {
  console.log("[checkInactivity] 開始");
  const now = new Date();
  const snap = await db.collection("watchees").get();
  if (snap.empty) return;

  const promises: Promise<void>[] = [];

  for (const doc of snap.docs) {
    const data = doc.data();
    const watcheeId = doc.id;
    const currentStatus: string = data.safetyStatus ?? "normal";

    // 重大なステータスはスキップ
    if (["no_region", "no_response", "disaster_alert"].includes(currentStatus)) continue;

    const lastHeartbeatAt: Timestamp | undefined = data.lastHeartbeatAt;
    if (!lastHeartbeatAt) continue;

    const thresholdHours: number =
      typeof data.inactivityThresholdHours === "number" &&
      data.inactivityThresholdHours >= 4 &&
      data.inactivityThresholdHours <= 24
        ? data.inactivityThresholdHours
        : DEFAULT_INACTIVITY_THRESHOLD_HOURS;

    const thresholdMs = thresholdHours * 60 * 60 * 1000;
    if (now.getTime() - lastHeartbeatAt.toDate().getTime() < thresholdMs) continue;

    const timezone: string =
      typeof data.timezone === "string" ? data.timezone : DEFAULT_TIMEZONE;
    const localHour = getLocalHour(now, timezone);
    if (localHour < ALERT_WINDOW_START_HOUR || localHour >= ALERT_WINDOW_END_HOUR) continue;

    // 同一ウィンドウでアラートが既に存在するか確認
    const windowStart = new Date(now.getTime() - thresholdMs);
    const existing = await db
      .collection("alerts")
      .where("watcheeId", "==", watcheeId)
      .where("type", "==", "inactivity")
      .where("generatedAt", ">=", Timestamp.fromDate(windowStart))
      .limit(1)
      .get();
    if (!existing.empty) continue;

    promises.push(
      (async () => {
        const batch = db.batch();
        const alertRef = db.collection("alerts").doc();
        batch.set(alertRef, {
          watcheeId,
          type: "inactivity",
          generatedAt: Timestamp.fromDate(now),
          resolvedAt: null,
          notifiedWatcherIds: [],
        });
        batch.update(db.collection("watchees").doc(watcheeId), {
          safetyStatus: "inactive_alert",
        });
        await batch.commit();

        // FCM プッシュ通知を送信
        await sendFcmToWatchers({
          watcheeId,
          notifType: "inactivity_alert",
          ...buildFcmMessage("inactivity_alert", "見守られる方"),
        });

        console.log(`[checkInactivity] InactivityAlert 生成: ${watcheeId}`);
      })()
    );
  }

  await Promise.all(promises);
  console.log("[checkInactivity] 完了");
}

// ─── 2. checkNoResponse ──────────────────────────────────────────────────────

async function runCheckNoResponse(): Promise<void> {
  console.log("[checkNoResponse] 開始");
  const now = new Date();
  const threshold = new Date(now.getTime() - NO_RESPONSE_THRESHOLD_MS);
  const snap = await db.collection("watchees").get();
  if (snap.empty) return;

  const promises: Promise<void>[] = [];

  for (const doc of snap.docs) {
    const watcheeId = doc.id;
    const data = doc.data();
    const currentStatus: string = data.safetyStatus ?? "normal";
    const lastHeartbeat: Timestamp | undefined = data.lastHeartbeatAt;
    if (!lastHeartbeat) continue;

    const isUnresponsive = lastHeartbeat.toDate() < threshold;

    promises.push(
      (async () => {
        if (isUnresponsive && currentStatus !== "no_response") {
          await db.collection("watchees").doc(watcheeId).update({ safetyStatus: "no_response" });
          // Watcher へ通知
          const pairs = await db.collection("pairs")
            .where("watcheeId", "==", watcheeId)
            .where("status", "==", "active").get();
          const batch = db.batch();
          for (const p of pairs.docs) {
            const ref = db.collection("users").doc(p.data().watcherId)
              .collection("notifications").doc();
            batch.set(ref, {
              type: "no_response_detected",
              watcheeId,
              createdAt: Timestamp.now(),
              sent: false,
            });
          }
          await batch.commit();

          // FCM プッシュ通知を送信
          await sendFcmToWatchers({
            watcheeId,
            notifType: "no_response_detected",
            ...buildFcmMessage("no_response_detected", "見守られる方"),
          });

          console.log(`[checkNoResponse] no_response 検知: ${watcheeId}`);
        } else if (!isUnresponsive && currentStatus === "no_response") {
          await db.collection("watchees").doc(watcheeId).update({ safetyStatus: "normal" });

          // FCM プッシュ通知（回復）を送信
          await sendFcmToWatchers({
            watcheeId,
            notifType: "no_response_resolved",
            ...buildFcmMessage("no_response_resolved", "見守られる方"),
          });

          console.log(`[checkNoResponse] 接続回復: ${watcheeId}`);
        }
      })()
    );
  }

  await Promise.all(promises);
  console.log("[checkNoResponse] 完了");
}

// ─── 3. checkBatteryLevel ────────────────────────────────────────────────────

async function runCheckBatteryLevel(): Promise<void> {
  console.log("[checkBatteryLevel] 開始");
  const snap = await db.collection("watchees").get();
  if (snap.empty) return;

  const promises: Promise<void>[] = [];

  for (const doc of snap.docs) {
    const watcheeId = doc.id;
    const data = doc.data();
    const currentStatus: string = data.safetyStatus ?? "normal";
    if (data.batteryLevel === undefined || data.batteryLevel === null) continue;

    const batteryLevel: number = data.batteryLevel;
    const isCharging: boolean = data.isCharging ?? false;
    const isLow = batteryLevel <= BATTERY_WARNING_THRESHOLD && !isCharging;

    promises.push(
      (async () => {
        if (isLow && currentStatus !== "warning_battery" &&
            currentStatus !== "disaster_alert" && currentStatus !== "no_response") {
          await db.collection("watchees").doc(watcheeId).update({ safetyStatus: "warning_battery" });

          await sendFcmToWatchers({
            watcheeId,
            notifType: "battery_low",
            ...buildFcmMessage("battery_low", "見守られる方"),
            data: { batteryLevel: String(batteryLevel) },
          });

          console.log(`[checkBatteryLevel] バッテリー低下: ${watcheeId} ${batteryLevel}%`);
        } else if (!isLow && currentStatus === "warning_battery") {
          await db.collection("watchees").doc(watcheeId).update({ safetyStatus: "normal" });

          await sendFcmToWatchers({
            watcheeId,
            notifType: "battery_recovered",
            ...buildFcmMessage("battery_recovered", "見守られる方"),
          });

          console.log(`[checkBatteryLevel] バッテリー回復: ${watcheeId}`);
        }
      })()
    );
  }

  await Promise.all(promises);
  console.log("[checkBatteryLevel] 完了");
}

// ─── 4. pollDisasterFeed ─────────────────────────────────────────────────────

function isResolutionEntry(title: string): boolean {
  return /解除|取消|取り消し|終了/i.test(title);
}

function classifyDisasterEvent(title: string): string | null {
  const t = title.trim();
  if (/津波/.test(t)) return "tsunami";
  if (/地震|震度/.test(t)) {
    const m = t.match(/震度\s*([１-７1-7])/u);
    if (m) {
      const n = parseInt(
        m[1].replace(/[１-９]/g, (c) => String.fromCharCode(c.charCodeAt(0) - 0xfee0)),
        10
      );
      if (!isNaN(n) && n >= 4) return "earthquake";
    }
    if (/震源|地震情報|震度速報/.test(t)) return "earthquake";
    return null;
  }
  if (/洪水/.test(t) && /警報/.test(t)) return "flood";
  if (/気象|暴風|大雨|大雪|高潮|波浪/.test(t) && /警報/.test(t)) return "weather";
  if (/特別警報/.test(t)) return "weather";
  return null;
}

async function runPollDisasterFeed(): Promise<void> {
  console.log("[pollDisasterFeed] 開始");

  let xmlText: string | null = null;
  try {
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    const res = await fetch(JMA_FEED_URL, { headers: { "User-Agent": "mimamo/1.0" } } as any);
    if (res.ok) xmlText = await res.text();
  } catch (e) {
    console.warn("[pollDisasterFeed] フィード取得失敗:", e);
  }

  if (!xmlText) {
    // サービス低下を記録
    await db.collection("systemStatus").doc("disasterFeedStatus").set({
      degraded: true,
      lastCheckedAt: Timestamp.now(),
    }, { merge: true });
    console.log("[pollDisasterFeed] フィード取得不可。degraded=true を記録");
    return;
  }

  // 接続成功
  await db.collection("systemStatus").doc("disasterFeedStatus").set({
    degraded: false,
    lastSuccessAt: Timestamp.now(),
    lastCheckedAt: Timestamp.now(),
  }, { merge: true });

  // XML パース
  const parser = new xml2js.Parser({ explicitArray: true });
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  let parsed: any;
  try {
    parsed = await parser.parseStringPromise(xmlText);
  } catch {
    console.warn("[pollDisasterFeed] XML パース失敗");
    return;
  }

  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const rawEntries: any[] = parsed?.feed?.entry ?? [];
  let saved = 0;

  for (const raw of rawEntries) {
    const entryId: string = raw.id?.[0]?.trim() ?? "";
    const title: string = raw.title?.[0]?.trim() ?? "";
    const content: string = raw.content?.[0]?.trim() ?? raw.summary?.[0]?.trim() ?? "";
    if (!entryId || !title) continue;

    // 処理済み確認
    const safeId = Buffer.from(entryId).toString("base64url").substring(0, 500);
    const processed = await db.collection("processedFeedEntries").doc(safeId).get();
    if (processed.exists) continue;

    const resolved = isResolutionEntry(title);
    let category = classifyDisasterEvent(title);
    if (category === null && resolved) category = "weather";
    if (category === null) {
      await db.collection("processedFeedEntries").doc(safeId).set({
        entryId, processedAt: Timestamp.now(), category: "skipped",
      });
      continue;
    }

    // commit 前に通知対象の watcheeId を収集
    const disasterAlertWatcheeIds: string[] = [];
    const resolvedWatcheeIds: string[] = [];

    // Watchee 地域照合
    const watchees = await db.collection("watchees").get();
    const batch = db.batch();

    for (const wDoc of watchees.docs) {
      const wData = wDoc.data();
      const watcheeId = wDoc.id;
      if (!wData.region || wData.safetyStatus === "no_region") continue;

      const { prefectureName, municipalityName } = wData.region;
      const text = `${title} ${content}`;
      const nationwide = /全て|全域|全国|全.*解除|すべて/.test(title);
      const matches = text.includes(prefectureName) ||
        (municipalityName && text.includes(municipalityName)) ||
        nationwide;
      if (!matches) continue;

      const sentDocId = `${encodeURIComponent(entryId)}_${watcheeId}`.substring(0, 500);
      const alreadySent = await db.collection("disasterEventsSent").doc(sentDocId).get();
      if (alreadySent.exists) continue;

      if (resolved) {
        // 解消
        if (wData.safetyStatus === "disaster_alert") {
          batch.update(db.collection("watchees").doc(watcheeId), { safetyStatus: "normal" });
          resolvedWatcheeIds.push(watcheeId);
        }
      } else {
        // 新規アラート
        const alertRef = db.collection("alerts").doc();
        batch.set(alertRef, {
          watcheeId,
          type: "disaster",
          generatedAt: Timestamp.now(),
          resolvedAt: null,
          severity: category,
          regionName: `${prefectureName}${municipalityName ?? ""}`,
          notifiedWatcherIds: [],
        });
        batch.update(db.collection("watchees").doc(watcheeId), { safetyStatus: "disaster_alert" });
        batch.set(db.collection("disasterEventsSent").doc(sentDocId), {
          eventId: entryId, watcheeId, sentAt: Timestamp.now(),
        });
        disasterAlertWatcheeIds.push(watcheeId);
      }
    }

    await batch.commit();

    // FCM プッシュ通知を送信
    for (const watcheeId of disasterAlertWatcheeIds) {
      await sendFcmToWatchers({
        watcheeId,
        notifType: "disaster_alert",
        ...buildFcmMessage("disaster_alert", "見守られる方"),
        data: { disasterCategory: category ?? "" },
      });
    }
    for (const watcheeId of resolvedWatcheeIds) {
      await sendFcmToWatchers({
        watcheeId,
        notifType: "disaster_resolved",
        ...buildFcmMessage("disaster_resolved", "見守られる方"),
      });
    }
    await db.collection("processedFeedEntries").doc(safeId).set({
      entryId, processedAt: Timestamp.now(), category,
    });
    saved++;
    console.log(`[pollDisasterFeed] 処理: category=${category}, resolved=${resolved}, title="${title}"`);
  }

  console.log(`[pollDisasterFeed] 完了: ${saved} 件処理`);
}

// ─── メイン ──────────────────────────────────────────────────────────────────

async function main(): Promise<void> {
  console.log(`\n=== mimamo runner 開始: ${new Date().toISOString()} ===\n`);

  try {
    await runPollDisasterFeed();
  } catch (e) {
    console.error("[runner] pollDisasterFeed エラー:", e);
  }

  try {
    await runCheckInactivity();
  } catch (e) {
    console.error("[runner] checkInactivity エラー:", e);
  }

  try {
    await runCheckNoResponse();
  } catch (e) {
    console.error("[runner] checkNoResponse エラー:", e);
  }

  try {
    await runCheckBatteryLevel();
  } catch (e) {
    console.error("[runner] checkBatteryLevel エラー:", e);
  }

  console.log(`\n=== mimamo runner 完了: ${new Date().toISOString()} ===\n`);
  process.exit(0);
}

main().catch((e) => {
  console.error("[runner] 致命的エラー:", e);
  process.exit(1);
});
