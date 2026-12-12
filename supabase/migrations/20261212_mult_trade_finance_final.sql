-- MULT TRADE Finance — migration de identidade empresarial, dupla confirmação e governação
-- Aplicar manualmente no Supabase SQL Editor depois de rever o backup.
-- Esta migração é aditiva: não substitui finance_entries_guard() nem altera o fluxo DEMO.
-- Pressupõe as funções/tabelas existentes: finance_has_permission(text), finance_is_admin(),
-- bi_profiles, bi_role_permissions, bi_user_permissions, orders e finance_entries.

begin;

-- 1. Confirmação comercial via WhatsApp, separada do estado operacional do pedido e do pagamento.
alter table public.orders
  add column if not exists whatsapp_confirmed_by uuid references auth.users(id),
  add column if not exists whatsapp_confirmed_at timestamptz,
  add column if not exists whatsapp_confirmation_note text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.orders'::regclass
      and conname = 'orders_whatsapp_confirmation_pair_chk'
  ) then
    alter table public.orders
      add constraint orders_whatsapp_confirmation_pair_chk
      check (
        (whatsapp_confirmed_by is null and whatsapp_confirmed_at is null)
        or
        (whatsapp_confirmed_by is not null and whatsapp_confirmed_at is not null)
      );
  end if;
end $$;

create index if not exists orders_whatsapp_confirmed_at_idx
  on public.orders (whatsapp_confirmed_at)
  where whatsapp_confirmed_at is not null;

-- 2. Permissões-base por papel.
-- owner e director continuam administradores via finance_is_admin().
-- O RPC de atribuição de papéis abaixo impõe a regra especial: só owner atribui director.
with desired(role_code, permission_code) as (
  values
    ('owner','dashboard.view'),
    ('owner','sales.view'),
    ('owner','orders.view'),
    ('owner','orders.whatsapp.view'),
    ('owner','orders.whatsapp.confirm'),
    ('owner','finance.view'),
    ('owner','finance.entries.view'),
    ('owner','finance.entries.create'),
    ('owner','finance.entries.confirm'),
    ('owner','finance.entries.cancel'),
    ('owner','finance.entries.cancel.confirmed'),
    ('owner','company.identity.view'),
    ('owner','company.identity.manage'),
    ('owner','reports.view'),
    ('owner','reports.export.pdf'),
    ('owner','reports.export.excel'),
    ('owner','finance.export'),
    ('owner','admin.audit.view'),
    ('owner','users.view'),
    ('owner','users.create'),
    ('owner','users.update'),
    ('owner','users.deactivate'),
    ('owner','users.roles.assign'),
    ('owner','users.permissions.manage'),
    ('owner','roles.view'),
    ('owner','roles.permissions.manage'),

    ('director','dashboard.view'),
    ('director','sales.view'),
    ('director','orders.view'),
    ('director','orders.whatsapp.view'),
    ('director','orders.whatsapp.confirm'),
    ('director','finance.view'),
    ('director','finance.entries.view'),
    ('director','finance.entries.create'),
    ('director','finance.entries.confirm'),
    ('director','finance.entries.cancel'),
    ('director','finance.entries.cancel.confirmed'),
    ('director','company.identity.view'),
    ('director','company.identity.manage'),
    ('director','reports.view'),
    ('director','reports.export.pdf'),
    ('director','reports.export.excel'),
    ('director','finance.export'),
    ('director','admin.audit.view'),
    ('director','users.view'),
    ('director','users.create'),
    ('director','users.update'),
    ('director','users.deactivate'),
    ('director','users.roles.assign'),
    ('director','users.permissions.manage'),
    ('director','roles.view'),
    ('director','roles.permissions.manage'),

    ('operator','dashboard.view'),
    ('operator','sales.view'),
    ('operator','orders.view'),
    ('operator','orders.whatsapp.view'),
    ('operator','orders.whatsapp.confirm'),
    ('operator','reports.view'),
    ('operator','reports.export.pdf'),
    ('operator','reports.export.excel'),

    ('finance','dashboard.view'),
    ('finance','sales.view'),
    ('finance','finance.view'),
    ('finance','finance.entries.view'),
    ('finance','finance.entries.create'),
    ('finance','finance.entries.confirm'),
    ('finance','reports.view'),
    ('finance','reports.export.pdf'),
    ('finance','reports.export.excel'),
    ('finance','finance.export'),

    ('technical_support','sales.view')
)
insert into public.bi_role_permissions(role_code, permission_code)
select d.role_code, d.permission_code
from desired d
where not exists (
  select 1 from public.bi_role_permissions x
  where x.role_code = d.role_code
    and x.permission_code = d.permission_code
);

-- A equipa administrativa precisa de ler os perfis para gerir colaboradores.
drop policy if exists bi_profiles_admin_read on public.bi_profiles;
create policy bi_profiles_admin_read
on public.bi_profiles
for select
to authenticated
using (public.finance_is_admin());

-- 3. Função controlada para registar a confirmação comercial.
create or replace function public.finance_confirm_order_whatsapp(
  p_order_id uuid,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_actor uuid := auth.uid();
  v_status text;
  v_confirmed_at timestamptz;
  v_confirmed_by uuid;
begin
  if v_actor is null then
    raise exception 'Autenticação obrigatória.';
  end if;

  if not public.finance_has_permission('orders.whatsapp.confirm') then
    raise exception 'Sem permissão para confirmar pedidos via WhatsApp.';
  end if;

  select status, whatsapp_confirmed_at, whatsapp_confirmed_by
    into v_status, v_confirmed_at, v_confirmed_by
  from public.orders
  where id = p_order_id
  for update;

  if not found then
    raise exception 'Pedido não encontrado.';
  end if;

  if v_status = 'cancelled' then
    raise exception 'Não é possível confirmar comercialmente um pedido cancelado.';
  end if;

  if v_confirmed_at is not null then
    return jsonb_build_object(
      'ok', true,
      'already_confirmed', true,
      'order_id', p_order_id,
      'confirmed_by', v_confirmed_by,
      'confirmed_at', v_confirmed_at
    );
  end if;

  update public.orders
  set whatsapp_confirmed_by = v_actor,
      whatsapp_confirmed_at = now(),
      whatsapp_confirmation_note = nullif(btrim(p_note), ''),
      updated_at = now()
  where id = p_order_id;

  return jsonb_build_object(
    'ok', true,
    'already_confirmed', false,
    'order_id', p_order_id,
    'confirmed_by', v_actor,
    'confirmed_at', now()
  );
end;
$$;

revoke all on function public.finance_confirm_order_whatsapp(uuid, text) from public;
grant execute on function public.finance_confirm_order_whatsapp(uuid, text) to authenticated;

-- 4. Impedir confirmação financeira de uma entrada ligada a pedido ainda não confirmado no WhatsApp.
-- A função original finance_entries_guard() permanece intacta.
create or replace function public.finance_entries_require_whatsapp_confirmation()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_whatsapp_confirmed_at timestamptz;
  v_whatsapp_confirmed_by uuid;
begin
  if new.status = 'confirmed'
     and old.status is distinct from new.status
     and new.source_order_id is not null then
    select whatsapp_confirmed_at, whatsapp_confirmed_by
      into v_whatsapp_confirmed_at, v_whatsapp_confirmed_by
    from public.orders
    where id = new.source_order_id;

    if not found
       or v_whatsapp_confirmed_at is null
       or v_whatsapp_confirmed_by is null then
      raise exception 'Confirmação financeira bloqueada: o pedido ainda não foi confirmado via WhatsApp.';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists finance_entries_require_whatsapp_trigger
  on public.finance_entries;

create trigger finance_entries_require_whatsapp_trigger
before update of status on public.finance_entries
for each row
execute function public.finance_entries_require_whatsapp_confirmation();

-- 5. Wrapper explícito usado pelo frontend para a segunda confirmação.
-- Delega para a função já existente, preservando a regra de criação/confirmacão e a chave única source_order_id.
create or replace function public.finance_confirm_order_payment(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null then
    raise exception 'Autenticação obrigatória.';
  end if;

  if not public.finance_has_permission('finance.entries.create')
     or not public.finance_has_permission('finance.entries.confirm') then
    raise exception 'Sem permissão para confirmar financeiramente este pedido.';
  end if;

  v_result := public.finance_process_order_payment(p_order_id, 'confirm', null)::jsonb;
  return v_result;
end;
$$;

revoke all on function public.finance_confirm_order_payment(uuid) from public;
grant execute on function public.finance_confirm_order_payment(uuid) to authenticated;

-- 6. Política de leitura dos pedidos para o papel comercial e para o financeiro.
drop policy if exists orders_select_for_orders_permission on public.orders;
create policy orders_select_for_orders_permission
on public.orders
for select
to authenticated
using (
  public.finance_has_permission('orders.view')
  or public.finance_has_permission('finance.view')
);

-- 7. Identidade empresarial partilhada por todos os utilizadores desta instalação.
-- Para vender o produto a várias empresas com segurança, cada cliente deve ter o seu próprio projeto Supabase.
create table if not exists public.company_settings (
  id boolean primary key default true check (id = true),
  company_name text not null default 'MULT TRADE',
  logo_url text,
  logo_path text,
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);

insert into public.company_settings(id, company_name)
values (true, 'MULT TRADE')
on conflict (id) do nothing;

alter table public.company_settings enable row level security;

drop policy if exists company_settings_read_authenticated on public.company_settings;
create policy company_settings_read_public_brand
on public.company_settings
for select
to anon, authenticated
using (true);

drop policy if exists company_settings_insert_manager on public.company_settings;
create policy company_settings_insert_manager
on public.company_settings
for insert
to authenticated
with check (public.finance_has_permission('company.identity.manage'));

drop policy if exists company_settings_update_manager on public.company_settings;
create policy company_settings_update_manager
on public.company_settings
for update
to authenticated
using (public.finance_has_permission('company.identity.manage'))
with check (public.finance_has_permission('company.identity.manage'));

grant select on public.company_settings to anon, authenticated;
grant insert, update on public.company_settings to authenticated;
revoke delete on public.company_settings from authenticated;

-- 8. Bucket público apenas para a imagem de marca (não guardar documentos ou dados financeiros neste bucket).
insert into storage.buckets(id, name, public)
values ('company-branding', 'company-branding', true)
on conflict (id) do update set public = true;

drop policy if exists company_branding_upload_manager on storage.objects;
create policy company_branding_upload_manager
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'company-branding'
  and public.finance_has_permission('company.identity.manage')
);

drop policy if exists company_branding_update_manager on storage.objects;
create policy company_branding_update_manager
on storage.objects
for update
to authenticated
using (
  bucket_id = 'company-branding'
  and public.finance_has_permission('company.identity.manage')
)
with check (
  bucket_id = 'company-branding'
  and public.finance_has_permission('company.identity.manage')
);

drop policy if exists company_branding_delete_manager on storage.objects;
create policy company_branding_delete_manager
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'company-branding'
  and public.finance_has_permission('company.identity.manage')
);

-- 9. Auditoria de exportações de relatórios.
create table if not exists public.report_export_audit (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id),
  report_name text not null,
  format text not null check (format in ('pdf', 'excel')),
  start_date date,
  end_date date,
  created_at timestamptz not null default now(),
  constraint report_export_date_range_chk
    check (start_date is null or end_date is null or end_date >= start_date)
);

alter table public.report_export_audit enable row level security;

drop policy if exists report_export_audit_read_admin on public.report_export_audit;
create policy report_export_audit_read_admin
on public.report_export_audit
for select
to authenticated
using (public.finance_has_permission('admin.audit.view'));

grant select on public.report_export_audit to authenticated;

create or replace function public.record_report_export(
  p_report_name text,
  p_format text,
  p_start_date date default null,
  p_end_date date default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_format text := lower(coalesce(p_format, ''));
begin
  if auth.uid() is null then
    raise exception 'Autenticação obrigatória.';
  end if;

  if v_format not in ('pdf', 'excel') then
    raise exception 'Formato de exportação inválido.';
  end if;

  if not public.finance_has_permission('reports.export.' || v_format) then
    raise exception 'Sem permissão para exportar este relatório.';
  end if;

  if p_start_date is not null and p_end_date is not null and p_end_date < p_start_date then
    raise exception 'O período final não pode ser anterior ao período inicial.';
  end if;

  insert into public.report_export_audit(user_id, report_name, format, start_date, end_date)
  values (auth.uid(), left(coalesce(nullif(btrim(p_report_name), ''), 'Relatório geral'), 160), v_format, p_start_date, p_end_date);

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.record_report_export(text, text, date, date) from public;
grant execute on function public.record_report_export(text, text, date, date) to authenticated;

-- 10. Auditoria de alterações de papéis e permissões individuais.
create table if not exists public.admin_role_change_audit (
  id bigint generated always as identity primary key,
  actor_user_id uuid not null references auth.users(id),
  target_user_id uuid not null references auth.users(id),
  previous_role text,
  new_role text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.admin_user_permission_audit (
  id bigint generated always as identity primary key,
  actor_user_id uuid not null references auth.users(id),
  target_user_id uuid not null references auth.users(id),
  permission_code text not null,
  previous_allowed boolean,
  new_allowed boolean not null,
  created_at timestamptz not null default now()
);

alter table public.admin_role_change_audit enable row level security;
alter table public.admin_user_permission_audit enable row level security;

drop policy if exists admin_role_change_audit_read on public.admin_role_change_audit;
create policy admin_role_change_audit_read
on public.admin_role_change_audit for select to authenticated
using (public.finance_has_permission('admin.audit.view'));

drop policy if exists admin_user_permission_audit_read on public.admin_user_permission_audit;
create policy admin_user_permission_audit_read
on public.admin_user_permission_audit for select to authenticated
using (public.finance_has_permission('admin.audit.view'));

grant select on public.admin_role_change_audit, public.admin_user_permission_audit to authenticated;

-- Apenas utilizadores existentes em bi_profiles podem receber um papel por este RPC.
-- A criação/invite de contas Auth deve ser feita por fluxo administrativo seguro (Edge Function/Admin API), nunca com service_role no browser.
create or replace function public.admin_assign_user_role(
  p_user_id uuid,
  p_role_code text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_actor uuid := auth.uid();
  v_actor_role text;
  v_target_role text;
  v_new_role text := lower(btrim(coalesce(p_role_code, '')));
begin
  if v_actor is null then raise exception 'Autenticação obrigatória.'; end if;

  select role_code into v_actor_role
  from public.bi_profiles
  where user_id = v_actor and is_active = true;

  if v_actor_role not in ('owner', 'director', 'technical_owner') then
    raise exception 'Sem autoridade para gerir papéis.';
  end if;

  if v_new_role not in ('owner','director','operator','finance','technical_owner','technical_support') then
    raise exception 'Papel inválido.';
  end if;

  if v_new_role = 'owner' then
    raise exception 'O papel owner é único e não pode ser atribuído por este procedimento.';
  end if;

  if v_new_role = 'director' and v_actor_role <> 'owner' then
    raise exception 'Apenas o proprietário pode atribuir o papel director.';
  end if;

  select role_code into v_target_role
  from public.bi_profiles
  where user_id = p_user_id
  for update;

  if not found then raise exception 'Perfil do utilizador não encontrado.'; end if;

  if v_target_role = 'owner' then
    raise exception 'O perfil e os poderes do proprietário não podem ser alterados por este procedimento.';
  end if;

  if v_target_role = 'director' and v_actor_role <> 'owner' then
    raise exception 'Só o proprietário pode alterar os poderes administrativos do diretor.';
  end if;

  if v_actor_role = 'director' and v_new_role in ('owner','director','technical_owner') then
    raise exception 'O diretor só pode atribuir papéis operacionais e de suporte.';
  end if;

  if v_actor_role = 'technical_owner' and v_new_role in ('owner','director','technical_owner') then
    raise exception 'A conta técnica não pode atribuir papéis de autoridade empresarial.';
  end if;

  update public.bi_profiles
  set role_code = v_new_role, updated_at = now()
  where user_id = p_user_id;

  insert into public.admin_role_change_audit(actor_user_id,target_user_id,previous_role,new_role)
  values(v_actor,p_user_id,v_target_role,v_new_role);

  return jsonb_build_object('ok',true,'user_id',p_user_id,'previous_role',v_target_role,'new_role',v_new_role);
end;
$$;

revoke all on function public.admin_assign_user_role(uuid, text) from public;
grant execute on function public.admin_assign_user_role(uuid, text) to authenticated;

create or replace function public.admin_set_user_permission(
  p_user_id uuid,
  p_permission_code text,
  p_allowed boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_actor uuid := auth.uid();
  v_actor_role text;
  v_target_role text;
  v_previous boolean;
  v_permission text := btrim(coalesce(p_permission_code, ''));
begin
  if v_actor is null then raise exception 'Autenticação obrigatória.'; end if;
  if v_permission = '' or p_allowed is null then raise exception 'Permissão e estado são obrigatórios.'; end if;

  select role_code into v_actor_role
  from public.bi_profiles
  where user_id = v_actor and is_active = true;

  if v_actor_role not in ('owner','director','technical_owner') then
    raise exception 'Sem autoridade para gerir permissões individuais.';
  end if;

  select role_code into v_target_role
  from public.bi_profiles
  where user_id = p_user_id
  for update;

  if not found then raise exception 'Perfil do utilizador não encontrado.'; end if;
  if v_target_role = 'owner' then
    raise exception 'As permissões do proprietário não podem ser alteradas por este procedimento.';
  end if;
  if v_target_role = 'director' and v_actor_role <> 'owner' then
    raise exception 'Só o proprietário pode alterar as permissões administrativas do diretor.';
  end if;
  if v_actor_role in ('director','technical_owner') and v_target_role in ('owner','director','technical_owner') then
    raise exception 'Só o proprietário pode alterar os poderes administrativos do diretor.';
  end if;

  select allowed into v_previous
  from public.bi_user_permissions
  where user_id = p_user_id and permission_code = v_permission;

  delete from public.bi_user_permissions
  where user_id = p_user_id and permission_code = v_permission;

  insert into public.bi_user_permissions(user_id,permission_code,allowed,granted_by,updated_at)
  values(p_user_id,v_permission,p_allowed,v_actor,now());

  insert into public.admin_user_permission_audit(actor_user_id,target_user_id,permission_code,previous_allowed,new_allowed)
  values(v_actor,p_user_id,v_permission,v_previous,p_allowed);

  return jsonb_build_object('ok',true,'user_id',p_user_id,'permission_code',v_permission,'allowed',p_allowed);
end;
$$;

revoke all on function public.admin_set_user_permission(uuid, text, boolean) from public;
grant execute on function public.admin_set_user_permission(uuid, text, boolean) to authenticated;

commit;

-- NOTAS DE ENTREGA:
-- 1) Esta migração não cria utilizadores Auth; isso exige convite seguro/Admin API no servidor.
-- 2) O technical_owner continua administrador enquanto finance_is_admin() o incluir.
-- 3) A função existente finance_entries_guard() não foi substituída.
-- 4) A confirmação WhatsApp não altera orders.status nem orders.payment_status.
-- 5) finance_process_order_payment só poderá confirmar uma entrada de pedido depois da confirmação WhatsApp,
--    porque o trigger finance_entries_require_whatsapp_trigger bloqueia a transição anterior.
