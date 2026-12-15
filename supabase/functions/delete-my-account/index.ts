// Supabase Edge Function: delete-my-account
// Verifies the caller's live JWT and derived current password, then permanently deletes
// the user from auth.users (cascading cleanly to profiles and all related tables).

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? "";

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

  // Verify live JWT directly against Auth server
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

  const authUser = (await userRes.json()) as { id?: string; email?: string };
  if (!authUser?.id || !authUser?.email) {
    return jsonResponse({ error: "Kullanıcı kimliği doğrulanamadı." }, 401);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "Geçersiz istek gövdesi." }, 400);
  }

  const authPassword = String(body.authPassword ?? "");
  if (authPassword.length < 16) {
    return jsonResponse({ error: "Mevcut şifrenizi girin." }, 400);
  }

  // Re-authenticate password to prevent accidental/unauthorized deletion on unlocked devices
  const pwCheckRes = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: {
      apikey: publicApiKey,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      email: authUser.email,
      password: authPassword,
    }),
  });
  if (!pwCheckRes.ok) {
    return jsonResponse({ error: "Mevcut şifreniz yanlış." }, 403);
  }

  // Clear push tokens first (best-effort)
  await fetch(
    `${SUPABASE_URL}/rest/v1/user_push_tokens?user_id=eq.${encodeURIComponent(authUser.id)}`,
    {
      method: "DELETE",
      headers: {
        apikey: SUPABASE_SERVICE_ROLE_KEY,
        Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
      },
    },
  ).catch(() => {});

  // Permanently delete the user from auth.users (ON DELETE CASCADE handles child tables)
  const delRes = await fetch(
    `${SUPABASE_URL}/auth/v1/admin/users/${encodeURIComponent(authUser.id)}`,
    {
      method: "DELETE",
      headers: {
        apikey: SUPABASE_SERVICE_ROLE_KEY,
        Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
      },
    },
  );
  if (!delRes.ok) {
    const errText = await delRes.text();
    return jsonResponse({ error: `Hesap silinemedi: ${errText}` }, 500);
  }

  return jsonResponse({ ok: true });
});
