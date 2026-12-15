// Supabase Edge Function: reset-password-with-code
// Atomically validates a single-use, account-bound moderator password reset code,
// updates Supabase Auth password via Admin API, and replaces the user's E2EE key vault.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function sha256Hex(input: string): Promise<string> {
  const bytes = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function serviceHeaders(extra: Record<string, string> = {}): Record<string, string> {
  return {
    apikey: SUPABASE_SERVICE_ROLE_KEY,
    Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
    "Content-Type": "application/json",
    ...extra,
  };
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

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "Geçersiz istek gövdesi." }, 400);
  }

  const username = String(body.username ?? "").trim().toLowerCase();
  const resetCode = String(body.resetCode ?? "").trim().toUpperCase();
  const newAuthPassword = String(body.newAuthPassword ?? "");
  const identityDhPub = String(body.identityDhPub ?? "").trim();
  const identitySignPub = String(body.identitySignPub ?? "").trim();
  const vaultSalt = String(body.vaultSalt ?? "").trim();
  const encryptedBundle = String(body.encryptedBundle ?? "").trim();
  const nonce = String(body.nonce ?? "").trim();
  const kdfIterations = Number(body.kdfIterations ?? 120000);

  if (!/^[a-z0-9_.]{3,24}$/.test(username)) {
    return jsonResponse({ error: "Geçerli bir kullanıcı adı girin." }, 400);
  }
  if (!/^RST-[A-Z0-9]{8}$/.test(resetCode)) {
    return jsonResponse({ error: "Geçersiz moderatör kodu biçimi." }, 400);
  }
  if (newAuthPassword.length < 32) {
    return jsonResponse({ error: "Geçersiz kimlik türetimi." }, 400);
  }
  if (!identityDhPub || !identitySignPub || !vaultSalt || !encryptedBundle || !nonce) {
    return jsonResponse({ error: "Eksik E2EE anahtar kasası verisi." }, 400);
  }
  if (!Number.isInteger(kdfIterations) || kdfIterations < 10000) {
    return jsonResponse({ error: "Geçersiz KDF yineleme sayısı." }, 400);
  }

  const codeHash = await sha256Hex(resetCode);
  const nowIso = new Date().toISOString();

  // Atomically claim the unused, unexpired, account-bound reset code
  const claimUrl =
    `${SUPABASE_URL}/rest/v1/password_reset_codes` +
    `?code_hash=eq.${encodeURIComponent(codeHash)}` +
    `&target_username=eq.${encodeURIComponent(username)}` +
    `&used_at=is.null` +
    `&expires_at=gt.${encodeURIComponent(nowIso)}`;

  const claimRes = await fetch(claimUrl, {
    method: "PATCH",
    headers: serviceHeaders({ Prefer: "return=representation" }),
    body: JSON.stringify({ used_at: nowIso }),
  });

  if (!claimRes.ok) {
    const errText = await claimRes.text();
    return jsonResponse({ error: `Kod doğrulanamadı (${errText}).` }, 500);
  }

  const claimedRows = (await claimRes.json()) as Array<{ target_user_id?: string }>;
  if (!Array.isArray(claimedRows) || claimedRows.length !== 1 || !claimedRows[0]?.target_user_id) {
    return jsonResponse(
      {
        error:
          "Kod geçersiz, süresi dolmuş, daha önce kullanılmış veya bu kullanıcı adına ait değil.",
      },
      400,
    );
  }

  const targetUserId = claimedRows[0].target_user_id;

  const rollbackClaim = async () => {
    await fetch(
      `${SUPABASE_URL}/rest/v1/password_reset_codes?code_hash=eq.${encodeURIComponent(codeHash)}`,
      {
        method: "PATCH",
        headers: serviceHeaders(),
        body: JSON.stringify({ used_at: null }),
      },
    ).catch(() => {});
  };

  // 1. Update Supabase Auth password via Admin API
  const authRes = await fetch(
    `${SUPABASE_URL}/auth/v1/admin/users/${encodeURIComponent(targetUserId)}`,
    {
      method: "PUT",
      headers: serviceHeaders(),
      body: JSON.stringify({ password: newAuthPassword }),
    },
  );
  if (!authRes.ok) {
    const errText = await authRes.text();
    await rollbackClaim();
    return jsonResponse({ error: `Kimlik güncellenemedi: ${errText}` }, 500);
  }

  // 2. Update public identity keys & vault_salt on profiles
  const profileRes = await fetch(
    `${SUPABASE_URL}/rest/v1/profiles?id=eq.${encodeURIComponent(targetUserId)}`,
    {
      method: "PATCH",
      headers: serviceHeaders(),
      body: JSON.stringify({
        identity_dh_pub: identityDhPub,
        identity_sign_pub: identitySignPub,
        vault_salt: vaultSalt,
      }),
    },
  );
  if (!profileRes.ok) {
    const errText = await profileRes.text();
    return jsonResponse({ error: `Profil anahtarları güncellenemedi: ${errText}` }, 500);
  }

  // 3. Upsert re-sealed E2EE vault
  const vaultRes = await fetch(
    `${SUPABASE_URL}/rest/v1/user_key_vaults?on_conflict=user_id`,
    {
      method: "POST",
      headers: serviceHeaders({ Prefer: "resolution=merge-duplicates" }),
      body: JSON.stringify({
        user_id: targetUserId,
        encrypted_bundle: encryptedBundle,
        nonce,
        kdf_iterations: kdfIterations,
        version: 1,
        updated_at: nowIso,
      }),
    },
  );
  if (!vaultRes.ok) {
    const errText = await vaultRes.text();
    return jsonResponse({ error: `Anahtar kasası güncellenemedi: ${errText}` }, 500);
  }

  // 4. Best-effort clear stale push tokens
  await fetch(
    `${SUPABASE_URL}/rest/v1/user_push_tokens?user_id=eq.${encodeURIComponent(targetUserId)}`,
    {
      method: "DELETE",
      headers: serviceHeaders(),
    },
  ).catch(() => {});

  return jsonResponse({ ok: true, username });
});
