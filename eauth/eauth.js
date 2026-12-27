// eAuth Client Library (OAuth 2.0 + PKCE S256 for the Ekip Ecosystem)
// Uses ONLY the public Supabase URL and public anon key (zero secrets).

(function (global) {
  "use strict";

  const SUPABASE_URL = "https://ssdaezhbaiyedweghwzp.supabase.co";
  const SUPABASE_ANON_KEY =
    "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InNzZGFlemhiYWl5ZWR3ZWdod3pwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTYxMzY1MjMsImV4cCI6MjExMTcxMjUyM30.krC5MVFg5d3vUS4_Q3nHqDUXIDWot151AmrdhQuNUnY";
  const EAUTH_API_BASE = `${SUPABASE_URL}/functions/v1/eauth`;

  const SESSION_KEY = "eauth_supabase_session_v1";
  const LANG_KEY = "eauth_lang_v1";
  const PUBLIC_PROFILE_COLUMNS =
    "id,username,display_name,bio,avatar_color,avatar_url,member_number,is_moderator,school_code,created_at";
  const USERNAME_RE = /^[a-z0-9_.]{3,24}$/;

  const EC_LOGO_SVG =
    '<svg class="ec-logo" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" aria-hidden="true">' +
    '<rect width="1024" height="1024" fill="#EFEAE0"/>' +
    '<g transform="rotate(-45 300 582)">' +
    '<path d="M 152 582 L 448 582 A 148 148 0 1 0 410 681" fill="none" stroke="#111111" stroke-width="68" stroke-linecap="round" stroke-linejoin="round"/>' +
    "</g>" +
    '<path d="M 555 730 L 715 298 L 875 730 M 605 595 L 825 595" fill="none" stroke="#111111" stroke-width="68" stroke-linecap="round" stroke-linejoin="round"/>' +
    "</svg>";

  function normalizeUsername(username) {
    return String(username || "").trim().toLowerCase();
  }

  function internalAuthEmail(username) {
    return `${normalizeUsername(username)}@ekipchat.internal`;
  }

  function bytesToBase64Url(bytes) {
    let binary = "";
    for (let i = 0; i < bytes.length; i++) {
      binary += String.fromCharCode(bytes[i]);
    }
    // Keep '=' padding to match Dart's base64UrlEncode(bytes)
    return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_");
  }

  function bytesToBase64UrlNoPad(bytes) {
    return bytesToBase64Url(bytes).replace(/=+$/, "");
  }

  // Exact match with EkipChat lib/services/crypto_service.dart deriveAuthPassword()
  async function deriveAuthPassword(username, password) {
    const normalized = normalizeUsername(username);
    const enc = new TextEncoder();
    const saltBuffer = await crypto.subtle.digest(
      "SHA-256",
      enc.encode(`ekipchat:auth-salt:v1:${normalized}`),
    );
    const keyMaterial = await crypto.subtle.importKey(
      "raw",
      enc.encode(password),
      "PBKDF2",
      false,
      ["deriveBits"],
    );
    const derivedBits = await crypto.subtle.deriveBits(
      {
        name: "PBKDF2",
        salt: new Uint8Array(saltBuffer),
        iterations: 100000,
        hash: "SHA-256",
      },
      keyMaterial,
      256,
    );
    return bytesToBase64Url(new Uint8Array(derivedBits));
  }

  function generateCodeVerifier(byteLength) {
    const len = byteLength || 48;
    const bytes = new Uint8Array(len);
    crypto.getRandomValues(bytes);
    return bytesToBase64UrlNoPad(bytes);
  }

  async function computeS256Challenge(verifier) {
    const enc = new TextEncoder();
    const digest = await crypto.subtle.digest("SHA-256", enc.encode(verifier));
    return bytesToBase64UrlNoPad(new Uint8Array(digest));
  }

  function generateState() {
    const bytes = new Uint8Array(18);
    crypto.getRandomValues(bytes);
    return bytesToBase64UrlNoPad(bytes);
  }

  function getLang() {
    try {
      const saved = localStorage.getItem(LANG_KEY);
      if (saved === "tr" || saved === "en") return saved;
    } catch (_) {}
    const nav = (navigator.language || "tr").toLowerCase();
    return nav.startsWith("tr") ? "tr" : "en";
  }

  function setLang(lang) {
    const next = lang === "en" ? "en" : "tr";
    try {
      localStorage.setItem(LANG_KEY, next);
    } catch (_) {}
    return next;
  }

  function saveSession(session) {
    try {
      if (!session) {
        localStorage.removeItem(SESSION_KEY);
      } else {
        localStorage.setItem(SESSION_KEY, JSON.stringify(session));
      }
    } catch (_) {}
  }

  function loadSession() {
    try {
      const raw = localStorage.getItem(SESSION_KEY);
      if (!raw) return null;
      const parsed = JSON.parse(raw);
      if (!parsed || !parsed.access_token || !parsed.user || !parsed.user.id) {
        return null;
      }
      if (parsed.expires_at && Date.now() >= parsed.expires_at * 1000 - 30000) {
        localStorage.removeItem(SESSION_KEY);
        return null;
      }
      return parsed;
    } catch (_) {
      return null;
    }
  }

  async function signInWithUsername(username, password) {
    const normalized = normalizeUsername(username);
    if (!USERNAME_RE.test(normalized)) {
      const err = new Error("invalid_username");
      err.code = "invalid_username";
      throw err;
    }
    if (!password) {
      const err = new Error("missing_password");
      err.code = "missing_password";
      throw err;
    }

    const derivedPassword = await deriveAuthPassword(normalized, password);
    const res = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=password`, {
      method: "POST",
      headers: {
        apikey: SUPABASE_ANON_KEY,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        email: internalAuthEmail(normalized),
        password: derivedPassword,
      }),
    });

    const data = await res.json().catch(() => ({}));
    if (!res.ok || !data.access_token) {
      const err = new Error(data.error_description || data.msg || "invalid_credentials");
      err.code = "invalid_credentials";
      throw err;
    }

    const session = {
      access_token: data.access_token,
      refresh_token: data.refresh_token || null,
      expires_at:
        typeof data.expires_at === "number"
          ? data.expires_at
          : Math.floor(Date.now() / 1000) + Number(data.expires_in || 3600),
      user: data.user,
    };
    saveSession(session);
    return session;
  }

  function signOutLocal() {
    saveSession(null);
  }

  async function fetchCurrentProfile(session) {
    if (!session || !session.access_token || !session.user || !session.user.id) {
      return null;
    }
    const url =
      `${SUPABASE_URL}/rest/v1/profiles` +
      `?id=eq.${encodeURIComponent(session.user.id)}` +
      `&select=${PUBLIC_PROFILE_COLUMNS}`;
    const res = await fetch(url, {
      method: "GET",
      headers: {
        apikey: SUPABASE_ANON_KEY,
        Authorization: `Bearer ${session.access_token}`,
      },
    });
    if (res.status === 401) {
      signOutLocal();
      return null;
    }
    if (!res.ok) return null;
    const rows = await res.json().catch(() => []);
    return Array.isArray(rows) && rows.length === 1 ? rows[0] : null;
  }

  async function fetchClientInfo(clientId, redirectUri) {
    const url =
      `${EAUTH_API_BASE}/client-info` +
      `?client_id=${encodeURIComponent(clientId)}` +
      `&redirect_uri=${encodeURIComponent(redirectUri)}`;
    const res = await fetch(url, { method: "GET" });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      const err = new Error(data.error_description || data.error || "invalid_client");
      err.code = data.error || "invalid_client";
      throw err;
    }
    return data;
  }

  async function approveAuthorization(session, payload) {
    const res = await fetch(`${EAUTH_API_BASE}/approve`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${session.access_token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(payload),
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      const err = new Error(data.error_description || data.error || "approve_failed");
      err.code = data.error || "approve_failed";
      err.status = res.status;
      throw err;
    }
    return data;
  }

  async function exchangeCodeForToken(payload) {
    const res = await fetch(`${EAUTH_API_BASE}/token`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        grant_type: "authorization_code",
        ...payload,
      }),
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      const err = new Error(data.error_description || data.error || "token_failed");
      err.code = data.error || "token_failed";
      throw err;
    }
    return data;
  }

  async function fetchUserInfo(accessToken) {
    const res = await fetch(`${EAUTH_API_BASE}/userinfo`, {
      method: "GET",
      headers: { Authorization: `Bearer ${accessToken}` },
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      const err = new Error(data.error_description || data.error || "userinfo_failed");
      err.code = data.error || "userinfo_failed";
      throw err;
    }
    return data;
  }

  async function revokeToken(token) {
    const res = await fetch(`${EAUTH_API_BASE}/revoke`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ token }),
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      const err = new Error(data.error_description || data.error || "revoke_failed");
      err.code = data.error || "revoke_failed";
      throw err;
    }
    return data;
  }

  function escapeHtml(value) {
    return String(value ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function formatMemberNumber(num) {
    if (num === null || num === undefined || num === "") return null;
    return `#${String(num).padStart(3, "0")}`;
  }

  function renderLangToggle(containerEl, onChange) {
    if (!containerEl) return;
    const render = () => {
      const current = getLang();
      containerEl.innerHTML =
        `<button type="button" data-lang="tr" class="${current === "tr" ? "active" : ""}">TR</button>` +
        `<button type="button" data-lang="en" class="${current === "en" ? "active" : ""}">EN</button>`;
      containerEl.querySelectorAll("button").forEach((btn) => {
        btn.addEventListener("click", () => {
          const next = setLang(btn.getAttribute("data-lang"));
          render();
          if (typeof onChange === "function") onChange(next);
        });
      });
    };
    render();
  }

  global.eAuth = {
    SUPABASE_URL,
    EAUTH_API_BASE,
    EC_LOGO_SVG,
    normalizeUsername,
    internalAuthEmail,
    deriveAuthPassword,
    generateCodeVerifier,
    computeS256Challenge,
    generateState,
    getLang,
    setLang,
    loadSession,
    saveSession,
    signInWithUsername,
    signOutLocal,
    fetchCurrentProfile,
    fetchClientInfo,
    approveAuthorization,
    exchangeCodeForToken,
    fetchUserInfo,
    revokeToken,
    escapeHtml,
    formatMemberNumber,
    renderLangToggle,
  };
})(window);
