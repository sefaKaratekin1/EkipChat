// Supabase Edge Function: obs-stream-hook
// Auth & lifecycle webhook for self-hosted MediaMTX OBS RTMP/WHEP streaming.
// Routes:
//   POST /auth       -> MediaMTX authMethod: http (publish stream key / read viewer JWT)
//   POST /ready      -> MediaMTX runOnReady (creates live_streams row + follower notifications)
//   POST /not-ready  -> MediaMTX runOnNotReady (marks active OBS live stream as ended)

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const OBS_MEDIA_ORIGIN = "https://dbflsmp.duckdns.org:8443";

const SLUG_PATH_RE = /^\/?(?:live|rtc)\/([a-z0-9_.]{3,24})$/;

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-obs-webhook-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

function serviceHeaders(extra: Record<string, string> = {}): Record<string, string> {
  return {
    apikey: SUPABASE_SERVICE_ROLE_KEY,
    Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
    "Content-Type": "application/json",
    ...extra,
  };
}

async function sha256Hex(input: string): Promise<string> {
  const bytes = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function timingSafeEqual(a: string, b: string): boolean {
  const aBytes = new TextEncoder().encode(a);
  const bBytes = new TextEncoder().encode(b);
  if (aBytes.length === 0 || aBytes.length !== bBytes.length) return false;
  let diff = 0;
  for (let i = 0; i < aBytes.length; i++) {
    diff |= aBytes[i] ^ bBytes[i];
  }
  return diff === 0;
}

function getRoute(pathname: string): string {
  const trimmed = pathname.replace(/\/+$/, "");
  const parts = trimmed.split("/").filter(Boolean);
  if (parts.length === 0) return "/";
  const last = parts[parts.length - 1];
  if (last === "obs-stream-hook") return "/";
  return `/${last}`;
}

function extractSlug(path: string): string | null {
  const match = path.trim().match(SLUG_PATH_RE);
  return match ? match[1] : null;
}

async function verifyWebhookSecret(req: Request): Promise<boolean> {
  const provided = (req.headers.get("x-obs-webhook-secret") ?? "").trim();
  if (!provided) return false;
  const res = await fetch(
    `${SUPABASE_URL}/rest/v1/obs_server_secrets?id=eq.default&select=webhook_secret&limit=1`,
    { headers: serviceHeaders() },
  );
  if (!res.ok) return false;
  const rows = (await res.json()) as Array<{ webhook_secret?: string }>;
  const expected = rows[0]?.webhook_secret ?? "";
  return timingSafeEqual(provided, expected);
}

interface StreamKeyRow {
  user_id: string;
  stream_slug: string;
  default_title: string;
  default_visibility: string;
  default_school_scope: string;
}

async function notifyFollowersStreamStarted(
  hostId: string,
  hostName: string,
  schoolScope: string,
  schoolCode: string | null,
): Promise<void> {
  const [followersRes, closeRes, blocksRes] = await Promise.all([
    fetch(
      `${SUPABASE_URL}/rest/v1/user_follows?following_id=eq.${encodeURIComponent(hostId)}&select=follower_id`,
      { headers: serviceHeaders() },
    ),
    fetch(
      `${SUPABASE_URL}/rest/v1/close_friends?owner_id=eq.${encodeURIComponent(hostId)}&select=friend_id`,
      { headers: serviceHeaders() },
    ),
    fetch(
      `${SUPABASE_URL}/rest/v1/user_blocks?or=(blocker_id.eq.${encodeURIComponent(hostId)},blocked_id.eq.${encodeURIComponent(hostId)})&select=blocker_id,blocked_id`,
      { headers: serviceHeaders() },
    ),
  ]);

  const followers = followersRes.ok ? ((await followersRes.json()) as Array<{ follower_id: string }>) : [];
  const close = closeRes.ok ? ((await closeRes.json()) as Array<{ friend_id: string }>) : [];
  const blocks = blocksRes.ok
    ? ((await blocksRes.json()) as Array<{ blocker_id: string; blocked_id: string }>)
    : [];

  const blockedSet = new Set<string>();
  for (const b of blocks) {
    if (b.blocker_id && b.blocker_id !== hostId) blockedSet.add(b.blocker_id);
    if (b.blocked_id && b.blocked_id !== hostId) blockedSet.add(b.blocked_id);
  }

  const candidateSet = new Set<string>();
  for (const f of followers) {
    if (f.follower_id && f.follower_id !== hostId && !blockedSet.has(f.follower_id)) {
      candidateSet.add(f.follower_id);
    }
  }
  for (const c of close) {
    if (c.friend_id && c.friend_id !== hostId && !blockedSet.has(c.friend_id)) {
      candidateSet.add(c.friend_id);
    }
  }

  let recipients = Array.from(candidateSet);
  if (recipients.length === 0) return;

  if (schoolScope === "school" && schoolCode) {
    const inList = recipients.map((id) => encodeURIComponent(id)).join(",");
    const profRes = await fetch(
      `${SUPABASE_URL}/rest/v1/profiles?id=in.(${inList})&school_code=eq.${encodeURIComponent(schoolCode)}&select=id`,
      { headers: serviceHeaders() },
    );
    if (profRes.ok) {
      const sameSchool = (await profRes.json()) as Array<{ id: string }>;
      recipients = sameSchool.map((p) => p.id);
    }
  }

  if (recipients.length === 0) return;

  const rows = recipients.slice(0, 200).map((recipientId) => ({
    recipient_id: recipientId,
    actor_id: hostId,
    notif_type: "live_started",
    title: "EkipChat",
    body: `${hostName} canlı yayın başlattı`,
  }));

  await fetch(`${SUPABASE_URL}/rest/v1/user_notifications`, {
    method: "POST",
    headers: serviceHeaders({ Prefer: "return=minimal" }),
    body: JSON.stringify(rows),
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
    return jsonResponse({ error: "Server configuration missing" }, 500);
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const url = new URL(req.url);
  const route = getRoute(url.pathname);

  let body: Record<string, unknown> = {};
  try {
    body = (await req.json()) as Record<string, unknown>;
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  // MediaMTX HTTP authentication hook
  if (route === "/auth") {
    const action = String(body.action ?? "").trim().toLowerCase();
    const path = String(body.path ?? "").trim();
    const queryStr = String(body.query ?? "").replace(/^\?/, "");
    const password = String(body.password ?? "").trim();
    const params = new URLSearchParams(queryStr);

    const slug = extractSlug(path);
    if (!slug) {
      return jsonResponse({ error: "Invalid stream path" }, 403);
    }

    // Internal loopback ffmpeg transcoder (reads live/<slug>, publishes rtc/<slug>)
    const clientIp = String(body.ip ?? "").trim();
    const internalSecret = (params.get("internal_secret") ?? (String(body.user ?? "").trim() === "internal" ? password : "")).trim();
    if (
      internalSecret &&
      (clientIp === "127.0.0.1" || clientIp === "::1") &&
      ((action === "read" && /^\/?live\//.test(path)) ||
        (action === "publish" && /^\/?rtc\//.test(path)))
    ) {
      const secRes = await fetch(
        `${SUPABASE_URL}/rest/v1/obs_server_secrets?id=eq.default&select=webhook_secret&limit=1`,
        { headers: serviceHeaders() },
      );
      if (secRes.ok) {
        const secRows = (await secRes.json()) as Array<{ webhook_secret?: string }>;
        if (timingSafeEqual(internalSecret, secRows[0]?.webhook_secret ?? "")) {
          return jsonResponse({ ok: true }, 200);
        }
      }
      return jsonResponse({ error: "Unauthorized internal client" }, 401);
    }

    if (action === "publish") {
      const rawKey = (params.get("key") ?? password).trim();
      if (!rawKey) {
        return jsonResponse({ error: "Missing stream key" }, 401);
      }
      const keyHash = await sha256Hex(rawKey);
      const res = await fetch(
        `${SUPABASE_URL}/rest/v1/live_stream_keys?stream_slug=eq.${encodeURIComponent(slug)}&key_hash=eq.${encodeURIComponent(keyHash)}&select=user_id&limit=1`,
        { headers: serviceHeaders() },
      );
      if (!res.ok) {
        return jsonResponse({ error: "Auth lookup failed" }, 500);
      }
      const rows = (await res.json()) as Array<{ user_id: string }>;
      if (!Array.isArray(rows) || rows.length !== 1) {
        return jsonResponse({ error: "Invalid stream key" }, 401);
      }
      return jsonResponse({ ok: true }, 200);
    }

    if (action === "read") {
      const keyRes = await fetch(
        `${SUPABASE_URL}/rest/v1/live_stream_keys?stream_slug=eq.${encodeURIComponent(slug)}&select=user_id&limit=1`,
        { headers: serviceHeaders() },
      );
      if (!keyRes.ok) {
        return jsonResponse({ error: "Lookup failed" }, 500);
      }
      const keyRows = (await keyRes.json()) as Array<{ user_id: string }>;
      if (!Array.isArray(keyRows) || keyRows.length !== 1) {
        return jsonResponse({ error: "Stream not found" }, 404);
      }
      const hostId = keyRows[0].user_id;

      const streamRes = await fetch(
        `${SUPABASE_URL}/rest/v1/live_streams?host_id=eq.${encodeURIComponent(hostId)}&status=eq.live&source_type=eq.obs&select=id,host_id,visibility,school_scope,school_code&limit=1`,
        { headers: serviceHeaders() },
      );
      if (!streamRes.ok) {
        return jsonResponse({ error: "Stream lookup failed" }, 500);
      }
      const streamRows = (await streamRes.json()) as Array<{
        id: string;
        host_id: string;
        visibility: string;
        school_scope: string;
        school_code: string | null;
      }>;
      if (!Array.isArray(streamRows) || streamRows.length !== 1) {
        return jsonResponse({ error: "No active OBS stream" }, 404);
      }
      const stream = streamRows[0];

      const userJwt = (params.get("token") ?? password).trim();
      if (!userJwt) {
        return jsonResponse({ error: "Missing viewer token" }, 401);
      }

      const userRes = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
        method: "GET",
        headers: {
          apikey: SUPABASE_SERVICE_ROLE_KEY,
          Authorization: `Bearer ${userJwt}`,
        },
      });
      if (!userRes.ok) {
        return jsonResponse({ error: "Invalid viewer token" }, 401);
      }
      const userData = (await userRes.json()) as { id?: string };
      const viewerId = userData?.id;
      if (!viewerId) {
        return jsonResponse({ error: "Unable to identify viewer" }, 401);
      }

      const canViewRes = await fetch(`${SUPABASE_URL}/rest/v1/rpc/can_view_live_stream`, {
        method: "POST",
        headers: serviceHeaders(),
        body: JSON.stringify({
          p_host_id: stream.host_id,
          p_visibility: stream.visibility,
          p_school_scope: stream.school_scope,
          p_school_code: stream.school_code,
          p_viewer_id: viewerId,
        }),
      });
      if (!canViewRes.ok) {
        return jsonResponse({ error: "Permission check failed" }, 500);
      }
      const allowed = (await canViewRes.json()) === true;
      if (!allowed) {
        return jsonResponse({ error: "Forbidden" }, 403);
      }
      return jsonResponse({ ok: true }, 200);
    }

    return jsonResponse({ error: "Action not allowed" }, 403);
  }

  // Lifecycle hooks from MediaMTX server
  if (route === "/ready") {
    if (!(await verifyWebhookSecret(req))) {
      return jsonResponse({ error: "Unauthorized" }, 401);
    }
    const slug = extractSlug(String(body.path ?? ""));
    if (!slug) {
      return jsonResponse({ error: "Invalid stream path" }, 400);
    }

    const keyRes = await fetch(
      `${SUPABASE_URL}/rest/v1/live_stream_keys?stream_slug=eq.${encodeURIComponent(slug)}&select=user_id,stream_slug,default_title,default_visibility,default_school_scope&limit=1`,
      { headers: serviceHeaders() },
    );
    if (!keyRes.ok) {
      return jsonResponse({ error: "Key lookup failed" }, 500);
    }
    const keyRows = (await keyRes.json()) as StreamKeyRow[];
    if (!Array.isArray(keyRows) || keyRows.length !== 1) {
      return jsonResponse({ error: "Stream key not found" }, 404);
    }
    const keyRow = keyRows[0];

    const profRes = await fetch(
      `${SUPABASE_URL}/rest/v1/profiles?id=eq.${encodeURIComponent(keyRow.user_id)}&select=id,username,display_name,school_code,is_private&limit=1`,
      { headers: serviceHeaders() },
    );
    const profRows = profRes.ok
      ? ((await profRes.json()) as Array<{
          id: string;
          username: string;
          display_name: string | null;
          school_code: string | null;
        }>)
      : [];
    const profile = profRows[0];
    const hostName =
      (profile?.display_name ?? "").trim() ||
      (profile?.username ? `@${profile.username}` : "EkipChat");
    const schoolCode = profile?.school_code ?? null;
    const nowIso = new Date().toISOString();

    // End any stale live streams for this host
    await fetch(
      `${SUPABASE_URL}/rest/v1/live_streams?host_id=eq.${encodeURIComponent(keyRow.user_id)}&status=eq.live`,
      {
        method: "PATCH",
        headers: serviceHeaders({ Prefer: "return=minimal" }),
        body: JSON.stringify({ status: "ended", ended_at: nowIso }),
      },
    );

    const playbackUrl = `${OBS_MEDIA_ORIGIN}/live/${slug}/whep`;
    const hlsUrl = `${OBS_MEDIA_ORIGIN}/hls/live/${slug}/index.m3u8`;

    const insertRes = await fetch(`${SUPABASE_URL}/rest/v1/live_streams`, {
      method: "POST",
      headers: serviceHeaders({ Prefer: "return=representation" }),
      body: JSON.stringify({
        host_id: keyRow.user_id,
        title: keyRow.default_title || "",
        visibility: keyRow.default_visibility || "followers",
        school_scope: keyRow.default_school_scope || "all",
        school_code: schoolCode,
        status: "live",
        source_type: "obs",
        playback_url: playbackUrl,
        hls_url: hlsUrl,
        started_at: nowIso,
      }),
    });
    if (!insertRes.ok) {
      return jsonResponse({ error: "Failed to create live stream record" }, 500);
    }

    try {
      await notifyFollowersStreamStarted(
        keyRow.user_id,
        hostName,
        keyRow.default_school_scope || "all",
        schoolCode,
      );
    } catch (_) {
      // Do not fail stream start if notification fan-out errors.
    }

    return jsonResponse({ ok: true, slug, playback_url: playbackUrl, hls_url: hlsUrl });
  }

  if (route === "/not-ready") {
    if (!(await verifyWebhookSecret(req))) {
      return jsonResponse({ error: "Unauthorized" }, 401);
    }
    const slug = extractSlug(String(body.path ?? ""));
    if (!slug) {
      return jsonResponse({ error: "Invalid stream path" }, 400);
    }

    const keyRes = await fetch(
      `${SUPABASE_URL}/rest/v1/live_stream_keys?stream_slug=eq.${encodeURIComponent(slug)}&select=user_id&limit=1`,
      { headers: serviceHeaders() },
    );
    if (!keyRes.ok) {
      return jsonResponse({ error: "Key lookup failed" }, 500);
    }
    const keyRows = (await keyRes.json()) as Array<{ user_id: string }>;
    if (!Array.isArray(keyRows) || keyRows.length !== 1) {
      return jsonResponse({ ok: true, ignored: true });
    }

    await fetch(
      `${SUPABASE_URL}/rest/v1/live_streams?host_id=eq.${encodeURIComponent(keyRows[0].user_id)}&status=eq.live&source_type=eq.obs`,
      {
        method: "PATCH",
        headers: serviceHeaders({ Prefer: "return=minimal" }),
        body: JSON.stringify({ status: "ended", ended_at: new Date().toISOString() }),
      },
    );

    return jsonResponse({ ok: true, slug });
  }

  return jsonResponse({ error: "Not found" }, 404);
});
