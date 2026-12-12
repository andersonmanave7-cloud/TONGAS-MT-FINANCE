# MULT TRADE Finance — finalização técnica

## O que foi preparado

- Identidade empresarial por instalação: nome, URL/caminho do logótipo, atualização e leitura através de `company_settings`.
- Bucket `company-branding` com limite de 3 MB e tipos PNG/JPEG/WebP.
- Campos de confirmação WhatsApp em `orders`, separados do estado operacional e do estado de pagamento.
- Auditoria das ações `whatsapp_confirmed` e `finance_confirmed`.
- RPC `finance_confirm_order_whatsapp(uuid,text)`: regista apenas a confirmação comercial; não cria entrada financeira.
- RPC `finance_confirm_order_payment(uuid)`: exige confirmação WhatsApp anterior, cria uma única entrada e confirma-a na mesma transação.
- Frontend ligado às duas RPCs; a fila financeira apresenta apenas pedidos já confirmados via WhatsApp e ainda pendentes financeiramente.
- DEMO e dados fictícios não são alterados por esta migração.

## Ficheiros

- `index.html`: frontend no branch de trabalho.
- `supabase/migrations/20261212_01_identity_and_order_double_confirmation.sql`: migração SQL preparada.

## Aplicação controlada

1. Abrir o projeto Supabase correto: `dmpfqpipgxfgunhwcaty`.
2. Abrir SQL Editor e executar o conteúdo completo da migração.
3. Confirmar que não houve erro na execução.
4. Verificar as estruturas e funções:

```sql
select id, company_name, logo_url, logo_path, updated_at
from public.company_settings;

select column_name, data_type
from information_schema.columns
where table_schema = 'public'
  and table_name = 'orders'
  and column_name in ('whatsapp_confirmed_by','whatsapp_confirmed_at','whatsapp_confirmation_note')
order by column_name;

select routine_name
from information_schema.routines
where routine_schema = 'public'
  and routine_name in ('finance_confirm_order_whatsapp','finance_confirm_order_payment');

select action, count(*)
from public.order_confirmation_audit
group by action
order by action;

select id, name, public
from storage.buckets
where id = 'company-branding';
```

## Testes funcionais obrigatórios

Fazer primeiro com a conta `technical_owner`, que deve manter acesso administrativo durante a implementação.

1. Abrir Definições → Identidade da empresa.
2. Guardar o nome MULT TRADE sem logótipo.
3. Carregar PNG/JPG/WebP até 3 MB, pré-visualizar e guardar.
4. Recarregar a aplicação e confirmar que o nome e o logótipo continuam visíveis.
5. Abrir Vendas e confirmar via WhatsApp um pedido de teste.
6. Confirmar que o pedido aparece na fila financeira, sem entrar ainda nos totais financeiros confirmados.
7. Confirmar financeiramente esse pedido em Pagamentos.
8. Confirmar que aparece uma única `finance_entries` com `source_order_id` do pedido e estado `confirmed`.
9. Tentar repetir a confirmação financeira: deve ser recusada e não pode criar duplicação.
10. Verificar as duas ações em `order_confirmation_audit`.

## Permissões ainda a atribuir na matriz existente

A migração protege as operações com as funções `finance_is_admin()` e `finance_has_permission()`. Não atribui automaticamente permissões aos papéis operacionais, para não alterar a matriz sem aprovação.

Códigos usados:
- `company.identity.view`
- `company.identity.manage`
- `orders.whatsapp.confirm`
- `orders.whatsapp.view`
- `admin.audit.view`
- `finance.entries.create`
- `finance.entries.confirm`

Owner, director e technical_owner conservam o acesso administrativo que já é reconhecido por `finance_is_admin()`. Não criar agora contas owner/director nem limitar technical_owner.

## Limites desta entrega

- A migração ainda precisa de ser executada e validada no Supabase.
- A atribuição das permissões aos papéis operacionais depende da matriz real de `bi_permissions` e `bi_role_permissions`; não foi inventada.
- A aplicação precisa de ser aberta no preview Vercel para teste real. A inspeção do código no GitHub não equivale a teste no browser.
- Cada cliente/empresa deve usar a sua própria instalação Supabase e bucket para manter a identidade e os dados isolados.
