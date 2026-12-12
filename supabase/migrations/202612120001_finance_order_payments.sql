-- MULT TRADE Finance: confirmação/rejeição de pagamentos originados em Tongas BBQ
-- Aplicar no Supabase SQL Editor. Não altera orders.status (estado do pedido/WhatsApp).

alter table public.finance_entries
  add column if not exists source_order_id uuid;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.finance_entries'::regclass
      and conname = 'finance_entries_source_order_id_fkey'
  ) then
    alter table public.finance_entries
      add constraint finance_entries_source_order_id_fkey
      foreign key (source_order_id) references public.orders(id) on delete restrict;
  end if;
end $$;

create unique index if not exists finance_entries_source_order_id_uidx
  on public.finance_entries(source_order_id)
  where source_order_id is not null;

create or replace function public.finance_process_order_payment(
  p_order_id uuid,
  p_action text,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_user uuid := auth.uid();
  v_order public.orders%rowtype;
  v_entry_id uuid;
  v_reason text;
begin
  if v_user is null then
    raise exception 'Sessão autenticada obrigatória.';
  end if;

  if p_action is null or p_action not in ('confirm', 'reject') then
    raise exception 'Acção inválida.';
  end if;

  if p_action = 'reject' then
    v_reason := nullif(btrim(coalesce(p_reason, '')), '');
    if v_reason is null then
      raise exception 'Indique o motivo da rejeição.';
    end if;
  end if;

  if not public.finance_has_permission('finance.entries.create') then
    raise exception 'Sem permissão para criar o registo financeiro.';
  end if;

  if p_action = 'confirm'
     and not public.finance_has_permission('finance.entries.confirm') then
    raise exception 'Sem permissão para confirmar pagamentos.';
  end if;

  if p_action = 'reject'
     and not public.finance_has_permission('finance.entries.cancel') then
    raise exception 'Sem permissão para rejeitar pagamentos.';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id
  for update;

  if not found then
    raise exception 'Encomenda não encontrada.';
  end if;

  if coalesce(v_order.payment_status, '') <> 'pending' then
    raise exception 'Este pagamento já não está pendente. Actualize a lista.';
  end if;

  if v_order.total is null or v_order.total <= 0 then
    raise exception 'O valor da encomenda é inválido.';
  end if;

  if exists (
    select 1 from public.finance_entries
    where source_order_id = p_order_id
  ) then
    raise exception 'Esta encomenda já possui um registo financeiro.';
  end if;

  insert into public.finance_entries
    (amount, description, received_by, created_by, status, source_order_id)
  values
    (
      v_order.total,
      'Tongas BBQ — Encomenda ' || coalesce(v_order.order_number, left(v_order.id::text, 8)),
      v_user,
      v_user,
      'pending',
      v_order.id
    )
  returning id into v_entry_id;

  if p_action = 'confirm' then
    update public.finance_entries
    set status = 'confirmed'
    where id = v_entry_id;

    update public.orders
    set payment_status = 'paid',
        updated_at = now()
    where id = p_order_id;

    return jsonb_build_object(
      'success', true,
      'action', 'confirmed',
      'order_id', p_order_id,
      'finance_entry_id', v_entry_id,
      'amount', v_order.total,
      'confirmed_by', v_user,
      'confirmed_at', now()
    );
  else
    update public.finance_entries
    set status = 'cancelled',
        cancellation_reason = v_reason
    where id = v_entry_id;

    update public.orders
    set payment_status = 'rejected',
        updated_at = now()
    where id = p_order_id;

    return jsonb_build_object(
      'success', true,
      'action', 'rejected',
      'order_id', p_order_id,
      'finance_entry_id', v_entry_id,
      'amount', v_order.total,
      'rejected_by', v_user,
      'reason', v_reason
    );
  end if;
end;
$function$;

revoke all on function public.finance_process_order_payment(uuid, text, text) from public;
revoke all on function public.finance_process_order_payment(uuid, text, text) from anon;
grant execute on function public.finance_process_order_payment(uuid, text, text) to authenticated;
