// Supabase Edge Function: eauth
// OAuth 2.0 + PKCE (S256) Identity Provider for the Ekip Ecosystem.
// Never exposes E2EE private keys, vault salts, or password derivatives.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

const PUBLIC_PROFILE_SELECT =
  "id,username,display_name,bio,avatar_url,avatar_color,member_number,school_code,is_moderator,created_at";
const PKCE_PATTERN = /^[A-Za-z0-9\-_]{43,128}$/;

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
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

function toBase64UrlNoPad(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function generateOpaqueToken(prefix: string): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return `${prefix}${toBase64UrlNoPad(bytes)}`;
}

async function sha256Hex(input: string): Promise<string> {
  const bytes = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

async function computeS256Challenge(verifier: string): Promise<string> {
  const bytes = new TextEncoder().encode(verifier);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return toBase64UrlNoPad(new Uint8Array(digest));
}

function timingSafeEqual(a: string, b: string): boolean {
  const aBytes = new TextEncoder().encode(a);
  const bBytes = new TextEncoder().encode(b);
  if (aBytes.length !== bBytes.length) return false;
  let diff = 0;
  for (let i = 0; i < aBytes.length; i++) {
    diff |= aBytes[i] ^ bBytes[i];
  }
  return diff === 0;
}

interface OAuthClientRow {
  client_id: string;
  name: string;
  description: string;
  logo_url: string | null;
  accent_color: string;
  redirect_uris: string[];
  allowed_scopes: string[];
  is_first_party: boolean;
  is_active: boolean;
}

interface PublicProfileRow {
  id: string;
  username: string;
  display_name: string;
  bio: string | null;
  avatar_url: string | null;
  avatar_color: string | null;
  member_number: number | null;
  school_code: string | null;
  is_moderator: boolean | null;
  created_at: string;
}

function mapUserClaims(p: PublicProfileRow): Record<string, unknown> {
  return {
    sub: p.id,
    username: p.username,
    display_name: p.display_name,
    bio: p.bio ?? "",
    avatar_url: p.avatar_url ?? null,
    avatar_color: p.avatar_color ?? null,
    member_number: p.member_number ?? null,
    school_code: p.school_code ?? null,
    is_moderator: p.is_moderator === true,
  };
}

async function fetchActiveClient(clientId: string): Promise<OAuthClientRow | null> {
  const url =
    `${SUPABASE_URL}/rest/v1/oauth_clients` +
    `?client_id=eq.${encodeURIComponent(clientId)}` +
    `&is_active=eq.true` +
    `&select=client_id,name,description,logo_url,accent_color,redirect_uris,allowed_scopes,is_first_party,is_active`;
  const res = await fetch(url, { headers: serviceHeaders() });
  if (!res.ok) return null;
  const rows = (await res.json()) as OAuthClientRow[];
  return Array.isArray(rows) && rows.length === 1 ? rows[0] : null;
}

async function fetchPublicProfile(userId: string): Promise<PublicProfileRow | null> {
  const url =
    `${SUPABASE_URL}/rest/v1/profiles` +
    `?id=eq.${encodeURIComponent(userId)}` +
    `&select=${PUBLIC_PROFILE_SELECT}`;
  const res = await fetch(url, { headers: serviceHeaders() });
  if (!res.ok) return null;
  const rows = (await res.json()) as PublicProfileRow[];
  return Array.isArray(rows) && rows.length === 1 ? rows[0] : null;
}

async function parseRequestBody(req: Request): Promise<Record<string, string>> {
  const contentType = (req.headers.get("content-type") ?? "").toLowerCase();
  if (contentType.includes("application/x-www-form-urlencoded")) {
    const raw = await req.text();
    const params = new URLSearchParams(raw);
    const out: Record<string, string> = {};
    params.forEach((v, k) => {
      out[k] = v;
    });
    return out;
  }
  const parsed = (await req.json()) as Record<string, unknown>;
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(parsed ?? {})) {
    if (v !== undefined && v !== null) {
      out[k] = String(v);
    }
  }
  return out;
}

function normalizeScope(rawScope: string | undefined, allowedScopes: string[]): string | null {
  const clean = (rawScope ?? "profile").trim();
  const requested = clean ? clean.split(/\s+/).filter(Boolean) : ["profile"];
  const allowedSet = new Set(allowedScopes);
  const unique: string[] = [];
  for (const s of requested) {
    if (!allowedSet.has(s)) return null;
    if (!unique.includes(s)) unique.push(s);
  }
  return unique.length > 0 ? unique.join(" ") : "profile";
}

function getRoute(pathname: string): string {
  const trimmed = pathname.replace(/\/+$/, "");
  const parts = trimmed.split("/").filter(Boolean);
  if (parts.length === 0) return "/";
  const last = parts[parts.length - 1];
  if (last === "eauth") return "/";
  return `/${last}`;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
    return jsonResponse({ error: "server_error", error_description: "Server configuration missing." }, 500);
  }

  const url = new URL(req.url);
  const route = getRoute(url.pathname);

  // GET /client-info?client_id=...&redirect_uri=...
  if (route === "/client-info" && req.method === "GET") {
    const clientId = (url.searchParams.get("client_id") ?? "").trim();
    const redirectUri = (url.searchParams.get("redirect_uri") ?? "").trim();

    if (!clientId) {
      return jsonResponse({ error: "invalid_client", error_description: "Missing client_id." }, 400);
    }
    const client = await fetchActiveClient(clientId);
    if (!client) {
      return jsonResponse({ error: "invalid_client", error_description: "Unknown or inactive client." }, 400);
    }
    if (!redirectUri || !Array.isArray(client.redirect_uris) || !client.redirect_uris.includes(redirectUri)) {
      return jsonResponse(
        { error: "invalid_redirect_uri", error_description: "The redirect_uri is not registered for this client." },
        400,
      );
    }

    return jsonResponse({
      client_id: client.client_id,
      name: client.name,
      description: client.description,
      logo_url: client.logo_url,
      accent_color: client.accent_color,
      is_first_party: client.is_first_party,
      allowed_scopes: client.allowed_scopes,
    });
  }

  // POST /approve
  if (route === "/approve" && req.method === "POST") {
    const authHeader = req.headers.get("authorization") ?? "";
    const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
    if (!bearerMatch) {
      return jsonResponse({ error: "unauthorized", error_description: "Missing Supabase session token." }, 401);
    }
    const userJwt = bearerMatch[1].trim();

    const userRes = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
      method: "GET",
      headers: {
        apikey: SUPABASE_SERVICE_ROLE_KEY,
        Authorization: `Bearer ${userJwt}`,
      },
    });
    if (!userRes.ok) {
      return jsonResponse({ error: "unauthorized", error_description: "Invalid or expired session." }, 401);
    }
    const userData = (await userRes.json()) as { id?: string };
    const userId = userData?.id;
    if (!userId) {
      return jsonResponse({ error: "unauthorized", error_description: "Unable to resolve user." }, 401);
    }

    let body: Record<string, string>;
    try {
      body = await parseRequestBody(req);
    } catch {
      return jsonResponse({ error: "invalid_request", error_description: "Invalid request body." }, 400);
    }

    const clientId = (body.client_id ?? "").trim();
    const redirectUri = (body.redirect_uri ?? "").trim();
    const codeChallenge = (body.code_challenge ?? "").trim();
    const codeChallengeMethod = (body.code_challenge_method ?? "").trim();
    const state = body.state ?? "";

    const client = clientId ? await fetchActiveClient(clientId) : null;
    if (!client) {
      return jsonResponse({ error: "invalid_client", error_description: "Unknown or inactive client." }, 400);
    }
    if (!redirectUri || !Array.isArray(client.redirect_uris) || !client.redirect_uris.includes(redirectUri)) {
      return jsonResponse(
        { error: "invalid_redirect_uri", error_description: "The redirect_uri is not registered for this client." },
        400,
      );
    }
    if (codeChallengeMethod !== "S256" || !PKCE_PATTERN.test(codeChallenge)) {
      return jsonResponse(
        { error: "invalid_request", error_description: "PKCE code_challenge (43-128 chars) with S256 is required." },
        400,
      );
    }
    const scope = normalizeScope(body.scope, client.allowed_scopes ?? ["profile"]);
    if (!scope) {
      return jsonResponse({ error: "invalid_scope", error_description: "Requested scope is not allowed." }, 400);
    }

    const rawCode = generateOpaqueToken("eauth_code_");
    const codeHash = await sha256Hex(rawCode);
    const nowMs = Date.now();
    const nowIso = new Date(nowMs).toISOString();
    const expiresAtIso = new Date(nowMs + 60_000).toISOString();

    const insertCodeRes = await fetch(`${SUPABASE_URL}/rest/v1/oauth_authorization_codes`, {
      method: "POST",
      headers: serviceHeaders({ Prefer: "return=minimal" }),
      body: JSON.stringify({
        code_hash: codeHash,
        client_id: client.client_id,
        user_id: userId,
        redirect_uri: redirectUri,
        scope,
        code_challenge: codeChallenge,
        code_challenge_method: "S256",
        expires_at: expiresAtIso,
      }),
    });
    if (!insertCodeRes.ok) {
      return jsonResponse({ error: "server_error", error_description: "Could not issue authorization code." }, 500);
    }

    const upsertGrantRes = await fetch(
      `${SUPABASE_URL}/rest/v1/oauth_user_grants?on_conflict=user_id,client_id`,
      {
        method: "POST",
        headers: serviceHeaders({ Prefer: "resolution=merge-duplicates,return=minimal" }),
        body: JSON.stringify({
          user_id: userId,
          client_id: client.client_id,
          scope,
          granted_at: nowIso,
          last_used_at: nowIso,
          revoked_at: null,
        }),
      },
    );
    if (!upsertGrantRes.ok) {
      return jsonResponse({ error: "server_error", error_description: "Could not record user grant." }, 500);
    }

    let redirectUrl: URL;
    try {
      redirectUrl = new URL(redirectUri);
    } catch {
      return jsonResponse({ error: "invalid_redirect_uri", error_description: "Malformed redirect_uri." }, 400);
    }
    redirectUrl.searchParams.set("code", rawCode);
    if (state) {
      redirectUrl.searchParams.set("state", state);
    }

    return jsonResponse({
      redirect_url: redirectUrl.toString(),
      expires_in: 60,
    });
  }

  // POST /token
  if (route === "/token" && req.method === "POST") {
    let body: Record<string, string>;
    try {
      body = await parseRequestBody(req);
    } catch {
      return jsonResponse({ error: "invalid_request", error_description: "Invalid request body." }, 400);
    }

    const grantType = (body.grant_type ?? "").trim();
    const code = (body.code ?? "").trim();
    const clientId = (body.client_id ?? "").trim();
    const redirectUri = (body.redirect_uri ?? "").trim();
    const codeVerifier = (body.code_verifier ?? "").trim();

    if (grantType !== "authorization_code") {
      return jsonResponse({ error: "unsupported_grant_type", error_description: "Only authorization_code is supported." }, 400);
    }
    if (!code || !clientId || !redirectUri || !PKCE_PATTERN.test(codeVerifier)) {
      return jsonResponse({ error: "invalid_request", error_description: "Missing or invalid token parameters." }, 400);
    }

    const codeHash = await sha256Hex(code);
    const nowMs = Date.now();
    const nowIso = new Date(nowMs).toISOString();

    const claimUrl =
      `${SUPABASE_URL}/rest/v1/oauth_authorization_codes` +
      `?code_hash=eq.${encodeURIComponent(codeHash)}` +
      `&used_at=is.null` +
      `&expires_at=gt.${encodeURIComponent(nowIso)}`;

    const claimRes = await fetch(claimUrl, {
      method: "PATCH",
      headers: serviceHeaders({ Prefer: "return=representation" }),
      body: JSON.stringify({ used_at: nowIso }),
    });
    if (!claimRes.ok) {
      return jsonResponse({ error: "server_error", error_description: "Failed to verify authorization code." }, 500);
    }

    const claimedRows = (await claimRes.json()) as Array<{
      client_id: string;
      user_id: string;
      redirect_uri: string;
      scope: string;
      code_challenge: string;
    }>;
    if (!Array.isArray(claimedRows) || claimedRows.length !== 1) {
      return jsonResponse({ error: "invalid_grant", error_description: "Authorization code is invalid, expired, or already used." }, 400);
    }

    const claimed = claimedRows[0];
    if (claimed.client_id !== clientId || claimed.redirect_uri !== redirectUri) {
      return jsonResponse({ error: "invalid_grant", error_description: "Client or redirect_uri mismatch." }, 400);
    }

    const computedChallenge = await computeS256Challenge(codeVerifier);
    if (!timingSafeEqual(computedChallenge, claimed.code_challenge)) {
      return jsonResponse({ error: "invalid_grant", error_description: "PKCE code_verifier verification failed." }, 400);
    }

    const profile = await fetchPublicProfile(claimed.user_id);
    if (!profile) {
      return jsonResponse({ error: "invalid_grant", error_description: "User profile not found." }, 400);
    }

    const accessToken = generateOpaqueToken("eauth_at_");
    const tokenHash = await sha256Hex(accessToken);
    const expiresIn = 3600;
    const expiresAtIso = new Date(nowMs + expiresIn * 1000).toISOString();

    const insertTokenRes = await fetch(`${SUPABASE_URL}/rest/v1/oauth_access_tokens`, {
      method: "POST",
      headers: serviceHeaders({ Prefer: "return=minimal" }),
      body: JSON.stringify({
        token_hash: tokenHash,
        client_id: claimed.client_id,
        user_id: claimed.user_id,
        scope: claimed.scope,
        expires_at: expiresAtIso,
      }),
    });
    if (!insertTokenRes.ok) {
      return jsonResponse({ error: "server_error", error_description: "Could not issue access token." }, 500);
    }

    // Best-effort update last_used_at
    await fetch(
      `${SUPABASE_URL}/rest/v1/oauth_user_grants` +
        `?user_id=eq.${encodeURIComponent(claimed.user_id)}` +
        `&client_id=eq.${encodeURIComponent(claimed.client_id)}`,
      {
        method: "PATCH",
        headers: serviceHeaders({ Prefer: "return=minimal" }),
        body: JSON.stringify({ last_used_at: nowIso }),
      },
    );

    return jsonResponse({
      access_token: accessToken,
      token_type: "Bearer",
      expires_in: expiresIn,
      scope: claimed.scope,
      user: mapUserClaims(profile),
    });
  }

  // GET /userinfo
  if (route === "/userinfo" && req.method === "GET") {
    const authHeader = req.headers.get("authorization") ?? "";
    const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
    if (!bearerMatch) {
      return jsonResponse({ error: "invalid_token", error_description: "Missing Bearer access token." }, 401);
    }
    const tokenHash = await sha256Hex(bearerMatch[1].trim());
    const nowIso = new Date().toISOString();

    const tokenUrl =
      `${SUPABASE_URL}/rest/v1/oauth_access_tokens` +
      `?token_hash=eq.${encodeURIComponent(tokenHash)}` +
      `&revoked_at=is.null` +
      `&expires_at=gt.${encodeURIComponent(nowIso)}` +
      `&select=user_id,client_id,scope`;

    const tokenRes = await fetch(tokenUrl, { headers: serviceHeaders() });
    if (!tokenRes.ok) {
      return jsonResponse({ error: "server_error", error_description: "Could not verify access token." }, 500);
    }
    const tokenRows = (await tokenRes.json()) as Array<{
      user_id: string;
      client_id: string;
      scope: string;
    }>;
    if (!Array.isArray(tokenRows) || tokenRows.length !== 1) {
      return jsonResponse({ error: "invalid_token", error_description: "Access token is invalid, expired, or revoked." }, 401);
    }

    const tokenRow = tokenRows[0];

    // Confirm user grant has not been revoked
    const grantUrl =
      `${SUPABASE_URL}/rest/v1/oauth_user_grants` +
      `?user_id=eq.${encodeURIComponent(tokenRow.user_id)}` +
      `&client_id=eq.${encodeURIComponent(tokenRow.client_id)}` +
      `&revoked_at=is.null` +
      `&select=id`;
    const grantRes = await fetch(grantUrl, { headers: serviceHeaders() });
    if (!grantRes.ok) {
      return jsonResponse({ error: "server_error", error_description: "Could not verify user grant." }, 500);
    }
    const grantRows = (await grantRes.json()) as Array<{ id: string }>;
    if (!Array.isArray(grantRows) || grantRows.length !== 1) {
      return jsonResponse({ error: "invalid_token", error_description: "Access grant has been revoked." }, 401);
    }

    const profile = await fetchPublicProfile(tokenRow.user_id);
    if (!profile) {
      return jsonResponse({ error: "invalid_token", error_description: "User profile not found." }, 401);
    }

    return jsonResponse(mapUserClaims(profile));
  }

  // POST /revoke
  if (route === "/revoke" && req.method === "POST") {
    let body: Record<string, string>;
    try {
      body = await parseRequestBody(req);
    } catch {
      return jsonResponse({ error: "invalid_request", error_description: "Invalid request body." }, 400);
    }

    const token = (body.token ?? "").trim();
    if (!token) {
      return jsonResponse({ error: "invalid_request", error_description: "Missing token." }, 400);
    }
    const tokenHash = await sha256Hex(token);
    const nowIso = new Date().toISOString();

    await fetch(
      `${SUPABASE_URL}/rest/v1/oauth_access_tokens?token_hash=eq.${encodeURIComponent(tokenHash)}`,
      {
        method: "PATCH",
        headers: serviceHeaders({ Prefer: "return=minimal" }),
        body: JSON.stringify({ revoked_at: nowIso }),
      },
    );

    return jsonResponse({ ok: true });
  }

  return jsonResponse({ error: "not_found", error_description: `Unknown endpoint: ${route}` }, 404);
});
