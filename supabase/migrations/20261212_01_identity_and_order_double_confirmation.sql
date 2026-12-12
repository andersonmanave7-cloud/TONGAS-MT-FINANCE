-- ATENÇÃO: MIGRAÇÃO OBSOLETA — NÃO EXECUTAR.
-- Esta versão foi substituída por supabase/migrations/20261212_mult_trade_finance_final.sql.
-- As duas versões definem funções com tipos de retorno incompatíveis; executar ambas causa conflito.
-- Mantida apenas como histórico de desenvolvimento. Aplique somente a migração final indicada acima.

-- MULT TRADE Finance — finalização da identidade empresarial e dupla confirmação
-- Aplicar apenas depois de rever o esquema atual. Idempotente para reexecução controlada.
-- Não altera orders.status, não introduz despesas/saídas e não modifica dados DEMO.

begin;

-- 1) Identidade da instalação (cada instalação Supabase mantém a sua própria marca).
create table if not exists public.company_settings (
  id boolean primary key default true check (id is true),
  company_name text not null default 'MULT TRADE',
  logo_url text,
  logo_path text,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

alter table public.company_settings enable row level security;

drop policy if exists company_settings_read on public.company_settings;
create policy company_settings_read
on public.company_settings for select to authenticated
using (
  public.finance_is_admin()
  or public.finance_has_permission('company.identity.view')
);

drop policy if exists company_settings_insert on public.company_settings;
create policy company_settings_insert
on public.company_settings for insert to authenticated
with check (
  public.finance_is_admin()
  or public.finance_has_permission('company.identity.manage')
);

drop policy if exists company_settings_update on public.company_settings;
create policy company_settings_update
on public.company_settings for update to authenticated
using (
  public.finance_is_admin()
  or public.finance_has_permission('company.identity.manage')
)
with check (
  public.finance_is_admin()
  or public.finance_has_permission('company.identity.manage')
);

insert into public.company_settings (id, company_name)
values (true, 'MULT TRADE')
on conflict (id) do nothing;

-- O logótipo é público para poder aparecer no login, navegação e documentos.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('company-branding', 'company-branding', true, 3145728,
        array['image/png','image/jpeg','image/webp'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists company_branding_read on storage.objects;
create policy company_branding_read
on storage.objects for select to public
using (bucket_id = 'company-branding');

drop policy if exists company_branding_insert on storage.objects;
create policy company_branding_insert
on storage.objects for insert to authenticated
with check (
  bucket_id = 'company-branding'
  and (public.finance_is_admin()
       or public.finance_has_permission('company.identity.manage'))
);

drop policy if exists company_branding_update on storage.objects;
create policy company_branding_update
on storage.objects for update to authenticated
using (
  bucket_id = 'company-branding'
  and (public.finance_is_admin()
       or public.finance_has_permission('company.identity.manage'))
)
with check (
  bucket_id = 'company-branding'
  and (public.finance_is_admin()
       or public.finance_has_permission('company.identity.manage'))
);

drop policy if exists company_branding_delete on storage.objects;
create policy company_branding_delete
on storage.objects for delete to authenticated
using (
  bucket_id = 'company-branding'
  and (public.finance_is_admin()
       or public.finance_has_permission('company.identity.manage'))
);

-- 2) Campos separados para confirmação comercial via WhatsApp.
-- Não alterar orders.status: estado operacional e confirmação financeira são independentes.
alter table public.orders
  add column if not exists whatsapp_confirmed_by uuid references auth.users(id) on delete set null,
  add column if not exists whatsapp_confirmed_at timestamptz,
  add column if not exists whatsapp_confirmation_note text;

-- 3) Auditoria imutável das duas etapas de confirmação.
create table if not exists public.order_confirmation_audit (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  action text not null check (action in ('whatsapp_confirmed','finance_confirmed')),
  actor_id uuid not null references auth.users(id) on delete restrict,
  occurred_at timestamptz not null default now(),
  details jsonb not null default '{}'::jsonb
);

create index if not exists order_confirmation_audit_order_idx
  on public.order_confirmation_audit(order_id, occurred_at desc);

alter table public.order_confirmation_audit enable row level security;

drop policy if exists order_confirmation_audit_read on public.order_confirmation_audit;
create policy order_confirmation_audit_read
on public.order_confirmation_audit for select to authenticated
using (
  public.finance_is_admin()
  or public.finance_has_permission('admin.audit.view')
  or public.finance_has_permission('orders.whatsapp.view')
);

-- Não há policies de INSERT/UPDATE/DELETE para utilizadores: apenas as funções SECURITY DEFINER escrevem.

-- Garantir no máximo uma entrada financeira por pedido.
create unique index if not exists finance_entries_source_order_id_uidx
  on public.finance_entries(source_order_id)
  where source_order_id is not null;

-- 4) Primeira confirmação: comercial/WhatsApp. Não cria nem confirma dinheiro.
create or replace function public.finance_confirm_order_whatsapp(
  p_order_id uuid,
  p_note text default null
)
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor uuid := auth.uid();
  v_confirmed_at timestamptz;
begin
  if v_actor is null then
    raise exception 'Sessão autenticada obrigatória.';
  end if;

  if not (public.finance_is_admin()
          or public.finance_has_permission('orders.whatsapp.confirm')) then
    raise exception 'Sem permissão para confirmar pedidos via WhatsApp.';
  end if;

  perform 1
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    raise exception 'Pedido não encontrado.';
  end if;

  select whatsapp_confirmed_at
    into v_confirmed_at
    from public.orders
   where id = p_order_id;

  if v_confirmed_at is not null then
    raise exception 'Este pedido já tem confirmação WhatsApp.';
  end if;

  v_confirmed_at := now();

  update public.orders
     set whatsapp_confirmed_by = v_actor,
         whatsapp_confirmed_at = v_confirmed_at,
         whatsapp_confirmation_note = nullif(trim(coalesce(p_note,'')), '')
   where id = p_order_id;

  insert into public.order_confirmation_audit(order_id, action, actor_id, occurred_at, details)
  values (p_order_id, 'whatsapp_confirmed', v_actor, v_confirmed_at,
          jsonb_build_object('note', nullif(trim(coalesce(p_note,'')), '')));

  return v_confirmed_at;
end;
$$;

-- 5) Segunda confirmação: só depois da confirmação WhatsApp.
-- Cria uma única finance_entry e confirma-a na mesma transação.
create or replace function public.finance_confirm_order_payment(
  p_order_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor uuid := auth.uid();
  v_order public.orders%rowtype;
  v_entry_id uuid;
  v_amount numeric;
begin
  if v_actor is null then
    raise exception 'Sessão autenticada obrigatória.';
  end if;

  if not (public.finance_is_admin()
          or public.finance_has_permission('finance.entries.create')) then
    raise exception 'Sem permissão para criar entradas financeiras.';
  end if;

  if not (public.finance_is_admin()
          or public.finance_has_permission('finance.entries.confirm')) then
    raise exception 'Sem permissão para confirmar entradas financeiras.';
  end if;

  select *
    into v_order
    from public.orders
   where id = p_order_id
   for update;

  if not found then
    raise exception 'Pedido não encontrado.';
  end if;

  if v_order.whatsapp_confirmed_at is null
     or v_order.whatsapp_confirmed_by is null then
    raise exception 'Confirme primeiro o pedido comercialmente via WhatsApp.';
  end if;

  if coalesce(v_order.payment_status, 'pending') <> 'pending' then
    raise exception 'O estado financeiro deste pedido já foi processado.';
  end if;

  v_amount := coalesce(v_order.total, 0);

  if v_amount <= 0 then
    raise exception 'O total do pedido deve ser superior a zero.';
  end if;

  insert into public.finance_entries
    (amount, description, received_by, created_by, status, source_order_id)
  values
    (v_amount,
     'Pedido ' || coalesce(v_order.order_number::text, p_order_id::text),
     v_actor, v_actor, 'pending', p_order_id)
  returning id into v_entry_id;

  update public.finance_entries
     set status = 'confirmed',
         confirmed_by = v_actor,
         confirmed_at = now(),
         updated_at = now()
   where id = v_entry_id
     and status = 'pending';

  if not found then
    raise exception 'Não foi possível confirmar a entrada financeira.';
  end if;

  update public.orders
     set payment_status = 'paid'
   where id = p_order_id;

  insert into public.order_confirmation_audit(order_id, action, actor_id, occurred_at, details)
  values (p_order_id, 'finance_confirmed', v_actor, now(),
          jsonb_build_object('finance_entry_id', v_entry_id, 'amount', v_amount));

  return v_entry_id;
exception
  when unique_violation then
    raise exception 'Este pedido já possui uma entrada financeira. Não foi criada uma duplicação.';
end;
$$;

revoke all on function public.finance_confirm_order_whatsapp(uuid, text) from public;
revoke all on function public.finance_confirm_order_payment(uuid) from public;
grant execute on function public.finance_confirm_order_whatsapp(uuid, text) to authenticated;
grant execute on function public.finance_confirm_order_payment(uuid) to authenticated;

commit;

-- Após aplicar: testar primeiro com technical_owner. Antes da entrega, atribuir
-- orders.whatsapp.confirm / orders.whatsapp.view e company.identity.view/manage
-- aos papéis apropriados na matriz bi_permissions/bi_role_permissions já existente.
