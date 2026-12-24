import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (status: number, body: Record<string, unknown>) => new Response(JSON.stringify(body), {
  status, headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store" },
});
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply(405, { error: "Metode tidak diizinkan" });
  const authHeader = req.headers.get("Authorization") || "";
  if (!authHeader.startsWith("Bearer ") || !authHeader.slice(7).trim()) {
    return reply(401, { error: "Sesi login tidak ditemukan" });
  }
  try {
    const url = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") || JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}")["default"];
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}")["default"];
    if (!url || !anonKey || !serviceKey) return reply(500, { error: "Konfigurasi server tidak lengkap" });

    // Validate the real access token; never trust roles or actor IDs supplied by the browser.
    const callerClient = createClient(url, anonKey, { auth: { autoRefreshToken: false, persistSession: false } });
    const { data: authData, error: authError } = await callerClient.auth.getUser(authHeader.slice(7));
    if (authError || !authData.user) return reply(401, { error: "Sesi tidak valid" });

    const admin = createClient(url, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } });
    const { data: caller, error: callerError } = await admin.from("profiles").select("role,active")
      .eq("user_id", authData.user.id).maybeSingle();
    if (callerError || caller?.role !== "ADMIN" || caller.active !== true) {
      return reply(403, { error: "Akses hanya untuk Administrator aktif" });
    }

    let body;
    try { body = await req.json(); } catch { return reply(400, { error: "Permintaan tidak valid" }); }
    const userId = typeof body?.user_id === "string" ? body.user_id.trim().toLowerCase() : "";
    const password = typeof body?.password === "string" ? body.password : "";
    if (!UUID.test(userId)) return reply(400, { error: "ID pengguna tidak valid" });
    if (userId === authData.user.id.toLowerCase()) return reply(400, { error: "Ubah password sendiri melalui menu Profil" });
    if (password.length < 8 || new TextEncoder().encode(password).length > 72) {
      return reply(400, { error: "Password minimal 8 karakter dan maksimal 72 byte" });
    }
    const { data: target, error: targetError } = await admin.from("profiles").select("user_id")
      .eq("user_id", userId).maybeSingle();
    if (targetError) return reply(500, { error: "Tidak dapat memeriksa akun pengguna" });
    if (!target) return reply(404, { error: "Pengguna tidak ditemukan" });

    // Only the password changes. Do not alter profile, email, role or other account information.
    const { data, error } = await admin.auth.admin.updateUserById(userId, { password });
    if (error || !data?.user) return reply(400, { error: "Password gagal direset. Periksa persyaratan password dan coba lagi." });
    return reply(200, { ok: true });
  } catch {
    // Do not return or log request content, credentials, tokens or provider error details.
    return reply(500, { error: "Reset password gagal. Silakan coba lagi." });
  }
});
