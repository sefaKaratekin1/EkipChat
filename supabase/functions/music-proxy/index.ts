// Supabase Edge Function: music-proxy
// Searches mainstream Turkish/global catalog via Apple iTunes Search & Apple Music Charts RSS,
// looks up tracks by trackId, and streams preview AAC audio with CORS + Range support for Flutter Web.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? "";

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, range",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Expose-Headers": "Content-Length, Content-Range, Accept-Ranges",
};

interface NormalizedTrack {
  trackId: string;
  title: string;
  artist: string;
  artworkUrl: string;
  previewUrl: string;
  trackTimeMillis: number;
}

const previewUrlCache = new Map<string, { url: string; exp: number }>();
const PREVIEW_CACHE_TTL_MS = 30 * 60 * 1000;

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function upgradeArtworkUrl(raw: unknown): string {
  if (typeof raw !== "string") return "";
  const trimmed = raw.trim();
  if (!trimmed) return "";
  return trimmed
    .replace("100x100bb.", "300x300bb.")
    .replace("60x60bb.", "300x300bb.");
}

function isAllowedAppleAudioUrl(raw: string): boolean {
  try {
    const u = new URL(raw);
    if (u.protocol !== "https:") return false;
    const host = u.hostname.toLowerCase();
    return host.endsWith(".apple.com") || host.endsWith(".mzstatic.com");
  } catch {
    return false;
  }
}

function normalizeItunesRow(row: unknown): NormalizedTrack | null {
  if (!row || typeof row !== "object") return null;
  const r = row as Record<string, unknown>;
  const trackId = String(r.trackId ?? "").trim();
  const previewUrl = String(r.previewUrl ?? "").trim();
  const title = String(r.trackName ?? "").trim();
  const artist = String(r.artistName ?? "").trim();
  if (!trackId || !previewUrl || !title || !isAllowedAppleAudioUrl(previewUrl)) {
    return null;
  }
  const trackTimeMillis = typeof r.trackTimeMillis === "number" ? r.trackTimeMillis : 0;
  return {
    trackId,
    title,
    artist: artist || "Bilinmeyen Sanatçı",
    artworkUrl: upgradeArtworkUrl(r.artworkUrl100 ?? r.artworkUrl60),
    previewUrl,
    trackTimeMillis,
  };
}

async function fetchJsonWithTimeout(url: string, timeoutMs = 8000): Promise<unknown> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(url, {
      method: "GET",
      headers: { Accept: "application/json" },
      signal: controller.signal,
    });
    if (!res.ok) return null;
    return await res.json();
  } catch {
    return null;
  } finally {
    clearTimeout(timer);
  }
}

async function lookupTrackById(trackId: string): Promise<NormalizedTrack | null> {
  for (const country of ["TR", "US"]) {
    const data = await fetchJsonWithTimeout(
      `https://itunes.apple.com/lookup?id=${encodeURIComponent(trackId)}&country=${country}`,
    );
    if (data && typeof data === "object" && Array.isArray((data as { results?: unknown[] }).results)) {
      for (const row of (data as { results: unknown[] }).results) {
        const track = normalizeItunesRow(row);
        if (track) return track;
      }
    }
  }
  return null;
}

async function searchItunesTracks(query: string, limit: number): Promise<NormalizedTrack[]> {
  const cleanLimit = Math.max(1, Math.min(30, limit));
  for (const country of ["TR", "US"]) {
    const url = `https://itunes.apple.com/search?term=${encodeURIComponent(query)}&media=music&entity=song&country=${country}&limit=${cleanLimit}`;
    const data = await fetchJsonWithTimeout(url);
    const results =
      data && typeof data === "object" && Array.isArray((data as { results?: unknown[] }).results)
        ? ((data as { results: unknown[] }).results)
        : [];
    const tracks: NormalizedTrack[] = [];
    const seen = new Set<string>();
    for (const row of results) {
      const t = normalizeItunesRow(row);
      if (t && !seen.has(t.trackId)) {
        seen.add(t.trackId);
        tracks.push(t);
      }
    }
    if (tracks.length > 0) return tracks;
  }
  return [];
}

async function fetchPopularTurkishTracks(): Promise<NormalizedTrack[]> {
  const rssData = await fetchJsonWithTimeout(
    "https://rss.marketingtools.apple.com/api/v2/tr/music/most-played/25/songs.json",
  );
  const feedResults =
    rssData &&
    typeof rssData === "object" &&
    (rssData as { feed?: { results?: unknown[] } }).feed &&
    Array.isArray((rssData as { feed: { results: unknown[] } }).feed.results)
      ? (rssData as { feed: { results: unknown[] } }).feed.results
      : [];

  const orderedIds: string[] = [];
  for (const item of feedResults) {
    if (item && typeof item === "object") {
      const id = String((item as Record<string, unknown>).id ?? "").trim();
      if (/^\d{4,15}$/.test(id)) {
        orderedIds.push(id);
      }
    }
  }

  if (orderedIds.length > 0) {
    const lookupData = await fetchJsonWithTimeout(
      `https://itunes.apple.com/lookup?id=${orderedIds.join(",")}&country=TR`,
    );
    const rows =
      lookupData &&
      typeof lookupData === "object" &&
      Array.isArray((lookupData as { results?: unknown[] }).results)
        ? (lookupData as { results: unknown[] }).results
        : [];
    const byId = new Map<string, NormalizedTrack>();
    for (const row of rows) {
      const t = normalizeItunesRow(row);
      if (t) {
        byId.set(t.trackId, t);
      }
    }
    const orderedTracks: NormalizedTrack[] = [];
    for (const id of orderedIds) {
      const t = byId.get(id);
      if (t) orderedTracks.push(t);
    }
    if (orderedTracks.length > 0) {
      return orderedTracks;
    }
  }

  return await searchItunesTracks("turkish pop", 25);
}

async function handleStream(req: Request, url: URL): Promise<Response> {
  const trackId = (url.searchParams.get("trackId") ?? "").trim();
  if (!/^\d{4,15}$/.test(trackId)) {
    return jsonResponse({ error: "Geçersiz trackId." }, 400);
  }

  const now = Date.now();
  const cached = previewUrlCache.get(trackId);
  let previewUrl = cached && cached.exp > now ? cached.url : "";

  if (!previewUrl) {
    const track = await lookupTrackById(trackId);
    if (!track || !track.previewUrl) {
      return jsonResponse({ error: "Parça önizlemesi bulunamadı." }, 404);
    }
    previewUrl = track.previewUrl;
    previewUrlCache.set(trackId, { url: previewUrl, exp: now + PREVIEW_CACHE_TTL_MS });
  }

  if (!isAllowedAppleAudioUrl(previewUrl)) {
    return jsonResponse({ error: "Güvenlik doğrulaması başarısız." }, 403);
  }

  const upstreamHeaders = new Headers();
  const rangeHeader = req.headers.get("range");
  if (rangeHeader) {
    upstreamHeaders.set("Range", rangeHeader);
  }

  const upstreamRes = await fetch(previewUrl, {
    method: req.method === "HEAD" ? "HEAD" : "GET",
    headers: upstreamHeaders,
  });

  if (!upstreamRes.ok && upstreamRes.status !== 206) {
    previewUrlCache.delete(trackId);
    return jsonResponse({ error: `Ses akışı alınamadı (${upstreamRes.status}).` }, 502);
  }

  const outHeaders = new Headers(corsHeaders);
  const rawCt = (upstreamRes.headers.get("Content-Type") ?? "").toLowerCase();
  const normalizedCt = !rawCt || rawCt.includes("m4p") || rawCt.includes("octet-stream")
    ? "audio/mp4"
    : rawCt;
  outHeaders.set("Content-Type", normalizedCt);
  const contentLength = upstreamRes.headers.get("Content-Length");
  if (contentLength) outHeaders.set("Content-Length", contentLength);
  const contentRange = upstreamRes.headers.get("Content-Range");
  if (contentRange) outHeaders.set("Content-Range", contentRange);
  outHeaders.set("Accept-Ranges", upstreamRes.headers.get("Accept-Ranges") ?? "bytes");
  outHeaders.set("Cache-Control", "public, max-age=3600");

  return new Response(req.method === "HEAD" ? null : upstreamRes.body, {
    status: upstreamRes.status,
    headers: outHeaders,
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const url = new URL(req.url);
  if (req.method === "GET" || req.method === "HEAD") {
    const action = (url.searchParams.get("action") ?? "").trim();
    if (action === "stream") {
      try {
        return await handleStream(req, url);
      } catch (e) {
        const msg = e instanceof Error ? e.message : String(e);
        return jsonResponse({ error: msg }, 500);
      }
    }
    return jsonResponse({ error: "Desteklenmeyen GET işlemi." }, 400);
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

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "Geçersiz istek gövdesi." }, 400);
  }

  const action = String(body.action ?? "").trim();
  try {
    if (action === "popular") {
      const tracks = await fetchPopularTurkishTracks();
      return jsonResponse({ tracks });
    }

    if (action === "search") {
      const query = String(body.query ?? "").trim();
      const rawLimit = typeof body.limit === "number" ? body.limit : 25;
      if (!query) {
        const tracks = await fetchPopularTurkishTracks();
        return jsonResponse({ tracks });
      }
      const tracks = await searchItunesTracks(query, rawLimit);
      return jsonResponse({ tracks });
    }

    if (action === "lookup") {
      const trackId = String(body.trackId ?? "").trim();
      if (!/^\d{4,15}$/.test(trackId)) {
        return jsonResponse({ error: "Geçersiz trackId." }, 400);
      }
      const track = await lookupTrackById(trackId);
      if (!track) {
        return jsonResponse({ error: "Şarkı bulunamadı." }, 404);
      }
      return jsonResponse({ track });
    }

    return jsonResponse({ error: "Geçersiz işlem türü." }, 400);
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    return jsonResponse({ error: msg }, 500);
  }
});
