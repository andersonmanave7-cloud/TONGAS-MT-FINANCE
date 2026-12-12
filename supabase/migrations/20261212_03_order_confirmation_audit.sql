-- MULT TRADE Finance — auditoria das confirmações WhatsApp e financeiras
-- Aplicar DEPOIS das migrações 20261212_01_identity_and_order_double_confirmation.sql
-- e 20261212_02_governance_exports_and_roles.sql.
-- A migração principal cria as colunas e as funções; esta migração acrescenta
-- um registo de auditoria automático sem substituir finance_entries_guard().

begin;

create table if not exists public.order_confirmation_audit (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  action text not null check (action in ('whatsapp_confirmed', 'finance_confirmed')),
  actor_id uuid not null references auth.users(id) on delete restrict,
  occurred_at timestamptz not null default now(),
  details jsonb not null default '{}'::jsonb,
  constraint order_confirmation_audit_order_action_uk unique (order_id, action)
);

create index if not exists order_confirmation_audit_order_idx
  on public.order_confirmation_audit (order_id, occurred_at desc);

alter table public.order_confirmation_audit enable row level security;

drop policy if exists order_confirmation_audit_read on public.order_confirmation_audit;
create policy order_confirmation_audit_read
on public.order_confirmation_audit
for select
to authenticated
using (
  public.finance_is_admin()
  or public.finance_has_permission('admin.audit.view')
  or public.finance_has_permission('orders.whatsapp.view')
);

grant select on public.order_confirmation_audit to authenticated;
revoke insert, update, delete on public.order_confirmation_audit from anon, authenticated;

-- Regista a confirmação comercial quando a função segura atualiza o pedido.
create or replace function public.audit_order_whatsapp_confirmation()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if old.whatsapp_confirmed_at is null
     and new.whatsapp_confirmed_at is not null
     and new.whatsapp_confirmed_by is not null then
    insert into public.order_confirmation_audit
      (order_id, action, actor_id, occurred_at, details)
    values
      (new.id, 'whatsapp_confirmed', new.whatsapp_confirmed_by,
       new.whatsapp_confirmed_at,
       jsonb_build_object('note', new.whatsapp_confirmation_note))
    on conflict (order_id, action) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists order_confirmation_audit_whatsapp_trigger on public.orders;
create trigger order_confirmation_audit_whatsapp_trigger
after update of whatsapp_confirmed_at on public.orders
for each row
when (old.whatsapp_confirmed_at is null and new.whatsapp_confirmed_at is not null)
execute function public.audit_order_whatsapp_confirmation();

-- Regista a confirmação financeira quando uma entrada ligada a pedido passa a confirmed.
-- A trigger de proteção WhatsApp criada na migração principal continua a executar antes desta.
create or replace function public.audit_order_finance_confirmation()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_actor uuid := coalesce(new.confirmed_by, auth.uid());
begin
  if old.status is distinct from new.status
     and new.status = 'confirmed'
     and new.source_order_id is not null
     and v_actor is not null then
    insert into public.order_confirmation_audit
      (order_id, action, actor_id, occurred_at, details)
    values
      (new.source_order_id, 'finance_confirmed', v_actor,
       coalesce(new.confirmed_at, now()),
       jsonb_build_object('finance_entry_id', new.id, 'amount', new.amount))
    on conflict (order_id, action) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists order_confirmation_audit_finance_trigger on public.finance_entries;
create trigger order_confirmation_audit_finance_trigger
after update of status on public.finance_entries
for each row
when (old.status is distinct from new.status and new.status = 'confirmed')
execute function public.audit_order_finance_confirmation();

commit;

-- Verificação pós-aplicação:
-- select action, count(*) from public.order_confirmation_audit group by action;
-- A tabela começa vazia; só regista novas confirmações após a instalação da trigger.
