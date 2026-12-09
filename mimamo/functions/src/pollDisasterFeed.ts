/**
 * pollDisasterFeed.ts
 *
 * 気象庁防災情報 Atom フィードを5分ごとにポーリングし、新規防災電文を解析して
 * Firestore の pendingDisasterEvents コレクションへ保存する Cloud Function。
 *
 * 対象イベント:
 *  - 震度3以上の地震情報
 *  - 津波警報
 *  - 洪水警報
 *  - 気象（暴風）警報
 *
 * Requirements: 6.1, 6.2, 6.3, 6.6
 */

import * as admin from "firebase-admin";
import { onSchedule } from "firebase-functions/v2/scheduler";
import * as xml2js from "xml2js";
import fetch, { Response as FetchResponse } from "node-fetch";

// Firebase Admin SDK を初期化（既に初期化されている場合はスキップ）
if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();

// ─── 定数 ────────────────────────────────────────────────────────────────────

/** 気象庁防災情報 Atom フィード URL */
const JMA_FEED_URL =
  "https://www.data.jma.go.jp/developer/xml/feed/extra.xml";

/** サービス低下判定閾値（ミリ秒）: 30分 */
const DEGRADED_THRESHOLD_MS = 30 * 60 * 1000;

/** 指数バックオフの最大リトライ回数 */
const MAX_RETRIES = 5;

/** 指数バックオフの基準遅延（ミリ秒） */
const BASE_DELAY_MS = 1000;

/** 指数バックオフの最大遅延（ミリ秒）: 30秒 */
const MAX_DELAY_MS = 30_000;

/** Firestore コレクション名 */
const COLLECTIONS = {
  processedFeedEntries: "processedFeedEntries",
  pendingDisasterEvents: "pendingDisasterEvents",
  systemStatus: "systemStatus",
} as const;

/** システムステータスドキュメント ID */
const DISASTER_FEED_STATUS_DOC = "disasterFeedStatus";

// ─── 型定義 ──────────────────────────────────────────────────────────────────

/** Atom フィードエントリの生データ */
interface AtomEntry {
  id?: string[];
  title?: string[];
  updated?: string[];
  link?: Array<{ $?: { href?: string; rel?: string } }>;
  content?: string[];
  summary?: string[];
  author?: Array<{ name?: string[] }>;
}

/** 正規化されたフィードエントリ */
interface FeedEntry {
  entryId: string;
  title: string;
  updatedAt: Date;
  link: string;
  content: string;
}

/** Firestore に保存する防災イベント */
interface PendingDisasterEvent {
  entryId: string;
  title: string;
  link: string;
  content: string;
  updatedAt: admin.firestore.Timestamp;
  fetchedAt: admin.firestore.Timestamp;
  eventCategory: DisasterEventCategory;
  rawXmlTitle: string;
  /** 警報解除・取消電文の場合 true。resolveDisasterAlert がこのフラグを監視する。 */
  resolved: boolean;
}

/** 検出された災害カテゴリ */
type DisasterEventCategory =
  | "earthquake"    // 地震情報（震度3以上）
  | "tsunami"       // 津波警報
  | "flood"         // 洪水警報
  | "weather";      // 気象（暴風）警報

/** サービス低下ステータス */
interface DisasterFeedStatus {
  degraded: boolean;
  since: admin.firestore.Timestamp | null;
  lastSuccessAt: admin.firestore.Timestamp | null;
  lastCheckedAt: admin.firestore.Timestamp;
}

// ─── ユーティリティ関数 ─────────────────────────────────────────────────────

/**
 * 指定ミリ秒間スリープする。
 */
function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/**
 * 指数バックオフの遅延時間を計算する（最大 MAX_DELAY_MS）。
 *
 * @param attempt - 0 始まりのリトライ回数
 * @returns ミリ秒単位の遅延時間
 */
function backoffDelay(attempt: number): number {
  // 1s -> 2s -> 4s -> 8s -> 16s -> max 30s
  const delay = BASE_DELAY_MS * Math.pow(2, attempt);
  return Math.min(delay, MAX_DELAY_MS);
}

/**
 * エントリのタイトルが警報解除・取消電文かどうかを判定する。
 *
 * 気象庁の解除電文タイトル例:
 *   "津波警報・注意報・予報の解除について"
 *   "大雨警報（浸水害）解除"
 *   "暴風警報取消"
 *   "洪水警報解除"
 *   "震度速報（取消）"
 *
 * @param title - フィードエントリのタイトル
 * @returns 解除・取消電文であれば true
 */
function isResolutionEntry(title: string): boolean {
  return /解除|取消|取り消し|終了|warning\s*cancel/i.test(title);
}

/**
 * エントリのタイトルから対象の災害カテゴリを判定する。
 * 対象外のイベントは null を返す。
 *
 * 対象:
 *  - 震度3以上の地震情報
 *  - 津波警報（注意報を含む）
 *  - 洪水警報
 *  - 気象警報（暴風を含む）
 */
function classifyDisasterEvent(
  title: string
): DisasterEventCategory | null {
  const t = title.trim();

  // 津波警報（最優先でチェック）
  if (/津波/.test(t)) {
    return "tsunami";
  }

  // 地震情報 — 震度3以上
  // 気象庁タイトル例: "震度速報", "震源・震度に関する情報", "地震情報"
  // 震度3以上を示すキーワード: 震度３, 震度4, 震度5弱, 震度5強, 震度6弱, 震度6強, 震度7
  if (/地震|震度/.test(t)) {
    // 震度の数字を抽出して判定
    // タイトルに "震度" が含まれる場合は個別解析
    const intensityMatch = t.match(/震度\s*([１-７1-7]|[３-７3-7]弱|[５-６5-6]強)/u);
    if (intensityMatch) {
      const intensityStr = intensityMatch[1];
      // 全角数字を半角に変換
      const normalized = intensityStr
        .replace(/[１-９]/g, (c) =>
          String.fromCharCode(c.charCodeAt(0) - 0xfee0)
        );
      const level = parseFloat(normalized);
      if (!isNaN(level) && level >= 3) {
        return "earthquake";
      }
      // 「5弱」「5強」「6弱」「6強」パターン
      if (/[5-7][弱強]/.test(intensityStr) || /[５-７][弱強]/.test(intensityStr)) {
        return "earthquake";
      }
    } else if (
      // タイトルに震度の数字がない地震関連情報（震源情報等）は
      // 下流の地域照合で必要に応じてフィルタリングするため含める
      /震源|地震情報|震度速報/.test(t)
    ) {
      return "earthquake";
    }
    return null;
  }

  // 洪水警報
  if (/洪水/.test(t) && /警報/.test(t)) {
    return "flood";
  }

  // 気象警報（暴風を含む）
  if (
    (/気象|暴風|大雨|大雪|高潮|波浪/.test(t)) &&
    /警報/.test(t)
  ) {
    return "weather";
  }

  return null;
}

// ─── フィード取得（指数バックオフ付き）────────────────────────────────────

/**
 * 気象庁 Atom フィードを取得する。
 * 失敗時は指数バックオフでリトライする（最大 MAX_RETRIES 回）。
 *
 * @returns フィードの XML テキスト。全リトライ失敗時は null を返す。
 */
async function fetchFeedWithBackoff(): Promise<string | null> {
  for (let attempt = 0; attempt <= MAX_RETRIES; attempt++) {
    try {
      const response: FetchResponse = await fetch(JMA_FEED_URL, {
        headers: { "User-Agent": "mimamo-disaster-detector/1.0" },
        // 10秒タイムアウト（node-fetch v2 固有のオプション）
        timeout: 10_000,
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      } as any);

      if (!response.ok) {
        throw new Error(
          `HTTP ${response.status} ${response.statusText}`
        );
      }

      const text = await response.text();
      return text;
    } catch (error) {
      const isLastAttempt = attempt === MAX_RETRIES;
      if (isLastAttempt) {
        console.error(
          `[pollDisasterFeed] フィード取得失敗（全 ${MAX_RETRIES + 1} 回試行）:`,
          error
        );
        return null;
      }

      const delay = backoffDelay(attempt);
      console.warn(
        `[pollDisasterFeed] フィード取得失敗 (試行 ${attempt + 1}/${MAX_RETRIES + 1})、` +
          `${delay}ms 後にリトライします:`,
        error
      );
      await sleep(delay);
    }
  }
  return null;
}

// ─── XML パース ──────────────────────────────────────────────────────────────

/**
 * Atom フィードの XML テキストをパースしてエントリ一覧を返す。
 */
async function parseFeed(xmlText: string): Promise<FeedEntry[]> {
  const parser = new xml2js.Parser({ explicitArray: true });

  let parsed: Record<string, unknown>;
  try {
    parsed = await parser.parseStringPromise(xmlText);
  } catch (err) {
    console.error("[pollDisasterFeed] XML パース失敗:", err);
    return [];
  }

  // Atom フィード構造: feed.entry[]
  const feed = parsed["feed"] as Record<string, unknown> | undefined;
  if (!feed) {
    console.warn("[pollDisasterFeed] Atom feed 要素が見つかりません");
    return [];
  }

  const rawEntries = (feed["entry"] as AtomEntry[] | undefined) ?? [];
  const entries: FeedEntry[] = [];

  for (const raw of rawEntries) {
    const entryId = raw.id?.[0]?.trim();
    const title = raw.title?.[0]?.trim();
    const updatedStr = raw.updated?.[0]?.trim();
    const linkHref =
      raw.link?.[0]?.["$"]?.href ?? raw.link?.[0]?.["$"]?.href ?? "";
    const content =
      raw.content?.[0]?.trim() ?? raw.summary?.[0]?.trim() ?? "";

    if (!entryId || !title || !updatedStr) {
      continue;
    }

    const updatedAt = new Date(updatedStr);
    if (isNaN(updatedAt.getTime())) {
      console.warn(
        `[pollDisasterFeed] 無効な日付 "${updatedStr}" をスキップします (entryId=${entryId})`
      );
      continue;
    }

    entries.push({
      entryId,
      title,
      updatedAt,
      link: linkHref,
      content,
    });
  }

  return entries;
}

// ─── サービス低下状態管理 ──────────────────────────────────────────────────

/**
 * 現在のサービス低下ステータスを Firestore から取得する。
 */
async function getDisasterFeedStatus(): Promise<DisasterFeedStatus | null> {
  const doc = await db
    .collection(COLLECTIONS.systemStatus)
    .doc(DISASTER_FEED_STATUS_DOC)
    .get();

  if (!doc.exists) {
    return null;
  }

  return doc.data() as DisasterFeedStatus;
}

/**
 * サービス低下状態を Firestore に書き込む。
 *
 * @param degraded - 低下中であれば true
 * @param since    - 低下が始まったタイムスタンプ（degraded=true 時のみ）
 */
async function updateDisasterFeedStatus(
  degraded: boolean,
  since: admin.firestore.Timestamp | null,
  lastSuccessAt: admin.firestore.Timestamp | null
): Promise<void> {
  const status: DisasterFeedStatus = {
    degraded,
    since,
    lastSuccessAt,
    lastCheckedAt: admin.firestore.Timestamp.now(),
  };
  await db
    .collection(COLLECTIONS.systemStatus)
    .doc(DISASTER_FEED_STATUS_DOC)
    .set(status, { merge: true });
}

// ─── 重複防止 & イベント保存 ─────────────────────────────────────────────

/**
 * エントリが処理済みかどうかを確認する。
 *
 * @param entryId - フィードエントリの一意 ID
 * @returns 処理済みなら true
 */
async function isAlreadyProcessed(entryId: string): Promise<boolean> {
  // entryId はURLなどの文字列のため、Firestoreドキュメントキーとして使えるよう変換
  const safeId = encodeEntryId(entryId);
  const doc = await db
    .collection(COLLECTIONS.processedFeedEntries)
    .doc(safeId)
    .get();
  return doc.exists;
}

/**
 * エントリ ID を Firestore ドキュメントキーとして使える形式にエンコードする。
 * スラッシュや特殊文字を除去/変換する。
 */
function encodeEntryId(entryId: string): string {
  // URLをBase64風の安全な文字列に変換
  return Buffer.from(entryId).toString("base64url").substring(0, 500);
}

/**
 * エントリを処理済みとしてマークする。
 */
async function markAsProcessed(
  entryId: string,
  category: DisasterEventCategory
): Promise<void> {
  const safeId = encodeEntryId(entryId);
  await db
    .collection(COLLECTIONS.processedFeedEntries)
    .doc(safeId)
    .set({
      entryId,
      category,
      processedAt: admin.firestore.Timestamp.now(),
    });
}

/**
 * 新規防災イベントを pendingDisasterEvents コレクションに保存する。
 * タスク 7.2 の地域照合処理がこのコレクションを参照する。
 */
async function savePendingDisasterEvent(
  entry: FeedEntry,
  category: DisasterEventCategory,
  resolved = false
): Promise<void> {
  const event: PendingDisasterEvent = {
    entryId: entry.entryId,
    title: entry.title,
    link: entry.link,
    content: entry.content,
    updatedAt: admin.firestore.Timestamp.fromDate(entry.updatedAt),
    fetchedAt: admin.firestore.Timestamp.now(),
    eventCategory: category,
    rawXmlTitle: entry.title,
    resolved,
  };

  // エントリ ID をドキュメント ID として使用（冪等性を保つ）
  const safeId = encodeEntryId(entry.entryId);
  await db
    .collection(COLLECTIONS.pendingDisasterEvents)
    .doc(safeId)
    .set(event, { merge: false });
}

// ─── メイン処理 ─────────────────────────────────────────────────────────────

/**
 * フィードから新規エントリを処理し、保存件数を返す。
 */
async function processNewEntries(entries: FeedEntry[]): Promise<number> {
  let savedCount = 0;

  for (const entry of entries) {
    // 重複チェック
    const alreadyProcessed = await isAlreadyProcessed(entry.entryId);
    if (alreadyProcessed) {
      continue;
    }

    // --- 解除・取消電文の判定 ---
    // 解除電文はカテゴリ分類とは独立して処理する。
    // 解除電文でも災害カテゴリを取得して pendingDisasterEvents に保存し、
    // resolved=true フラグで resolveDisasterAlert をトリガーする。
    const resolved = isResolutionEntry(entry.title);

    // 対象イベント分類（解除電文はキーワードが混在するため別途判定）
    let category = classifyDisasterEvent(entry.title);

    if (category === null && resolved) {
      // 解除電文だが分類できない場合は "weather" をフォールバックとして使用する
      // （downstream の resolveDisasterAlert が全カテゴリの未解決アラートを解消するため問題なし）
      category = "weather";
    }

    if (category === null) {
      // 対象外のイベントは処理済みとしてマークして次回スキップ
      await markAsProcessed(entry.entryId, "weather");
      continue;
    }

    // Firestore に保存
    try {
      await savePendingDisasterEvent(entry, category, resolved);
      await markAsProcessed(entry.entryId, category);
      savedCount++;
      console.log(
        `[pollDisasterFeed] 新規イベント保存: category=${category}, resolved=${resolved}, title="${entry.title}", entryId=${entry.entryId}`
      );
    } catch (err) {
      console.error(
        `[pollDisasterFeed] イベント保存失敗 (entryId=${entry.entryId}):`,
        err
      );
    }
  }

  return savedCount;
}

// ─── Cloud Scheduler トリガー ────────────────────────────────────────────────

/**
 * pollDisasterFeed
 *
 * Cloud Scheduler によって5分ごとに起動される Cloud Function。
 * 気象庁防災情報 Atom フィードをポーリングし、新規の対象防災イベントを
 * Firestore の pendingDisasterEvents コレクションへ保存する。
 *
 * - 失敗時は指数バックオフでリトライ（最大5回）
 * - 30分以上接続失敗時は systemStatus/disasterFeedStatus に degraded:true を書き込む
 * - 接続回復後は degraded:false に戻す
 */
export const pollDisasterFeed = onSchedule("every 5 minutes", async () => {
  console.log("[pollDisasterFeed] フィードポーリング開始");

  const now = admin.firestore.Timestamp.now();
  const currentStatus = await getDisasterFeedStatus();

  // フィードを取得（指数バックオフ付き）
  const xmlText = await fetchFeedWithBackoff();

  if (xmlText === null) {
    // 取得失敗 — サービス低下状態を更新
    const degradedSince =
      currentStatus?.degraded === true && currentStatus.since != null
        ? currentStatus.since
        : now;

    const sinceMs = degradedSince.toMillis();
    const nowMs = now.toMillis();
    const failureDurationMs = nowMs - sinceMs;

    if (failureDurationMs >= DEGRADED_THRESHOLD_MS) {
      // 30分以上失敗している場合
      if (!currentStatus?.degraded) {
        console.warn(
          `[pollDisasterFeed] 30分以上フィード取得に失敗。` +
            `サービス低下状態を記録します (since=${new Date(sinceMs).toISOString()})`
        );
      }
      await updateDisasterFeedStatus(
        true,
        degradedSince,
        currentStatus?.lastSuccessAt ?? null
      );
    } else {
      // 30分未満の失敗 — since を記録しておくが degraded はまだ立てない
      await updateDisasterFeedStatus(
        false,
        degradedSince,
        currentStatus?.lastSuccessAt ?? null
      );
    }

    console.error("[pollDisasterFeed] フィード取得失敗。処理を終了します。");
    return;
  }

  // 接続成功 — 低下状態を解除
  if (currentStatus?.degraded === true) {
    console.log("[pollDisasterFeed] フィード接続が回復しました。degraded=false に更新します。");
  }
  await updateDisasterFeedStatus(false, null, now);

  // XML パース
  const entries = await parseFeed(xmlText);
  console.log(`[pollDisasterFeed] パース完了: ${entries.length} 件のエントリ`);

  if (entries.length === 0) {
    console.log("[pollDisasterFeed] 新規エントリなし。処理完了。");
    return;
  }

  // 新規エントリの処理・保存
  const savedCount = await processNewEntries(entries);
  console.log(
    `[pollDisasterFeed] 処理完了: ${savedCount} 件の新規イベントを pendingDisasterEvents に保存しました。`
  );
});
