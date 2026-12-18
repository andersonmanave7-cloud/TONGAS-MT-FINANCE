import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { withSupabase } from "jsr:@supabase/server@^1";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const MANAGEABLE_ROLES = ["finance", "operator", "technical_support", "director"];

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function cleanText(value: unknown, max = 120) {
  return typeof value === "string" ? value.trim().slice(0, max) : "";
}

export default {
  fetch: withSupabase({ auth: "user" }, async (req, ctx) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    if (req.method !== "POST") return reply({ error: "Método não permitido." }, 405);

    try {
      const { data: canManage, error: permissionError } = await ctx.supabase.rpc(
        "finance_has_permission",
        { p_permission: "users.manage" },
      );

      if (permissionError || canManage !== true) {
        return reply({ error: "Não tem autorização para gerir utilizadores." }, 403);
      }

      const payload = await req.json();
      const action = cleanText(payload?.action, 30);
      const admin = ctx.supabaseAdmin;

      if (action === "list") {
        const [profilesResult, usersResult, rolesResult, permissionsResult, rolePermissionsResult, userPermissionsResult] = await Promise.all([
          admin.from("bi_profiles")
            .select("user_id, full_name, role_code, is_active, created_at, updated_at")
            .order("created_at", { ascending: false }),
          admin.auth.admin.listUsers({ page: 1, perPage: 1000 }),
          admin.from("bi_roles").select("code,name,description").order("name"),
          admin.from("bi_permissions").select("code,description").order("code"),
          admin.from("bi_role_permissions").select("role_code,permission_code"),
          admin.from("bi_user_permissions").select("user_id,permission_code,allowed,granted_by"),
        ]);

        for (const result of [profilesResult, rolesResult, permissionsResult, rolePermissionsResult, userPermissionsResult]) {
          if (result.error) throw result.error;
        }
        if (usersResult.error) throw usersResult.error;

        const emails = new Map(
          (usersResult.data.users ?? []).map((user) => [user.id, user.email ?? ""]),
        );
        const members = (profilesResult.data ?? []).map((profile) => ({
          ...profile,
          email: emails.get(profile.user_id) ?? "",
        }));
        const actorProfile = members.find((profile) => profile.user_id === ctx.userClaims?.id);

        return reply({
          can_manage: true,
          current_user_id: ctx.userClaims?.id ?? null,
          actor_role: actorProfile?.role_code ?? "",
          members,
          roles: rolesResult.data ?? [],
          permissions: permissionsResult.data ?? [],
          role_permissions: rolePermissionsResult.data ?? [],
          user_permissions: userPermissionsResult.data ?? [],
        });
      }

      if (action === "invite") {
        const email = cleanText(payload?.email, 254).toLowerCase();
        const fullName = cleanText(payload?.full_name, 120);
        const roleCode = cleanText(payload?.role_code, 40);

        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
          return reply({ error: "Introduza um endereço de email válido." }, 400);
        }
        if (!fullName) return reply({ error: "O nome do membro é obrigatório." }, 400);
        if (!MANAGEABLE_ROLES.includes(roleCode)) {
          return reply({ error: "O perfil seleccionado não pode ser atribuído nesta fase." }, 400);
        }

        const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(
          email,
          { data: { full_name: fullName } },
        );

        if (inviteError) {
          return reply({ error: inviteError.message || "Não foi possível enviar o convite." }, 400);
        }

        const invitedUserId = invited.user?.id;
        if (!invitedUserId) {
          return reply({ error: "O convite foi processado, mas não foi devolvido um identificador de utilizador." }, 502);
        }

        const { error: profileError } = await admin.from("bi_profiles").insert({
          user_id: invitedUserId,
          full_name: fullName,
          role_code: roleCode,
          is_active: true,
        });

        if (profileError) {
          await admin.auth.admin.deleteUser(invitedUserId);
          return reply({
            error: "O convite não pôde ser associado ao perfil financeiro. O utilizador foi revertido; verifique os registos antes de reenviar.",
          }, 500);
        }

        return reply({ success: true, message: "Convite enviado e perfil criado." }, 201);
      }

      if (action === "update") {
        const userId = cleanText(payload?.user_id, 64);
        const patch: Record<string, unknown> = { updated_at: new Date().toISOString() };

        if (!userId) return reply({ error: "Identificador do utilizador em falta." }, 400);
        if (userId === ctx.userClaims?.id) {
          return reply({ error: "Não pode alterar o próprio perfil nesta operação." }, 400);
        }

        const { data: current, error: currentError } = await admin.from("bi_profiles")
          .select("user_id, role_code")
          .eq("user_id", userId)
          .maybeSingle();

        if (currentError) throw currentError;
        if (!current) return reply({ error: "Membro não encontrado." }, 404);
        if (!MANAGEABLE_ROLES.includes(current.role_code)) {
          return reply({ error: "Este perfil administrativo está protegido e não pode ser alterado nesta fase." }, 403);
        }

        if (payload?.role_code !== undefined) {
          const roleCode = cleanText(payload.role_code, 40);
          if (!MANAGEABLE_ROLES.includes(roleCode)) {
            return reply({ error: "O perfil seleccionado não pode ser atribuído nesta fase." }, 400);
          }
          patch.role_code = roleCode;
        }

        if (payload?.is_active !== undefined) {
          if (typeof payload.is_active !== "boolean") {
            return reply({ error: "O estado do membro é inválido." }, 400);
          }
          patch.is_active = payload.is_active;
        }

        if (payload?.full_name !== undefined) {
          const fullName = cleanText(payload.full_name, 120);
          if (!fullName) return reply({ error: "O nome não pode ficar vazio." }, 400);
          patch.full_name = fullName;
        }

        if (Object.keys(patch).length === 1) {
          return reply({ error: "Não foram indicadas alterações." }, 400);
        }

        const { error: updateError } = await admin.from("bi_profiles")
          .update(patch)
          .eq("user_id", userId);

        if (updateError) throw updateError;
        return reply({ success: true, message: "Perfil do membro actualizado." });
      }

      if (action === "set_role_permission") {
        const roleCode = cleanText(payload?.role_code, 40);
        const permissionCode = cleanText(payload?.permission_code, 120);
        const allowed = payload?.allowed;
        if (!MANAGEABLE_ROLES.includes(roleCode)) {
          return reply({ error: "Este cargo é protegido e não pode ser alterado nesta interface." }, 403);
        }
        if (!permissionCode || typeof allowed !== "boolean") {
          return reply({ error: "Cargo, permissão ou estado inválido." }, 400);
        }
        const [{ data: roleRow, error: roleError }, { data: permissionRow, error: permissionLookupError }] = await Promise.all([
          admin.from("bi_roles").select("code").eq("code", roleCode).maybeSingle(),
          admin.from("bi_permissions").select("code").eq("code", permissionCode).maybeSingle(),
        ]);
        if (roleError) throw roleError;
        if (permissionLookupError) throw permissionLookupError;
        if (!roleRow || !permissionRow) return reply({ error: "O cargo ou a permissão não existe." }, 404);
        if (allowed) {
          const { error } = await admin.from("bi_role_permissions")
            .upsert({ role_code: roleCode, permission_code: permissionCode }, {
              onConflict: "role_code,permission_code",
              ignoreDuplicates: true,
            });
          if (error) throw error;
        } else {
          const { error } = await admin.from("bi_role_permissions")
            .delete().eq("role_code", roleCode).eq("permission_code", permissionCode);
          if (error) throw error;
        }
        return reply({ success: true, action, role_code: roleCode, permission_code: permissionCode, allowed });
      }

      if (action === "set_user_permission") {
        const userId = cleanText(payload?.user_id, 64);
        const permissionCode = cleanText(payload?.permission_code, 120);
        const value = cleanText(payload?.value, 20);
        const actorId = ctx.userClaims?.id;
        if (!userId || !permissionCode || !["default", "allow", "deny"].includes(value)) {
          return reply({ error: "Utilizador, permissão ou valor inválido." }, 400);
        }
        if (!actorId || userId === actorId) {
          return reply({ error: "Não pode alterar as permissões individuais da própria conta." }, 403);
        }
        const [{ data: target, error: targetError }, { data: permissionRow, error: permissionLookupError }] = await Promise.all([
          admin.from("bi_profiles").select("user_id, role_code").eq("user_id", userId).maybeSingle(),
          admin.from("bi_permissions").select("code").eq("code", permissionCode).maybeSingle(),
        ]);
        if (targetError) throw targetError;
        if (permissionLookupError) throw permissionLookupError;
        if (!target || !permissionRow) return reply({ error: "O utilizador ou a permissão não existe." }, 404);
        if (!MANAGEABLE_ROLES.includes(target.role_code)) {
          return reply({ error: "As permissões individuais deste perfil administrativo estão protegidas." }, 403);
        }
        if (value === "default") {
          const { error } = await admin.from("bi_user_permissions")
            .delete().eq("user_id", userId).eq("permission_code", permissionCode);
          if (error) throw error;
        } else {
          const { error } = await admin.from("bi_user_permissions")
            .upsert({
              user_id: userId,
              permission_code: permissionCode,
              allowed: value === "allow",
              granted_by: actorId,
              updated_at: new Date().toISOString(),
            }, { onConflict: "user_id,permission_code" });
          if (error) throw error;
        }
        return reply({ success: true, action, user_id: userId, permission_code: permissionCode, value });
      }

      return reply({ error: "Acção não reconhecida." }, 400);
    } catch (error) {
      console.error("mtf-members-admin:", error);
      return reply({ error: "Ocorreu um erro interno ao processar a gestão de membros." }, 500);
    }
  }),
};
