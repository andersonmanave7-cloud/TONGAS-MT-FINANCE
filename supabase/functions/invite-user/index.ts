import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function reply(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply(405, { error: "Método não permitido." });

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const authorization = req.headers.get("Authorization");

    if (!url || !anonKey || !serviceKey || !authorization) {
      return reply(500, { error: "Configuração segura da função incompleta." });
    }

    const userClient = createClient(url, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: authData, error: authError } = await userClient.auth.getUser();
    if (authError || !authData.user) return reply(401, { error: "Sessão inválida ou expirada." });

    const admin = createClient(url, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: actor, error: actorError } = await admin
      .from("bi_profiles")
      .select("role_code,is_active")
      .eq("user_id", authData.user.id)
      .maybeSingle();

    if (actorError || !actor?.is_active) return reply(403, { error: "Perfil administrativo não autorizado." });
    const actorRole = actor.role_code;
    if (!["owner", "director", "technical_owner"].includes(actorRole)) {
      return reply(403, { error: "Sem permissão para convidar colaboradores." });
    }

    const body = await req.json();
    const email = String(body.email ?? "").trim().toLowerCase();
    const fullName = String(body.full_name ?? "").trim().slice(0, 120);
    const roleCode = String(body.role_code ?? "").trim().toLowerCase();
    const allowedRoles = ["director", "operator", "finance", "technical_owner", "technical_support"];

    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return reply(400, { error: "Email inválido." });
    if (!allowedRoles.includes(roleCode)) return reply(400, { error: "Papel inválido. O proprietário é único." });

    if (roleCode === "director" && actorRole !== "owner") {
      return reply(403, { error: "Apenas o proprietário pode atribuir o papel director." });
    }
    if (roleCode === "technical_owner" && actorRole !== "owner") {
      return reply(403, { error: "Apenas o proprietário pode atribuir o papel technical_owner." });
    }
    if (actorRole === "director" && ["director", "technical_owner"].includes(roleCode)) {
      return reply(403, { error: "O diretor só pode convidar colaboradores operacionais e de suporte." });
    }
    if (actorRole === "technical_owner" && ["director", "technical_owner"].includes(roleCode)) {
      return reply(403, { error: "A conta técnica não pode criar outros administradores empresariais." });
    }

    const { data: inviteData, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
      data: { full_name: fullName },
    });
    if (inviteError || !inviteData.user) {
      return reply(400, { error: inviteError?.message ?? "Não foi possível enviar o convite." });
    }

    const { error: profileError } = await admin.from("bi_profiles").upsert({
      user_id: inviteData.user.id,
      full_name: fullName || email,
      role_code: roleCode,
      is_active: true,
      updated_at: new Date().toISOString(),
    }, { onConflict: "user_id" });

    if (profileError) {
      await admin.auth.admin.deleteUser(inviteData.user.id);
      return reply(500, { error: "Convite criado, mas não foi possível criar o perfil. O convite foi revertido: " + profileError.message });
    }

    return reply(200, {
      ok: true,
      invited: true,
      user_id: inviteData.user.id,
      email,
      role_code: roleCode,
      message: "Convite enviado. O colaborador deverá aceitar o email e definir a palavra-passe.",
    });
  } catch (error) {
    return reply(500, { error: error instanceof Error ? error.message : "Erro inesperado." });
  }
});
