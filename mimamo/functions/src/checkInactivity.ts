/**
 * checkInactivity.ts
 *
 * Cloud Scheduler（毎15分）でトリガーされる Cloud Function。
 * Firestore の watchees コレクションを全件走査し、以下の条件を満たす Watchee に
 * InactivityAlert を生成する。
 *
 * 条件:
 *   1. lastHeartbeatAt が (現在時刻 - inactivityThresholdHours) より古い
 *   2. 現在時刻が Watchee のタイムゾーン（デフォルト Asia/Tokyo）の 07:00〜23:00 の範囲内
 *   3. 同一 8 時間ウィンドウでまだ InactivityAlert を生成していない
 *
 * Requirements: 5.2, 5.3, 5.5
 */

import * as admin from "firebase-admin";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { Timestamp } from "firebase-admin/firestore";

// Firebase Admin の初期化（既に初期化済みの場合はスキップ）
if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();

/** デフォルトの無活動閾値（時間） */
const DEFAULT_INACTIVITY_THRESHOLD_HOURS = 8;

/** デフォルトのタイムゾーン */
const DEFAULT_TIMEZONE = "Asia/Tokyo";

/** アラート生成の対象となる時間帯（開始時刻） */
const ALERT_WINDOW_START_HOUR = 7; // 07:00

/** アラート生成の対象となる時間帯（終了時刻） */
const ALERT_WINDOW_END_HOUR = 23; // 23:00

/**
 * 指定したタイムゾーンにおける現在時刻の「時」を返す。
 *
 * @param now     - UTC基準の日時
 * @param timezone - IANA タイムゾーン文字列（例: "Asia/Tokyo"）
 * @returns タイムゾーン補正後の時（0〜23）
 */
function getLocalHour(now: Date, timezone: string): number {
  const formatter = new Intl.DateTimeFormat("en-US", {
    timeZone: timezone,
    hour: "numeric",
    hour12: false,
  });
  const hourStr = formatter.format(now);
  // "24" は 0 と同義（深夜0時）
  const hour = parseInt(hourStr, 10);
  return hour === 24 ? 0 : hour;
}

/**
 * 同一 8 時間ウィンドウの開始時刻（UTC）を計算する。
 *
 * ウィンドウは Watchee のローカルタイムゾーンの 07:00 を起点として 8 時間ごとに区切られる。
 * 例: 07:00〜15:00 / 15:00〜23:00
 *
 * @param now      - UTC基準の現在時刻
 * @param timezone - IANA タイムゾーン文字列
 * @returns 現在の 8 時間ウィンドウの開始時刻（UTC Date）
 */
function getWindowStart(now: Date, timezone: string): Date {
  // Watchee ローカルタイムで当日の 07:00 を UTC に変換する
  const formatter = new Intl.DateTimeFormat("en-CA", {
    timeZone: timezone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  });
  // "YYYY-MM-DD" 形式の文字列を取得
  const localDateStr = formatter.format(now);

  // 当日 07:00 のローカル時刻を ISO 文字列として作成し UTC に変換
  const windowBase = new Date(`${localDateStr}T07:00:00`);
  // タイムゾーンオフセットを適用して UTC に変換する
  const tzOffsetMs = getTimezoneOffsetMs(timezone, now);
  const windowBaseUtc = new Date(windowBase.getTime() - tzOffsetMs);

  const nowMs = now.getTime();
  const windowBaseMs = windowBaseUtc.getTime();
  const eightHoursMs = 8 * 60 * 60 * 1000;

  // now が windowBase より前（07:00 未満）の場合は前日の 23:00〜07:00 ウィンドウ
  if (nowMs < windowBaseMs) {
    // 前日の 23:00（= 当日07:00 - 8時間）
    return new Date(windowBaseMs - eightHoursMs);
  }

  // 07:00〜15:00 の場合
  if (nowMs < windowBaseMs + eightHoursMs) {
    return windowBaseUtc;
  }

  // 15:00〜23:00 の場合
  return new Date(windowBaseMs + eightHoursMs);
}

/**
 * 指定タイムゾーンと時刻におけるUTCオフセット（ミリ秒）を返す。
 * 正の値 = タイムゾーンは UTC の東側（例: Asia/Tokyo は +32400000ms = +9h）
 *
 * @param timezone - IANA タイムゾーン文字列
 * @param date     - オフセットを計算する基準時刻
 * @returns UTCオフセット（ミリ秒）
 */
function getTimezoneOffsetMs(timezone: string, date: Date): number {
  // UTC の "en-CA" フォーマット
  const utcStr = date.toLocaleString("en-CA", {
    timeZone: "UTC",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: false,
  });

  // ローカルタイムゾーンの "en-CA" フォーマット
  const localStr = date.toLocaleString("en-CA", {
    timeZone: timezone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: false,
  });

  // "YYYY-MM-DD, HH:MM:SS" 形式を "YYYY-MM-DDTHH:MM:SS" に変換して Date.parse
  const utcMs = Date.parse(utcStr.replace(", ", "T"));
  const localMs = Date.parse(localStr.replace(", ", "T"));

  return localMs - utcMs;
}

/**
 * 同一 8 時間ウィンドウ内に既に InactivityAlert が存在するか確認する。
 *
 * @param watcheeId   - Watchee の Firestore ドキュメント ID
 * @param windowStart - ウィンドウ開始時刻（UTC）
 * @returns アラートが存在する場合 true
 */
async function hasAlertInWindow(
  watcheeId: string,
  windowStart: Date
): Promise<boolean> {
  const windowEnd = new Date(
    windowStart.getTime() + DEFAULT_INACTIVITY_THRESHOLD_HOURS * 60 * 60 * 1000
  );

  const snapshot = await db
    .collection("alerts")
    .where("watcheeId", "==", watcheeId)
    .where("type", "==", "inactivity")
    .where("generatedAt", ">=", Timestamp.fromDate(windowStart))
    .where("generatedAt", "<", Timestamp.fromDate(windowEnd))
    .limit(1)
    .get();

  return !snapshot.empty;
}

/**
 * InactivityAlert ドキュメントを作成し、Watchee の safetyStatus を更新する。
 *
 * @param watcheeId - Watchee の Firestore ドキュメント ID
 * @param now       - アラート生成時刻
 */
async function createInactivityAlert(
  watcheeId: string,
  now: Date
): Promise<void> {
  const batch = db.batch();

  // alerts コレクションに InactivityAlert を追加
  const alertRef = db.collection("alerts").doc();
  batch.set(alertRef, {
    watcheeId,
    type: "inactivity",
    generatedAt: Timestamp.fromDate(now),
    resolvedAt: null,
    notifiedWatcherIds: [],
  });

  // Watchee の safetyStatus を inactive_alert に更新
  const watcheeRef = db.collection("watchees").doc(watcheeId);
  batch.update(watcheeRef, {
    safetyStatus: "inactive_alert",
  });

  await batch.commit();
}

/**
 * checkInactivity
 *
 * Cloud Scheduler によって毎 15 分に呼び出される。
 * Requirements: 5.2, 5.3, 5.5
 */
export const checkInactivity = onSchedule(
  {
    schedule: "every 15 minutes",
    timeZone: "UTC",
    region: "asia-northeast1",
  },
  async (_event) => {
    const now = new Date();

    // watchees コレクション全件を取得
    const watcheesSnapshot = await db.collection("watchees").get();

    if (watcheesSnapshot.empty) {
      return;
    }

    const promises: Promise<void>[] = [];

    for (const watcheeDoc of watcheesSnapshot.docs) {
      const data = watcheeDoc.data();
      const watcheeId = watcheeDoc.id;

      // --- 1. lastHeartbeatAt を取得 ---
      const lastHeartbeatAt: Timestamp | undefined = data.lastHeartbeatAt;
      if (!lastHeartbeatAt) {
        // heartbeat が一度も記録されていない場合はスキップ
        continue;
      }
      const lastHeartbeatDate = lastHeartbeatAt.toDate();

      // --- 1b. safetyStatus が no_region / no_response / disaster_alert の場合はスキップ ---
      // - no_region: 地域未設定で監視対象外
      // - no_response: checkNoResponse が管理する状態。上書きしない
      // - disaster_alert: 災害アラート中は無活動アラートを重複生成しない
      const currentStatus: string = data.safetyStatus ?? "normal";
      if (
        currentStatus === "no_region" ||
        currentStatus === "no_response" ||
        currentStatus === "disaster_alert"
      ) {
        continue;
      }

      // --- 2. inactivityThresholdHours を取得（デフォルト 8 時間） ---
      const thresholdHours: number =
        typeof data.inactivityThresholdHours === "number" &&
        data.inactivityThresholdHours >= 4 &&
        data.inactivityThresholdHours <= 24
          ? data.inactivityThresholdHours
          : DEFAULT_INACTIVITY_THRESHOLD_HOURS;

      // --- 3. 無活動時間が閾値を超えているか判定 ---
      const thresholdMs = thresholdHours * 60 * 60 * 1000;
      const inactiveDurationMs = now.getTime() - lastHeartbeatDate.getTime();
      if (inactiveDurationMs < thresholdMs) {
        // 閾値未満の場合はスキップ
        continue;
      }

      // --- 4. Watchee のタイムゾーンを取得（デフォルト Asia/Tokyo） ---
      const timezone: string =
        typeof data.timezone === "string" && data.timezone.length > 0
          ? data.timezone
          : DEFAULT_TIMEZONE;

      // --- 5. 現在時刻がアラート生成ウィンドウ（07:00〜23:00）内か判定 ---
      const localHour = getLocalHour(now, timezone);
      if (
        localHour < ALERT_WINDOW_START_HOUR ||
        localHour >= ALERT_WINDOW_END_HOUR
      ) {
        // 23:00〜07:00 の深夜帯はスキップ
        continue;
      }

      // --- 6. 同一 8 時間ウィンドウで既にアラートが存在するか確認 ---
      const windowStart = getWindowStart(now, timezone);

      promises.push(
        (async () => {
          const alreadyAlerted = await hasAlertInWindow(
            watcheeId,
            windowStart
          );
          if (alreadyAlerted) {
            // 冪等性保証: 同一ウィンドウ内での重複アラートを防ぐ
            return;
          }

          // --- 7. InactivityAlert を生成 ---
          await createInactivityAlert(watcheeId, now);
        })()
      );
    }

    // 全 Watchee の処理を並行実行
    await Promise.all(promises);
  }
);
