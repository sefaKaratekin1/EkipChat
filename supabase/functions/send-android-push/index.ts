// Supabase Edge Function: send-android-push
// Sends high-priority Android FCM HTTP v1 and Web Push (RFC 8291/8292) notifications
// for messages, calls, social feed events, app updates, and moderator support tickets.
// Zero-Knowledge E2EE: Only sender/group metadata and generic type labels are sent.

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

interface VapidKeyConfig {
  publicKey: string;
  privateJwk: JsonWebKey;
  subject: string;
}

interface WebPushSubscriptionRow {
  endpoint: string;
  user_id: string;
  p256dh: string;
  auth: string;
}

interface WebhookPayload {
  type?: string;
  table?: string;
  schema?: string;
  record?: Record<string, unknown>;
}

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const PUSH_WEBHOOK_SECRET = Deno.env.get("PUSH_WEBHOOK_SECRET") ?? "";
const FIREBASE_SA_RAW = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON") ?? "";

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const ALLOWED_WEB_PUSH_SUFFIXES = [
  "push.apple.com",
  "fcm.googleapis.com",
  "android.googleapis.com",
  "push.services.mozilla.com",
  "notify.windows.com",
];

let cachedVapidConfig: VapidKeyConfig | null = null;

function jsonResponse(
  body: Record<string, unknown>,
  status = 200,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", ...extraHeaders },
  });
}

function constantTimeEqualBytes(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length === 0 || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

function stringToLatin1Bytes(str: string): Uint8Array | null {
  const bytes = new Uint8Array(str.length);
  for (let i = 0; i < str.length; i++) {
    const code = str.charCodeAt(i);
    if (code > 0xff) return null;
    bytes[i] = code;
  }
  return bytes;
}

function verifyWebhookSecret(provided: string, expected: string): boolean {
  const cleanProvided = provided.trim();
  const cleanExpected = expected.trim();
  if (!cleanProvided || !cleanExpected) return false;

  const enc = new TextEncoder();
  const expectedUtf8 = enc.encode(cleanExpected);
  if (constantTimeEqualBytes(enc.encode(cleanProvided), expectedUtf8)) {
    return true;
  }

  const providedLatin1 = stringToLatin1Bytes(cleanProvided);
  if (!providedLatin1) return false;

  if (constantTimeEqualBytes(providedLatin1, expectedUtf8)) {
    return true;
  }

  // Some proxies/pg_net encode UTF-8 bytes as Latin-1 and re-encode to UTF-8 (e.g. 64 -> 68 -> 76 bytes)
  let latin1Str = "";
  for (let i = 0; i < expectedUtf8.length; i++) {
    latin1Str += String.fromCharCode(expectedUtf8[i]);
  }
  const doubleUtf8 = enc.encode(latin1Str);
  return constantTimeEqualBytes(providedLatin1, doubleUtf8);
}

function base64UrlEncode(bytes: Uint8Array): string {
  let bin = "";
  for (let i = 0; i < bytes.length; i++) {
    bin += String.fromCharCode(bytes[i]);
  }
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64UrlDecode(input: string): Uint8Array {
  const clean = input.replace(/\s+/g, "").replace(/-/g, "+").replace(/_/g, "/");
  const pad = (4 - (clean.length % 4)) % 4;
  const b64 = clean + "=".repeat(pad);
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    out[i] = bin.charCodeAt(i);
  }
  return out;
}

function concatBytes(chunks: Uint8Array[]): Uint8Array {
  let total = 0;
  for (const c of chunks) total += c.length;
  const out = new Uint8Array(total);
  let offset = 0;
  for (const c of chunks) {
    out.set(c, offset);
    offset += c.length;
  }
  return out;
}

async function hmacSha256(keyBytes: Uint8Array, msgBytes: Uint8Array): Promise<Uint8Array> {
  const key = await crypto.subtle.importKey(
    "raw",
    keyBytes,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, msgBytes);
  return new Uint8Array(sig);
}

function isAllowedWebPushEndpoint(endpoint: string): boolean {
  try {
    const parsed = new URL(endpoint);
    if (parsed.protocol !== "https:") return false;
    const host = parsed.hostname.toLowerCase();
    return ALLOWED_WEB_PUSH_SUFFIXES.some(
      (suffix) => host === suffix || host.endsWith(`.${suffix}`),
    );
  } catch {
    return false;
  }
}

async function getOrCreateVapidKeys(): Promise<VapidKeyConfig> {
  if (cachedVapidConfig) return cachedVapidConfig;

  const existing = await supabaseRest<
    Array<{ public_key: string; private_jwk: JsonWebKey; subject?: string }>
  >("web_push_vapid_keys?select=public_key,private_jwk,subject&id=eq.default&limit=1");

  if (existing.length > 0 && existing[0].public_key && existing[0].private_jwk) {
    cachedVapidConfig = {
      publicKey: existing[0].public_key,
      privateJwk: existing[0].private_jwk,
      subject: existing[0].subject || "mailto:support@ekipchat.app",
    };
    return cachedVapidConfig;
  }

  const keyPair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  );
  const rawPub = new Uint8Array(await crypto.subtle.exportKey("raw", keyPair.publicKey));
  const privateJwk = (await crypto.subtle.exportKey("jwk", keyPair.privateKey)) as JsonWebKey;
  const publicKey = base64UrlEncode(rawPub);
  const subject = "mailto:support@ekipchat.app";

  await supabaseRest("web_push_vapid_keys", {
    method: "POST",
    headers: { Prefer: "resolution=ignore-duplicates,return=minimal" },
    body: JSON.stringify({
      id: "default",
      public_key: publicKey,
      private_jwk: privateJwk,
      subject,
    }),
  });

  const confirmed = await supabaseRest<
    Array<{ public_key: string; private_jwk: JsonWebKey; subject?: string }>
  >("web_push_vapid_keys?select=public_key,private_jwk,subject&id=eq.default&limit=1");

  const row = confirmed[0];
  if (!row || !row.public_key || !row.private_jwk) {
    throw new Error("Failed to load or initialize VAPID keys");
  }

  cachedVapidConfig = {
    publicKey: row.public_key,
    privateJwk: row.private_jwk,
    subject: row.subject || subject,
  };
  return cachedVapidConfig;
}

async function buildVapidAuthHeader(endpoint: string, vapid: VapidKeyConfig): Promise<string> {
  const origin = new URL(endpoint).origin;
  const exp = Math.floor(Date.now() / 1000) + 12 * 3600;
  const enc = new TextEncoder();
  const headerB64 = base64UrlEncode(enc.encode(JSON.stringify({ typ: "JWT", alg: "ES256" })));
  const claimB64 = base64UrlEncode(
    enc.encode(JSON.stringify({ aud: origin, exp, sub: vapid.subject })),
  );
  const signingInput = `${headerB64}.${claimB64}`;

  const signingKey = await crypto.subtle.importKey(
    "jwk",
    vapid.privateJwk,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const sig = new Uint8Array(
    await crypto.subtle.sign(
      { name: "ECDSA", hash: "SHA-256" },
      signingKey,
      enc.encode(signingInput),
    ),
  );
  const jwt = `${signingInput}.${base64UrlEncode(sig)}`;
  return `vapid t=${jwt}, k=${vapid.publicKey}`;
}

async function encryptWebPushAes128Gcm(
  plaintextBytes: Uint8Array,
  p256dhB64Url: string,
  authB64Url: string,
): Promise<Uint8Array> {
  const uaPubRaw = base64UrlDecode(p256dhB64Url);
  const authSecret = base64UrlDecode(authB64Url);
  if (uaPubRaw.length !== 65 || uaPubRaw[0] !== 0x04) {
    throw new Error("Invalid p256dh key length/format");
  }
  if (authSecret.length !== 16) {
    throw new Error("Invalid auth secret length");
  }

  const uaKey = await crypto.subtle.importKey(
    "raw",
    uaPubRaw,
    { name: "ECDH", namedCurve: "P-256" },
    false,
    [],
  );
  const asPair = await crypto.subtle.generateKey(
    { name: "ECDH", namedCurve: "P-256" },
    true,
    ["deriveBits"],
  );
  const asPubRaw = new Uint8Array(await crypto.subtle.exportKey("raw", asPair.publicKey));
  const sharedSecret = new Uint8Array(
    await crypto.subtle.deriveBits({ name: "ECDH", public: uaKey }, asPair.privateKey, 256),
  );

  const enc = new TextEncoder();
  const prkKey = await hmacSha256(authSecret, sharedSecret);
  const keyInfo = concatBytes([
    enc.encode("WebPush: info"),
    new Uint8Array([0x00]),
    uaPubRaw,
    asPubRaw,
    new Uint8Array([0x01]),
  ]);
  const ikm = await hmacSha256(prkKey, keyInfo);

  const salt = crypto.getRandomValues(new Uint8Array(16));
  const prk = await hmacSha256(salt, ikm);
  const cekInfo = concatBytes([
    enc.encode("Content-Encoding: aes128gcm"),
    new Uint8Array([0x00, 0x01]),
  ]);
  const nonceInfo = concatBytes([
    enc.encode("Content-Encoding: nonce"),
    new Uint8Array([0x00, 0x01]),
  ]);

  const cek = (await hmacSha256(prk, cekInfo)).slice(0, 16);
  const nonce = (await hmacSha256(prk, nonceInfo)).slice(0, 12);

  const padded = concatBytes([plaintextBytes, new Uint8Array([0x02])]);
  const aesKey = await crypto.subtle.importKey("raw", cek, { name: "AES-GCM" }, false, ["encrypt"]);
  const ciphertext = new Uint8Array(
    await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce, tagLength: 128 }, aesKey, padded),
  );

  const rsBytes = new Uint8Array([0x00, 0x00, 0x10, 0x00]); // 4096
  const header = concatBytes([
    salt,
    rsBytes,
    new Uint8Array([asPubRaw.length]),
    asPubRaw,
  ]);
  return concatBytes([header, ciphertext]);
}

async function dispatchWebPush(
  recipientIds: string[],
  payload: Record<string, unknown>,
  options: { ttlSeconds?: number } = {},
): Promise<{ sent: number; failed: number; pruned: number }> {
  const cleanIds = Array.from(new Set(recipientIds.filter((id) => Boolean(id))));
  if (cleanIds.length === 0) return { sent: 0, failed: 0, pruned: 0 };

  const subRows: WebPushSubscriptionRow[] = [];
  for (let i = 0; i < cleanIds.length; i += 100) {
    const batch = cleanIds.slice(i, i + 100);
    const inList = batch.map((id) => encodeURIComponent(id)).join(",");
    const rows = await supabaseRest<WebPushSubscriptionRow[]>(
      `web_push_subscriptions?select=endpoint,user_id,p256dh,auth&user_id=in.(${inList})`,
    );
    subRows.push(...rows);
  }
  if (subRows.length === 0) return { sent: 0, failed: 0, pruned: 0 };

  const uniqueByEndpoint = new Map<string, WebPushSubscriptionRow>();
  for (const row of subRows) {
    if (row.endpoint && !uniqueByEndpoint.has(row.endpoint)) {
      uniqueByEndpoint.set(row.endpoint, row);
    }
  }

  const vapid = await getOrCreateVapidKeys();
  const plaintext = new TextEncoder().encode(JSON.stringify(payload));
  const ttl = String(options.ttlSeconds ?? 86400);

  let sent = 0;
  let failed = 0;
  let pruned = 0;

  await Promise.all(
    Array.from(uniqueByEndpoint.values()).map(async (sub) => {
      if (!isAllowedWebPushEndpoint(sub.endpoint)) {
        failed++;
        return;
      }
      try {
        const authHeader = await buildVapidAuthHeader(sub.endpoint, vapid);
        const encryptedBody = await encryptWebPushAes128Gcm(plaintext, sub.p256dh, sub.auth);
        const res = await fetch(sub.endpoint, {
          method: "POST",
          headers: {
            Authorization: authHeader,
            "Content-Type": "application/octet-stream",
            "Content-Encoding": "aes128gcm",
            TTL: ttl,
            Urgency: "high",
          },
          body: encryptedBody,
        });

        if (res.ok || res.status === 201) {
          sent++;
          return;
        }

        failed++;
        const errText = await res.text().catch(() => "");
        console.error("Web Push failed", res.status, errText);
        if (res.status === 404 || res.status === 410) {
          try {
            await supabaseRest(
              `web_push_subscriptions?endpoint=eq.${encodeURIComponent(sub.endpoint)}`,
              { method: "DELETE" },
            );
            pruned++;
          } catch {
            // Ignore prune error
          }
        }
      } catch (e) {
        failed++;
        console.error("Web Push dispatch error", e);
      }
    }),
  );

  return { sent, failed, pruned };
}

function ticketCategoryBadge(rawCategory: unknown): string {
  switch (String(rawCategory ?? "").trim().toLowerCase()) {
    case "web_account":
      return "[Web Hesap Oluşturma]";
    case "password_reset":
      return "[Şifre Sıfırlama]";
    case "connection":
      return "[Bağlantı]";
    case "account_access":
      return "[Hesap & Giriş]";
    case "bug_report":
      return "[Hata Bildirimi]";
    case "call_media":
      return "[Arama & Medya]";
    default:
      return "[Diğer]";
  }
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const cleaned = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  const bin = atob(cleaned);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    bytes[i] = bin.charCodeAt(i);
  }
  return bytes.buffer;
}

async function getFcmAccessToken(sa: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const enc = new TextEncoder();
  const header = base64UrlEncode(enc.encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const claim = base64UrlEncode(
    enc.encode(
      JSON.stringify({
        iss: sa.client_email,
        scope: "https://www.googleapis.com/auth/firebase.messaging",
        aud: "https://oauth2.googleapis.com/token",
        iat: now,
        exp: now + 3600,
      }),
    ),
  );
  const signingInput = `${header}.${claim}`;

  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(sa.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = new Uint8Array(
    await crypto.subtle.sign("RSASSA-PKCS1-v1_5", cryptoKey, enc.encode(signingInput)),
  );
  const jwt = `${signingInput}.${base64UrlEncode(sig)}`;

  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });
  if (!res.ok) {
    throw new Error(`Google OAuth token exchange failed (${res.status}): ${await res.text()}`);
  }
  const data = (await res.json()) as { access_token?: string };
  if (!data.access_token) {
    throw new Error("Google OAuth response missing access_token");
  }
  return data.access_token;
}

async function supabaseRest<T>(path: string, init: RequestInit = {}): Promise<T> {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: SUPABASE_SERVICE_ROLE_KEY,
      Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
      "Content-Type": "application/json",
      ...(init.headers ?? {}),
    },
  });
  if (!res.ok) {
    throw new Error(`Supabase REST failed (${res.status}): ${await res.text()}`);
  }
  if (res.status === 204) return undefined as T;
  const text = await res.text();
  return text ? (JSON.parse(text) as T) : (undefined as T);
}

function messageTypeLabel(msgType: string): string {
  switch (msgType) {
    case "image":
      return "Fotoğraf gönderdi";
    case "audio":
      return "Sesli mesaj gönderdi";
    case "file":
      return "Dosya gönderdi";
    default:
      return "Yeni mesaj";
  }
}

async function resolveDisplayName(userId: string): Promise<string> {
  const rows = await supabaseRest<Array<{ display_name?: string; username?: string }>>(
    `profiles?select=display_name,username&id=eq.${encodeURIComponent(userId)}&limit=1`,
  );
  const row = rows[0];
  if (!row) return "EkipChat";
  const display = (row.display_name ?? "").trim();
  if (display) return display;
  const username = (row.username ?? "").trim();
  return username ? `@${username}` : "EkipChat";
}

function formatSocialSnippet(rawBody: unknown, maxLen = 80): string {
  const collapsed = String(rawBody ?? "").replace(/\s+/g, " ").trim();
  if (!collapsed) return "";
  if (collapsed.length <= maxLen) return collapsed;
  return `${collapsed.slice(0, maxLen - 1).trimEnd()}…`;
}

async function sendSocialPush(
  sa: ServiceAccount,
  recipientIds: string[],
  params: {
    type: string;
    title: string;
    body: string;
    postId?: string;
    commentId?: string;
    tag: string;
  },
): Promise<{ sent: number; failed: number; pruned: number }> {
  const cleanIds = Array.from(new Set(recipientIds.filter((id) => Boolean(id))));
  if (cleanIds.length === 0) return { sent: 0, failed: 0, pruned: 0 };

  const tokenRows: Array<{ user_id: string; token: string }> = [];
  for (let i = 0; i < cleanIds.length; i += 100) {
    const batch = cleanIds.slice(i, i + 100);
    const inList = batch.map((id) => encodeURIComponent(id)).join(",");
    const rows = await supabaseRest<Array<{ user_id: string; token: string }>>(
      `user_push_tokens?select=user_id,token&platform=eq.android&user_id=in.(${inList})`,
    );
    tokenRows.push(...rows);
  }

  const dataPayload: Record<string, string> = {
    type: params.type,
    title: params.title,
    body: params.body,
  };
  if (params.postId) dataPayload.post_id = params.postId;
  if (params.commentId) dataPayload.comment_id = params.commentId;

  const [fcmRes, webRes] = await Promise.all([
    tokenRows.length > 0
      ? dispatchFcm(sa, tokenRows, dataPayload, {
          visibleNotification: {
            title: params.title,
            body: params.body,
            channelId: "ekipchat_messages",
            priority: "PRIORITY_HIGH",
            tag: params.tag,
          },
        })
      : Promise.resolve({ sent: 0, failed: 0, pruned: 0, deliveredUserIds: [] }),
    dispatchWebPush(cleanIds, {
      ...dataPayload,
      tag: params.tag,
    }),
  ]);

  return {
    sent: fcmRes.sent + webRes.sent,
    failed: fcmRes.failed + webRes.failed,
    pruned: fcmRes.pruned + webRes.pruned,
  };
}

async function isDmBlockedBetween(userA: string, userB: string): Promise<boolean> {
  const a = encodeURIComponent(userA);
  const b = encodeURIComponent(userB);
  const rows = await supabaseRest<Array<{ blocker_id: string }>>(
    `user_blocks?select=blocker_id&or=(and(blocker_id.eq.${a},blocked_id.eq.${b}),and(blocker_id.eq.${b},blocked_id.eq.${a}))&limit=1`,
  );
  return rows.length > 0;
}

async function resolveBlockedCounterparts(userId: string): Promise<Set<string>> {
  const enc = encodeURIComponent(userId);
  const rows = await supabaseRest<Array<{ blocker_id: string; blocked_id: string }>>(
    `user_blocks?select=blocker_id,blocked_id&or=(blocker_id.eq.${enc},blocked_id.eq.${enc})`,
  );
  const blocked = new Set<string>();
  for (const r of rows) {
    if (r.blocker_id && r.blocker_id !== userId) blocked.add(r.blocker_id);
    if (r.blocked_id && r.blocked_id !== userId) blocked.add(r.blocked_id);
  }
  return blocked;
}

async function filterAllowedRecipients(
  convId: string,
  isGroup: boolean,
  actorId: string,
  memberIds: string[],
): Promise<string[]> {
  const candidates = memberIds.filter((id) => id && id !== actorId);
  if (candidates.length === 0) return [];

  if (!isGroup) {
    const peerId = candidates[0];
    if (await isDmBlockedBetween(actorId, peerId)) {
      return [];
    }
    return [peerId];
  }

  const nowIso = encodeURIComponent(new Date().toISOString());
  const modRows = await supabaseRest<Array<{ user_id: string }>>(
    `group_moderation_states?select=user_id&conversation_id=eq.${encodeURIComponent(convId)}&banned_until=gt.${nowIso}`,
  );
  const bannedIds = new Set(modRows.map((r) => r.user_id));
  return candidates.filter((id) => !bannedIds.has(id));
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }

  if (req.method === "GET") {
    if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
      return jsonResponse({ error: "Required server secrets are missing" }, 500, CORS_HEADERS);
    }
    try {
      const vapid = await getOrCreateVapidKeys();
      return jsonResponse({ publicKey: vapid.publicKey }, 200, CORS_HEADERS);
    } catch (e) {
      return jsonResponse({ error: String(e) }, 500, CORS_HEADERS);
    }
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  if (!PUSH_WEBHOOK_SECRET) {
    return jsonResponse({ error: "PUSH_WEBHOOK_SECRET is not configured" }, 500);
  }
  const providedSecret = req.headers.get("x-webhook-secret") ?? "";
  if (!verifyWebhookSecret(providedSecret, PUSH_WEBHOOK_SECRET)) {
    console.warn("Webhook auth mismatch", {
      providedLen: providedSecret.trim().length,
      expectedLen: PUSH_WEBHOOK_SECRET.trim().length,
    });
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY || !FIREBASE_SA_RAW) {
    return jsonResponse({ error: "Required server secrets are missing" }, 500);
  }

  let payload: WebhookPayload;
  try {
    payload = (await req.json()) as WebhookPayload;
  } catch {
    return jsonResponse({ error: "Invalid JSON payload" }, 400);
  }

  const isSupportedEvent =
    (payload.type === "INSERT" && payload.table === "messages") ||
    ((payload.type === "INSERT" || payload.type === "UPDATE") && payload.table === "call_logs") ||
    (payload.type === "INSERT" && payload.table === "app_releases") ||
    (payload.type === "INSERT" && payload.table === "support_tickets") ||
    (payload.type === "INSERT" && payload.table === "feed_posts") ||
    (payload.type === "INSERT" && payload.table === "feed_likes") ||
    (payload.type === "INSERT" && payload.table === "feed_comments") ||
    (payload.type === "INSERT" && payload.table === "feed_comment_likes") ||
    (payload.type === "INSERT" && payload.table === "user_notifications");
  if (!isSupportedEvent || payload.schema !== "public" || !payload.record) {
    return jsonResponse({ ignored: true });
  }

  const record = payload.record;

  if (payload.table === "app_releases") {
    const relPlatform = String(record.platform ?? "").trim().toLowerCase();
    if (relPlatform !== "android" && relPlatform !== "all") {
      return jsonResponse({ ignored: true });
    }

    const latestVersion = String(record.latest_version ?? "").trim();
    const title = "Yeni güncelleme geldi";
    const body = latestVersion
      ? `EkipChat v${latestVersion} yayınlandı! Yenilikleri görmek ve güncellemek için dokunun.`
      : "Yeni bir EkipChat güncellemesi yayınlandı!";

    const tokenRows = await supabaseRest<Array<{ user_id: string; token: string }>>(
      "user_push_tokens?select=user_id,token&platform=eq.android",
    );
    if (tokenRows.length === 0) return jsonResponse({ sent: 0 });

    const result = await dispatchFcm(
      JSON.parse(FIREBASE_SA_RAW) as ServiceAccount,
      tokenRows,
      {
        type: "app_update",
        latest_version: latestVersion,
        title,
        body,
      },
      {
        visibleNotification: {
          title,
          body,
          channelId: "ekipchat_messages",
          priority: "PRIORITY_HIGH",
          tag: `update:${latestVersion || "latest"}`,
        },
      },
    );

    return jsonResponse({
      sent: result.sent,
      failed: result.failed,
      pruned: result.pruned,
    });
  }

  if (payload.table === "support_tickets") {
    const ticketCode = String(record.ticket_code ?? "").trim();
    const subject = formatSocialSnippet(record.subject, 100) || "Yeni destek talebi";
    const status = String(record.status ?? "open").trim().toLowerCase();
    if (!ticketCode || (status && status !== "open")) {
      return jsonResponse({ ignored: true });
    }

    const prefix = ticketCategoryBadge(record.category);
    const modRows = await supabaseRest<Array<{ id: string }>>(
      "profiles?select=id&is_moderator=eq.true",
    );
    const modIds = modRows.map((r) => r.id).filter((id) => Boolean(id));
    if (modIds.length === 0) return jsonResponse({ sent: 0 });

    const sa = JSON.parse(FIREBASE_SA_RAW) as ServiceAccount;
    const res = await sendSocialPush(sa, modIds, {
      type: "mod_ticket",
      title: "İlgilenmeniz gereken bir ticket var",
      body: `${prefix} ${ticketCode} · ${subject}`,
      tag: `mod-ticket:${ticketCode}`,
    });
    return jsonResponse(res);
  }

  if (payload.table === "user_notifications") {
    const notifId = String(record.id ?? "").trim();
    const recipientId = String(record.recipient_id ?? "").trim();
    const body = String(record.body ?? "").trim();
    const title = String(record.title ?? "EkipChat").trim() || "EkipChat";
    const notifType = String(record.notif_type ?? "user_notification").trim();
    const postId = String(record.post_id ?? "").trim();
    if (!notifId || !recipientId || !body) {
      return jsonResponse({ ignored: true });
    }
    const sa = JSON.parse(FIREBASE_SA_RAW) as ServiceAccount;
    const res = await sendSocialPush(sa, [recipientId], {
      type: notifType,
      title,
      body,
      postId: postId || undefined,
      tag: `user_notif:${notifId}`,
    });
    return jsonResponse(res);
  }

  if (payload.table === "feed_posts") {
    const postId = String(record.id ?? "").trim();
    const authorId = String(record.author_id ?? "").trim();
    const visibility = String(record.visibility ?? "public").trim();
    if (!postId || !authorId) return jsonResponse({ ignored: true });

    const actorName = await resolveDisplayName(authorId);
    const blockedSet = await resolveBlockedCounterparts(authorId);
    const sa = JSON.parse(FIREBASE_SA_RAW) as ServiceAccount;
    const alreadyNotified = new Set<string>();
    let totalSent = 0;
    let totalFailed = 0;
    let totalPruned = 0;

    // 1. Mentions inside the post ("xxx Akışta sizden bahsetti")
    const mentionIds = Array.isArray(record.mentioned_user_ids)
      ? record.mentioned_user_ids
          .map((id) => String(id).trim())
          .filter((id) => Boolean(id) && id !== authorId && !blockedSet.has(id))
      : [];
    if (mentionIds.length > 0) {
      const mRes = await sendSocialPush(sa, mentionIds, {
        type: "feed_mention",
        title: "EkipChat",
        body: `${actorName} Akışta sizden bahsetti`,
        postId,
        tag: `feed_mention:${postId}`,
      });
      totalSent += mRes.sent;
      totalFailed += mRes.failed;
      totalPruned += mRes.pruned;
      for (const uid of mentionIds) alreadyNotified.add(uid);
    }

    // 2. Quoted / reposted post ("xxx postunuzu yeniden paylaştı")
    const quotedPostId = String(record.quoted_post_id ?? "").trim();
    if (quotedPostId) {
      const quotedRows = await supabaseRest<Array<{ author_id: string }>>(
        `feed_posts?select=author_id&id=eq.${encodeURIComponent(quotedPostId)}&limit=1`,
      );
      const quotedAuthorId = String(quotedRows[0]?.author_id ?? "").trim();
      if (
        quotedAuthorId &&
        quotedAuthorId !== authorId &&
        !blockedSet.has(quotedAuthorId) &&
        !alreadyNotified.has(quotedAuthorId)
      ) {
        const qRes = await sendSocialPush(sa, [quotedAuthorId], {
          type: "feed_repost",
          title: "EkipChat",
          body: `${actorName} postunuzu yeniden paylaştı`,
          postId,
          tag: `feed_repost:${postId}`,
        });
        totalSent += qRes.sent;
        totalFailed += qRes.failed;
        totalPruned += qRes.pruned;
        alreadyNotified.add(quotedAuthorId);
      }
    }

    // 3. Followers / Close Friends new-post notification
    const encAuthor = encodeURIComponent(authorId);
    let rawRecipients: string[] = [];
    let notifType = "";
    let bodySuffix = "";

    if (visibility === "close_friends") {
      const cfRows = await supabaseRest<Array<{ friend_id: string }>>(
        `close_friends?select=friend_id&owner_id=eq.${encAuthor}`,
      );
      rawRecipients = cfRows.map((r) => r.friend_id);
      notifType = "feed_close_friends_post";
      bodySuffix = "bir yakın arkadaşlar gönderisi paylaştı";
    } else if (visibility === "public" || visibility === "followers") {
      const followRows = await supabaseRest<Array<{ follower_id: string }>>(
        `user_follows?select=follower_id&following_id=eq.${encAuthor}`,
      );
      rawRecipients = followRows.map((r) => r.follower_id);
      notifType = "feed_post";
      bodySuffix = "yeni bir gönderi paylaştı";
    } else {
      return jsonResponse({
        sent: totalSent,
        failed: totalFailed,
        pruned: totalPruned,
      });
    }

    const recipientIds = rawRecipients.filter(
      (id) =>
        Boolean(id) &&
        id !== authorId &&
        !blockedSet.has(id) &&
        !alreadyNotified.has(id),
    );
    if (recipientIds.length > 0) {
      const res = await sendSocialPush(sa, recipientIds, {
        type: notifType,
        title: "EkipChat",
        body: `${actorName} ${bodySuffix}`,
        postId,
        tag: `feed_post:${postId}`,
      });
      totalSent += res.sent;
      totalFailed += res.failed;
      totalPruned += res.pruned;
    }

    return jsonResponse({
      sent: totalSent,
      failed: totalFailed,
      pruned: totalPruned,
    });
  }

  if (payload.table === "feed_likes") {
    const postId = String(record.post_id ?? "").trim();
    const likerId = String(record.user_id ?? "").trim();
    if (!postId || !likerId) return jsonResponse({ ignored: true });

    const posts = await supabaseRest<Array<{ id: string; author_id: string }>>(
      `feed_posts?select=id,author_id&id=eq.${encodeURIComponent(postId)}&limit=1`,
    );
    const post = posts[0];
    if (!post || !post.author_id || post.author_id === likerId) {
      return jsonResponse({ ignored: true });
    }
    if (await isDmBlockedBetween(likerId, post.author_id)) {
      return jsonResponse({ ignored: true });
    }

    const actorName = await resolveDisplayName(likerId);
    const sa = JSON.parse(FIREBASE_SA_RAW) as ServiceAccount;
    const res = await sendSocialPush(sa, [post.author_id], {
      type: "feed_like",
      title: "EkipChat",
      body: `${actorName} gönderinizi beğendi`,
      postId,
      tag: `feed_like:${postId}`,
    });
    return jsonResponse(res);
  }

  if (payload.table === "feed_comment_likes") {
    const commentId = String(record.comment_id ?? "").trim();
    const likerId = String(record.user_id ?? "").trim();
    if (!commentId || !likerId) return jsonResponse({ ignored: true });

    const comments = await supabaseRest<
      Array<{ id: string; post_id: string; author_id: string }>
    >(
      `feed_comments?select=id,post_id,author_id&id=eq.${encodeURIComponent(commentId)}&limit=1`,
    );
    const comment = comments[0];
    if (!comment || !comment.author_id || comment.author_id === likerId) {
      return jsonResponse({ ignored: true });
    }
    if (await isDmBlockedBetween(likerId, comment.author_id)) {
      return jsonResponse({ ignored: true });
    }

    const actorName = await resolveDisplayName(likerId);
    const sa = JSON.parse(FIREBASE_SA_RAW) as ServiceAccount;
    const res = await sendSocialPush(sa, [comment.author_id], {
      type: "feed_comment_like",
      title: "EkipChat",
      body: `${actorName} yorumunuzu beğendi`,
      postId: comment.post_id,
      commentId,
      tag: `feed_clike:${commentId}`,
    });
    return jsonResponse(res);
  }

  if (payload.table === "feed_comments") {
    const commentId = String(record.id ?? "").trim();
    const postId = String(record.post_id ?? "").trim();
    const commentAuthorId = String(record.author_id ?? "").trim();
    const parentCommentId = String(record.parent_comment_id ?? "").trim();
    if (!commentId || !postId || !commentAuthorId) {
      return jsonResponse({ ignored: true });
    }

    const posts = await supabaseRest<Array<{ id: string; author_id: string }>>(
      `feed_posts?select=id,author_id&id=eq.${encodeURIComponent(postId)}&limit=1`,
    );
    const post = posts[0];
    const snippet = formatSocialSnippet(record.body);
    const actorName = await resolveDisplayName(commentAuthorId);
    const sa = JSON.parse(FIREBASE_SA_RAW) as ServiceAccount;

    let parentAuthorId = "";
    let totalSent = 0;
    let totalFailed = 0;
    let totalPruned = 0;

    if (parentCommentId) {
      const parents = await supabaseRest<Array<{ id: string; author_id: string }>>(
        `feed_comments?select=id,author_id&id=eq.${encodeURIComponent(parentCommentId)}&limit=1`,
      );
      parentAuthorId = String(parents[0]?.author_id ?? "").trim();
      if (
        parentAuthorId &&
        parentAuthorId !== commentAuthorId &&
        !(await isDmBlockedBetween(commentAuthorId, parentAuthorId))
      ) {
        const replyBody = snippet
          ? `${actorName} yorumunuza yanıt verdi: ${snippet}`
          : `${actorName} yorumunuza yanıt verdi`;
        const replyRes = await sendSocialPush(sa, [parentAuthorId], {
          type: "feed_reply",
          title: "EkipChat",
          body: replyBody,
          postId,
          commentId,
          tag: `feed_reply:${commentId}`,
        });
        totalSent += replyRes.sent;
        totalFailed += replyRes.failed;
        totalPruned += replyRes.pruned;
      }
    }

    if (
      post &&
      post.author_id &&
      post.author_id !== commentAuthorId &&
      post.author_id !== parentAuthorId &&
      !(await isDmBlockedBetween(commentAuthorId, post.author_id))
    ) {
      const commentBody = snippet
        ? `${actorName} gönderinize yorum yaptı: ${snippet}`
        : `${actorName} gönderinize yorum yaptı`;
      const commentRes = await sendSocialPush(sa, [post.author_id], {
        type: "feed_comment",
        title: "EkipChat",
        body: commentBody,
        postId,
        commentId,
        tag: `feed_comment:${commentId}`,
      });
      totalSent += commentRes.sent;
      totalFailed += commentRes.failed;
      totalPruned += commentRes.pruned;
    }

    return jsonResponse({
      sent: totalSent,
      failed: totalFailed,
      pruned: totalPruned,
    });
  }

  let convId = "";
  let actorId = "";
  let data: Record<string, string> | null = null;
  let ttl: string | undefined;

  if (payload.table === "messages") {
    const msgType = String(record.message_type ?? "text");
    if (record.is_deleted === true || msgType === "system" || msgType === "call") {
      return jsonResponse({ ignored: true });
    }
    convId = String(record.conversation_id ?? "");
    actorId = String(record.sender_id ?? "");
    if (!convId || !actorId) return jsonResponse({ ignored: true });

    const convs = await supabaseRest<Array<{ id: string; is_group: boolean; title?: string }>>(
      `conversations?select=id,is_group,title&id=eq.${encodeURIComponent(convId)}&limit=1`,
    );
    const conv = convs[0];
    if (!conv) return jsonResponse({ ignored: true });

    const members = await supabaseRest<Array<{ user_id: string; muted_until?: string | null }>>(
      `conversation_members?select=user_id,muted_until&conversation_id=eq.${encodeURIComponent(convId)}`,
    );
    const recipients = await filterAllowedRecipients(
      convId,
      conv.is_group,
      actorId,
      members.map((m) => m.user_id),
    );
    if (recipients.length === 0) return jsonResponse({ sent: 0 });

    const mentionedIds = new Set<string>(
      Array.isArray(record.mentioned_user_ids)
        ? record.mentioned_user_ids.map((id) => String(id))
        : [],
    );
    const nowMs = Date.now();
    const mutedUntilByUser = new Map<string, number>();
    for (const m of members) {
      if (m.muted_until) {
        const ms = Date.parse(m.muted_until);
        if (Number.isFinite(ms)) mutedUntilByUser.set(m.user_id, ms);
      }
    }

    const mentionedRecipients = recipients.filter((uid) => mentionedIds.has(uid));
    const normalRecipients = recipients.filter((uid) => {
      if (mentionedIds.has(uid)) return false;
      const mutedUntilMs = mutedUntilByUser.get(uid) ?? 0;
      return mutedUntilMs <= nowMs;
    });

    if (mentionedRecipients.length === 0 && normalRecipients.length === 0) {
      return jsonResponse({ sent: 0, skipped_muted: recipients.length });
    }

    const senderName = await resolveDisplayName(actorId);
    const label = messageTypeLabel(msgType);
    const convTitle = (conv.title ?? "").trim() || "Grup Sohbeti";
    const normalTitle = conv.is_group ? convTitle : senderName;
    const normalBody = conv.is_group ? `${senderName}: ${label}` : label;
    const mentionTitle = conv.is_group ? convTitle : senderName;
    const mentionBody = conv.is_group
      ? `${senderName} seni ${convTitle} grubunda etiketledi`
      : `${senderName} senden bahsetti`;

    const allRecipients = [...mentionedRecipients, ...normalRecipients];
    const inList = allRecipients.map((id) => encodeURIComponent(id)).join(",");
    const tokenRows = await supabaseRest<Array<{ user_id: string; token: string }>>(
      `user_push_tokens?select=user_id,token&platform=eq.android&user_id=in.(${inList})`,
    );

    const sa = JSON.parse(FIREBASE_SA_RAW) as ServiceAccount;
    const mentionSet = new Set(mentionedRecipients);
    const mentionTokens = tokenRows.filter((r) => mentionSet.has(r.user_id));
    const normalTokens = tokenRows.filter((r) => !mentionSet.has(r.user_id));

    let sent = 0;
    let failed = 0;
    let pruned = 0;
    const deliveredSet = new Set<string>();

    if (normalTokens.length > 0) {
      const normalData = {
        type: "message",
        title: normalTitle,
        body: normalBody,
        conversation_id: convId,
      };
      const resNormal = await dispatchFcm(sa, normalTokens, normalData, {
        ttl,
        visibleNotification: {
          title: normalTitle,
          body: normalBody,
          channelId: "ekipchat_messages",
          priority: "PRIORITY_HIGH",
          tag: `msg:${convId}`,
        },
      });
      sent += resNormal.sent;
      failed += resNormal.failed;
      pruned += resNormal.pruned;
      for (const uid of resNormal.deliveredUserIds) deliveredSet.add(uid);
    }

    if (mentionTokens.length > 0) {
      const mentionData = {
        type: "message",
        is_mention: "true",
        title: mentionTitle,
        body: mentionBody,
        conversation_id: convId,
      };
      const resMention = await dispatchFcm(sa, mentionTokens, mentionData, {
        ttl,
        visibleNotification: {
          title: mentionTitle,
          body: mentionBody,
          channelId: "ekipchat_messages",
          priority: "PRIORITY_HIGH",
          tag: `mention:${convId}`,
        },
      });
      sent += resMention.sent;
      failed += resMention.failed;
      pruned += resMention.pruned;
      for (const uid of resMention.deliveredUserIds) deliveredSet.add(uid);
    }

    if (normalRecipients.length > 0) {
      const webNormal = await dispatchWebPush(normalRecipients, {
        type: "message",
        title: normalTitle,
        body: normalBody,
        conversation_id: convId,
        tag: `msg:${convId}`,
      });
      sent += webNormal.sent;
      failed += webNormal.failed;
      pruned += webNormal.pruned;
    }

    if (mentionedRecipients.length > 0) {
      const webMention = await dispatchWebPush(mentionedRecipients, {
        type: "message",
        is_mention: "true",
        title: mentionTitle,
        body: mentionBody,
        conversation_id: convId,
        tag: `mention:${convId}`,
      });
      sent += webMention.sent;
      failed += webMention.failed;
      pruned += webMention.pruned;
    }

    const deliveredUserIds = Array.from(deliveredSet);
    if (deliveredUserIds.length > 0) {
      try {
        const msgMs = Date.parse(String(record.created_at ?? ""));
        const deliveredIso = new Date(
          Math.max(Date.now(), Number.isFinite(msgMs) ? msgMs + 1 : 0),
        ).toISOString();
        const deliveredList = deliveredUserIds
          .map((id) => encodeURIComponent(id))
          .join(",");
        await supabaseRest(
          `conversation_members?conversation_id=eq.${encodeURIComponent(convId)}&user_id=in.(${deliveredList})&or=(last_delivered_at.is.null,last_delivered_at.lt.${encodeURIComponent(deliveredIso)})`,
          {
            method: "PATCH",
            body: JSON.stringify({ last_delivered_at: deliveredIso }),
          },
        );
      } catch (e) {
        console.error("Failed to update last_delivered_at after FCM push", e);
      }
    }

    return jsonResponse({
      sent,
      failed,
      pruned,
      delivered: deliveredUserIds.length,
    });
  }

  if (payload.table === "call_logs") {
    const status = String(record.status ?? "");
    const isRinging = payload.type === "INSERT" && status === "ringing";
    const isCancel =
      payload.type === "UPDATE" &&
      (status === "ended" || status === "missed" || status === "declined");
    if (!isRinging && !isCancel) {
      return jsonResponse({ ignored: true });
    }

    convId = String(record.conversation_id ?? "");
    actorId = String(record.initiator_id ?? "");
    const callId = String(record.id ?? "");
    if (!convId || !actorId || !callId) return jsonResponse({ ignored: true });

    const convs = await supabaseRest<Array<{ id: string; is_group: boolean; title?: string }>>(
      `conversations?select=id,is_group,title&id=eq.${encodeURIComponent(convId)}&limit=1`,
    );
    const conv = convs[0];
    if (!conv) return jsonResponse({ ignored: true });

    const members = await supabaseRest<Array<{ user_id: string }>>(
      `conversation_members?select=user_id&conversation_id=eq.${encodeURIComponent(convId)}`,
    );
    const recipients = await filterAllowedRecipients(
      convId,
      conv.is_group,
      actorId,
      members.map((m) => m.user_id),
    );
    if (recipients.length === 0) return jsonResponse({ sent: 0 });

    let visibleNotification: VisibleNotificationConfig | undefined;

    if (isCancel) {
      ttl = "30s";
      data = {
        type: "call_cancel",
        call_id: callId,
        conversation_id: convId,
      };
    } else {
      const callerName = await resolveDisplayName(actorId);
      const title = conv.is_group ? ((conv.title ?? "").trim() || "Grup Araması") : callerName;
      const isVideo = record.is_video === true;
      const body = isVideo ? "Gelen görüntülü arama..." : "Gelen sesli arama...";
      ttl = "60s";
      data = {
        type: "call",
        title,
        body,
        conversation_id: convId,
        call_id: callId,
      };
      visibleNotification = {
        title,
        body,
        channelId: "ekipchat_calls_ring_v2",
        priority: "PRIORITY_MAX",
        tag: `call:${callId}`,
      };
    }

    const inList = recipients.map((id) => encodeURIComponent(id)).join(",");
    const tokenRows = await supabaseRest<Array<{ user_id: string; token: string }>>(
      `user_push_tokens?select=user_id,token&platform=eq.android&user_id=in.(${inList})`,
    );

    const [result, webResult] = await Promise.all([
      tokenRows.length > 0
        ? dispatchFcm(
            JSON.parse(FIREBASE_SA_RAW) as ServiceAccount,
            tokenRows,
            data,
            { ttl, visibleNotification },
          )
        : Promise.resolve({ sent: 0, failed: 0, pruned: 0, deliveredUserIds: [] }),
      isRinging
        ? dispatchWebPush(
            recipients,
            {
              ...data,
              tag: `call:${callId}`,
            },
            { ttlSeconds: 60 },
          )
        : Promise.resolve({ sent: 0, failed: 0, pruned: 0 }),
    ]);

    return jsonResponse({
      sent: result.sent + webResult.sent,
      failed: result.failed + webResult.failed,
      pruned: result.pruned + webResult.pruned,
    });
  }

  return jsonResponse({ ignored: true });
});

interface VisibleNotificationConfig {
  title: string;
  body: string;
  channelId: string;
  priority: "PRIORITY_HIGH" | "PRIORITY_MAX";
  tag: string;
}

async function dispatchFcm(
  sa: ServiceAccount,
  tokenRows: Array<{ user_id: string; token: string }>,
  data: Record<string, string>,
  options: { ttl?: string; visibleNotification?: VisibleNotificationConfig } = {},
): Promise<{
  sent: number;
  failed: number;
  pruned: number;
  deliveredUserIds: string[];
}> {
  const uniqueByToken = new Map<string, string>();
  for (const row of tokenRows) {
    if (row.token && !uniqueByToken.has(row.token)) {
      uniqueByToken.set(row.token, row.user_id);
    }
  }
  const accessToken = await getFcmAccessToken(sa);
  const endpoint = `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;

  let sent = 0;
  let failed = 0;
  let pruned = 0;
  const deliveredUserIds = new Set<string>();

  await Promise.all(
    Array.from(uniqueByToken.entries()).map(async ([token, userId]) => {
      const androidConfig: Record<string, unknown> = { priority: "HIGH" };
      if (options.ttl) androidConfig.ttl = options.ttl;
      if (options.visibleNotification) {
        androidConfig.notification = {
          channel_id: options.visibleNotification.channelId,
          sound: "default",
          visibility: "PUBLIC",
          notification_priority: options.visibleNotification.priority,
          tag: options.visibleNotification.tag,
        };
      }

      const messagePayload: Record<string, unknown> = {
        token,
        android: androidConfig,
        data,
      };
      if (options.visibleNotification) {
        messagePayload.notification = {
          title: options.visibleNotification.title,
          body: options.visibleNotification.body,
        };
      }

      const res = await fetch(endpoint, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ message: messagePayload }),
      });

      if (res.ok) {
        sent++;
        if (userId) deliveredUserIds.add(userId);
        return;
      }

      failed++;
      const errText = await res.text();
      console.error("FCM send failed", res.status, errText);
      if (
        res.status === 404 ||
        errText.includes("UNREGISTERED") ||
        errText.includes("not a valid FCM registration token")
      ) {
        try {
          await supabaseRest(
            `user_push_tokens?token=eq.${encodeURIComponent(token)}`,
            { method: "DELETE" },
          );
          pruned++;
        } catch {
          // Ignore prune error
        }
      }
    }),
  );

  return {
    sent,
    failed,
    pruned,
    deliveredUserIds: Array.from(deliveredUserIds),
  };
}
