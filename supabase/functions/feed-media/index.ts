// Supabase Edge Function: feed-media
// Stores and serves AES-256-GCM encrypted Feed photos exclusively via 1 TB Google Drive OAuth v3.
// Zero feed photos are ever stored inside Supabase Storage.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? "";

const GOOGLE_DRIVE_CLIENT_ID = (Deno.env.get("GOOGLE_DRIVE_CLIENT_ID") ?? "").trim();
const GOOGLE_DRIVE_CLIENT_SECRET = (Deno.env.get("GOOGLE_DRIVE_CLIENT_SECRET") ?? "").trim();
const GOOGLE_DRIVE_REFRESH_TOKEN = (Deno.env.get("GOOGLE_DRIVE_REFRESH_TOKEN") ?? "").trim();
const GOOGLE_DRIVE_FOLDER_ID = (Deno.env.get("GOOGLE_DRIVE_FOLDER_ID") ?? "").trim();

const MAX_ENCRYPTED_BYTES = 26 * 1024 * 1024;
const MIN_ENCRYPTED_BYTES = 28;
const DEFAULT_FOLDER_NAME = "EkipChat_Feed_Media";

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-feed-action, x-post-id, x-file-ref",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Expose-Headers": "X-File-Ref, Content-Length",
};

let cachedDriveToken: { token: string; expiresAtMs: number } | null = null;
let cachedFolderId: string | null = GOOGLE_DRIVE_FOLDER_ID || null;

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function hasGoogleDriveConfig(): boolean {
  return Boolean(
    GOOGLE_DRIVE_CLIENT_ID &&
      GOOGLE_DRIVE_CLIENT_SECRET &&
      GOOGLE_DRIVE_REFRESH_TOKEN,
  );
}

// Chunked base64 encoder avoids V8 call-stack overflow on photos > 64 KB
function bytesToBase64(bytes: Uint8Array): string {
  const chunkSize = 0x8000;
  const chunks: string[] = [];
  for (let i = 0; i < bytes.length; i += chunkSize) {
    const sub = bytes.subarray(i, Math.min(i + chunkSize, bytes.length));
    let s = "";
    for (let j = 0; j < sub.length; j++) {
      s += String.fromCharCode(sub[j]);
    }
    chunks.push(s);
  }
  return btoa(chunks.join(""));
}

function base64ToBytes(b64: string): Uint8Array {
  const bin = atob(b64.trim());
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    out[i] = bin.charCodeAt(i);
  }
  return out;
}

async function getGoogleDriveAccessToken(): Promise<string> {
  const now = Date.now();
  if (cachedDriveToken && cachedDriveToken.expiresAtMs - 60_000 > now) {
    return cachedDriveToken.token;
  }

  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: GOOGLE_DRIVE_CLIENT_ID,
      client_secret: GOOGLE_DRIVE_CLIENT_SECRET,
      refresh_token: GOOGLE_DRIVE_REFRESH_TOKEN,
      grant_type: "refresh_token",
    }),
  });
  if (!res.ok) {
    throw new Error(`Google Drive OAuth hatası (${res.status}): ${await res.text()}`);
  }
  const data = (await res.json()) as { access_token?: string; expires_in?: number };
  if (!data.access_token) {
    throw new Error("Google Drive access_token alınamadı.");
  }
  cachedDriveToken = {
    token: data.access_token,
    expiresAtMs: now + (data.expires_in ?? 3500) * 1000,
  };
  return cachedDriveToken.token;
}

async function resolveTargetDriveFolderId(token: string): Promise<string> {
  if (cachedFolderId) return cachedFolderId;

  const query = `name = '${DEFAULT_FOLDER_NAME}' and mimeType = 'application/vnd.google-apps.folder' and trashed = false`;
  const searchRes = await fetch(
    `https://www.googleapis.com/drive/v3/files?q=${encodeURIComponent(query)}&fields=files(id)&pageSize=1`,
    {
      method: "GET",
      headers: { Authorization: `Bearer ${token}` },
    },
  );
  if (searchRes.ok) {
    const found = (await searchRes.json()) as { files?: Array<{ id?: string }> };
    const existingId = found.files?.[0]?.id;
    if (existingId) {
      cachedFolderId = existingId;
      return existingId;
    }
  }

  const createRes = await fetch(
    "https://www.googleapis.com/drive/v3/files?fields=id",
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        name: DEFAULT_FOLDER_NAME,
        mimeType: "application/vnd.google-apps.folder",
      }),
    },
  );
  if (!createRes.ok) {
    throw new Error(`Google Drive klasörü oluşturulamadı (${createRes.status}): ${await createRes.text()}`);
  }
  const created = (await createRes.json()) as { id?: string };
  if (!created.id) {
    throw new Error("Google Drive klasör kimliği alınamadı.");
  }
  cachedFolderId = created.id;
  return created.id;
}

async function uploadToGoogleDrive(
  userId: string,
  bytes: Uint8Array,
): Promise<string> {
  const token = await getGoogleDriveAccessToken();
  const folderId = await resolveTargetDriveFolderId(token);
  const fileName = `ekipchat_${userId}_${crypto.randomUUID()}.enc`;
  const metadata: Record<string, unknown> = {
    name: fileName,
    mimeType: "application/octet-stream",
    parents: [folderId],
  };

  const boundary = `ekipchat_${crypto.randomUUID().replace(/-/g, "")}`;
  const enc = new TextEncoder();
  const part1 = enc.encode(
    `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${JSON.stringify(metadata)}\r\n--${boundary}\r\nContent-Type: application/octet-stream\r\n\r\n`,
  );
  const part3 = enc.encode(`\r\n--${boundary}--`);

  const body = new Uint8Array(part1.length + bytes.length + part3.length);
  body.set(part1, 0);
  body.set(bytes, part1.length);
  body.set(part3, part1.length + bytes.length);

  const res = await fetch(
    "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id",
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": `multipart/related; boundary=${boundary}`,
      },
      body,
    },
  );
  if (!res.ok) {
    throw new Error(`Google Drive yükleme hatası (${res.status}): ${await res.text()}`);
  }
  const created = (await res.json()) as { id?: string };
  if (!created.id) {
    throw new Error("Google Drive dosya kimliği dönmedi.");
  }
  return `gdrive:${created.id}`;
}

async function downloadFromGoogleDrive(driveFileId: string): Promise<Uint8Array> {
  const token = await getGoogleDriveAccessToken();
  const res = await fetch(
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(driveFileId)}?alt=media`,
    {
      method: "GET",
      headers: { Authorization: `Bearer ${token}` },
    },
  );
  if (!res.ok) {
    throw new Error(`Google Drive indirme hatası (${res.status})`);
  }
  return new Uint8Array(await res.arrayBuffer());
}

async function deleteFromGoogleDrive(driveFileId: string): Promise<void> {
  const token = await getGoogleDriveAccessToken();
  await fetch(
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(driveFileId)}`,
    {
      method: "DELETE",
      headers: { Authorization: `Bearer ${token}` },
    },
  );
}

function collectPostFileRefs(post: {
  drive_file_id?: string | null;
  thumb_drive_file_id?: string | null;
  media_items?: unknown;
}): string[] {
  const refs: string[] = [];
  const seen = new Set<string>();
  const addRef = (raw: unknown) => {
    if (typeof raw !== "string") return;
    const trimmed = raw.trim();
    if (!trimmed || seen.has(trimmed)) return;
    seen.add(trimmed);
    refs.push(trimmed);
  };

  if (Array.isArray(post.media_items)) {
    for (const item of post.media_items) {
      if (item && typeof item === "object") {
        addRef((item as Record<string, unknown>).drive_file_id);
      }
    }
  }
  addRef(post.drive_file_id);
  addRef(post.thumb_drive_file_id);
  return refs;
}

async function verifyDriveFileOwner(driveFileId: string, userId: string): Promise<boolean> {
  const token = await getGoogleDriveAccessToken();
  const res = await fetch(
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(driveFileId)}?fields=name`,
    {
      method: "GET",
      headers: { Authorization: `Bearer ${token}` },
    },
  );
  if (!res.ok) return false;
  const meta = (await res.json()) as { name?: string };
  return typeof meta.name === "string" && meta.name.startsWith(`ekipchat_${userId}_`);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
    return jsonResponse({ error: "Server configuration missing" }, 500);
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  const match = authHeader.match(/^Bearer\s+(.+)$/i);
  if (!match) {
    return jsonResponse({ error: "Oturum doğrulaması eksik." }, 401);
  }
  const userJwt = match[1].trim();
  const publicApiKey = SUPABASE_ANON_KEY || SUPABASE_SERVICE_ROLE_KEY;

  const userRes = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    method: "GET",
    headers: {
      apikey: publicApiKey,
      Authorization: `Bearer ${userJwt}`,
    },
  });
  if (!userRes.ok) {
    return jsonResponse({ error: "Geçersiz veya süresi dolmuş oturum." }, 401);
  }
  const authUser = (await userRes.json()) as { id?: string };
  if (!authUser?.id) {
    return jsonResponse({ error: "Kullanıcı doğrulanamadı." }, 401);
  }
  const viewerId = authUser.id;

  const contentType = (req.headers.get("Content-Type") ?? "").toLowerCase();
  const headerAction = (req.headers.get("X-Feed-Action") ?? "").trim();

  // Raw binary upload path avoids base64 JSON memory spikes on videos up to 25 MB.
  if (headerAction === "upload" || contentType.startsWith("application/octet-stream")) {
    try {
      if (!hasGoogleDriveConfig()) {
        return jsonResponse(
          { error: "1 TB Google Drive depolama bağlantısı henüz yapılandırılmadı." },
          503,
        );
      }
      const bytes = new Uint8Array(await req.arrayBuffer());
      if (bytes.byteLength < MIN_ENCRYPTED_BYTES || bytes.byteLength > MAX_ENCRYPTED_BYTES) {
        return jsonResponse(
          { error: "Medya boyutu izin verilen aralığın dışında (en fazla 25 MB)." },
          400,
        );
      }
      const fileRef = await uploadToGoogleDrive(viewerId, bytes);
      return jsonResponse({
        fileRef,
        storage: "google_drive",
      });
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      return jsonResponse({ error: msg }, 500);
    }
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "Geçersiz istek gövdesi." }, 400);
  }

  const action = String(body.action ?? headerAction ?? "").trim();

  try {
    if (action === "status") {
      return jsonResponse({
        googleDriveConfigured: hasGoogleDriveConfig(),
        hasFolderId: Boolean(GOOGLE_DRIVE_FOLDER_ID),
      });
    }

    if (!hasGoogleDriveConfig()) {
      return jsonResponse(
        {
          error:
            "1 TB Google Drive depolama bağlantısı henüz yapılandırılmadı.",
        },
        503,
      );
    }

    if (action === "upload") {
      const encryptedB64 = String(body.encryptedB64 ?? "");
      if (!encryptedB64) {
        return jsonResponse({ error: "Şifreli medya verisi eksik." }, 400);
      }
      const bytes = base64ToBytes(encryptedB64);
      if (bytes.byteLength < MIN_ENCRYPTED_BYTES || bytes.byteLength > MAX_ENCRYPTED_BYTES) {
        return jsonResponse(
          { error: "Medya boyutu izin verilen aralığın dışında (en fazla 25 MB)." },
          400,
        );
      }

      const fileRef = await uploadToGoogleDrive(viewerId, bytes);
      return jsonResponse({
        fileRef,
        storage: "google_drive",
      });
    }

    if (action === "download" || action === "download_raw") {
      const postId = String(body.postId ?? req.headers.get("X-Post-Id") ?? "").trim();
      if (!postId) {
        return jsonResponse({ error: "postId eksik." }, 400);
      }

      const postRes = await fetch(
        `${SUPABASE_URL}/rest/v1/feed_posts?select=id,author_id,visibility,school_scope,school_code,drive_file_id,thumb_drive_file_id,media_items&id=eq.${encodeURIComponent(postId)}&limit=1`,
        {
          headers: {
            apikey: SUPABASE_SERVICE_ROLE_KEY,
            Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
          },
        },
      );
      if (!postRes.ok) {
        return jsonResponse({ error: "Gönderi okunamadı." }, 500);
      }
      const posts = (await postRes.json()) as Array<{
        id: string;
        author_id: string;
        visibility: string;
        school_scope?: string | null;
        school_code?: string | null;
        drive_file_id?: string | null;
        thumb_drive_file_id?: string | null;
        media_items?: unknown;
      }>;
      const post = posts[0];
      const refs = post ? collectPostFileRefs(post) : [];
      if (!post || refs.length === 0) {
        return jsonResponse({ error: "Gönderi medyası bulunamadı." }, 404);
      }

      const requestedFileRef = String(
        body.fileRef ?? req.headers.get("X-File-Ref") ?? "",
      ).trim();
      const rawIdx = typeof body.mediaIndex === "number" ? body.mediaIndex : 0;
      const mediaIndex = Number.isInteger(rawIdx) && rawIdx >= 0 ? rawIdx : 0;

      let targetRef: string | undefined;
      if (requestedFileRef) {
        if (!refs.includes(requestedFileRef)) {
          return jsonResponse({ error: "İstenen medya bu gönderiye ait değil." }, 403);
        }
        targetRef = requestedFileRef;
      } else if (mediaIndex < refs.length) {
        targetRef = refs[mediaIndex];
      }

      if (!targetRef) {
        return jsonResponse({ error: "Gönderi medyası bulunamadı." }, 404);
      }

      const visRes = await fetch(`${SUPABASE_URL}/rest/v1/rpc/can_view_feed_post`, {
        method: "POST",
        headers: {
          apikey: SUPABASE_SERVICE_ROLE_KEY,
          Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          p_author_id: post.author_id,
          p_visibility: post.visibility,
          p_viewer_id: viewerId,
          p_school_scope: post.school_scope ?? "all",
          p_school_code: post.school_code ?? null,
        }),
      });
      if (!visRes.ok) {
        return jsonResponse({ error: "Erişim yetkisi kontrol edilemedi." }, 500);
      }
      const allowed = (await visRes.json()) as boolean;
      if (!allowed) {
        return jsonResponse({ error: "Bu gönderi medyasını görüntüleme yetkiniz yok." }, 403);
      }

      const driveId = targetRef.startsWith("gdrive:") ? targetRef.slice(7) : targetRef;
      const bytes = await downloadFromGoogleDrive(driveId);

      if (action === "download_raw") {
        return new Response(bytes, {
          status: 200,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/octet-stream",
            "Content-Length": String(bytes.byteLength),
            "X-File-Ref": targetRef,
          },
        });
      }

      return jsonResponse({ encryptedB64: bytesToBase64(bytes) });
    }

    if (action === "delete_post_media") {
      const postId = String(body.postId ?? "").trim();
      if (!postId) {
        return jsonResponse({ error: "postId eksik." }, 400);
      }
      const postRes = await fetch(
        `${SUPABASE_URL}/rest/v1/feed_posts?select=id,author_id,drive_file_id,thumb_drive_file_id,media_items&id=eq.${encodeURIComponent(postId)}&limit=1`,
        {
          headers: {
            apikey: SUPABASE_SERVICE_ROLE_KEY,
            Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
          },
        },
      );
      if (!postRes.ok) {
        return jsonResponse({ error: "Gönderi okunamadı." }, 500);
      }
      const posts = (await postRes.json()) as Array<{
        id: string;
        author_id: string;
        drive_file_id?: string | null;
        thumb_drive_file_id?: string | null;
        media_items?: unknown;
      }>;
      const post = posts[0];
      if (!post) {
        return jsonResponse({ ok: true });
      }

      if (post.author_id !== viewerId) {
        const modRes = await fetch(
          `${SUPABASE_URL}/rest/v1/profiles?select=is_moderator&id=eq.${encodeURIComponent(viewerId)}&limit=1`,
          {
            headers: {
              apikey: SUPABASE_SERVICE_ROLE_KEY,
              Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
            },
          },
        );
        const modRows = modRes.ok
          ? ((await modRes.json()) as Array<{ is_moderator?: boolean }>)
          : [];
        if (modRows[0]?.is_moderator !== true) {
          return jsonResponse({ error: "Yetkisiz işlem." }, 403);
        }
      }

      const refs = collectPostFileRefs(post);
      await Promise.allSettled(
        refs.map((ref) => {
          const driveId = ref.startsWith("gdrive:") ? ref.slice(7) : ref;
          return driveId ? deleteFromGoogleDrive(driveId) : Promise.resolve();
        }),
      );
      return jsonResponse({ ok: true });
    }

    if (action === "delete_ref") {
      const fileRef = String(body.fileRef ?? "").trim();
      if (!fileRef) {
        return jsonResponse({ error: "fileRef eksik." }, 400);
      }
      if (fileRef.startsWith("gdrive:")) {
        const driveId = fileRef.slice(7);
        const owned = await verifyDriveFileOwner(driveId, viewerId);
        if (!owned) {
          return jsonResponse({ error: "Yetkisiz işlem." }, 403);
        }
        await deleteFromGoogleDrive(driveId).catch(() => {});
        return jsonResponse({ ok: true });
      }
      return jsonResponse({ error: "Geçersiz veya yetkisiz fileRef." }, 403);
    }

    return jsonResponse({ error: "Geçersiz işlem türü." }, 400);
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    return jsonResponse({ error: msg }, 500);
  }
});
