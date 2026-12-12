# MULT TRADE Finance — finalização técnica

## Ficheiros da entrega

- `index.html`: frontend com identidade empresarial, exportações, filtros de data, gestão de papéis e dupla confirmação.
- `supabase/migrations/20261212_01_identity_and_order_double_confirmation.sql`: identidade, bucket de logótipo, auditoria e RPCs da dupla confirmação.
- `supabase/migrations/20261212_02_governance_exports_and_roles.sql`: permissões, exportações, auditoria administrativa e regras de hierarquia.
- `supabase/functions/invite-user/index.ts`: convite seguro de colaboradores através da Auth Admin API.

## Ordem de aplicação no Supabase

Projeto: `dmpfqpipgxfgunhwcaty`.

1. Fazer backup.
2. No SQL Editor, executar integralmente a migração `20261212_01_identity_and_order_double_confirmation.sql`.
3. Confirmar sucesso.
4. Executar integralmente a migração `20261212_02_governance_exports_and_roles.sql`.
5. Se a primeira migração falhar, não executar a segunda. Guardar a mensagem de erro para revisão.

## Publicar a Edge Function

Com Supabase CLI autenticado:

```bash
supabase functions deploy invite-user --project-ref dmpfqpipgxfgunhwcaty
```

A função utiliza os secrets do servidor `SUPABASE_URL`, `SUPABASE_ANON_KEY` e `SUPABASE_SERVICE_ROLE_KEY`. Nunca colocar a service-role key no frontend, Vercel ou ficheiro index.html.

## Verificações de estrutura

Depois das migrações, executar:

```sql
select id, company_name, logo_url, logo_path, updated_at
from public.company_settings;

select column_name, data_type
from information_schema.columns
where table_schema='public'
  and table_name='orders'
  and column_name in ('whatsapp_confirmed_by','whatsapp_confirmed_at','whatsapp_confirmation_note')
order by column_name;

select routine_name
from information_schema.routines
where routine_schema='public'
  and routine_name in (
    'finance_confirm_order_whatsapp',
    'finance_confirm_order_payment',
    'record_report_export',
    'admin_assign_user_role',
    'admin_set_user_permission'
  )
order by routine_name;

select action, count(*)
from public.order_confirmation_audit
group by action
order by action;

select id, name, public, file_size_limit, allowed_mime_types
from storage.buckets
where id='company-branding';

select format, count(*)
from public.report_export_audit
group by format
order by format;
```

## Testes funcionais obrigatórios

### Identidade empresarial
1. Entrar com `technical_owner`.
2. Abrir Configurações → Identidade da empresa.
3. Alterar o nome e carregar PNG/JPG/WebP até 3 MB.
4. Guardar, atualizar a página e confirmar persistência no login, navegação e PDF.

### Dupla confirmação
1. Criar um pedido de teste.
2. Em Vendas, confirmar comercialmente via WhatsApp.
3. Confirmar que isso não altera `orders.status` nem contabiliza dinheiro.
4. Em Pagamentos, confirmar financeiramente o pedido.
5. Verificar uma única `finance_entries` com `source_order_id` e estado `confirmed`.
6. Tentar repetir a confirmação e confirmar que não há duplicação.
7. Verificar as duas ações em `order_confirmation_audit`.

### Exportações
1. Selecionar data inicial e final.
2. Exportar PDF e escolher “Guardar como PDF” na janela de impressão.
3. Exportar Excel e confirmar as folhas de resumo, tabelas e dados textuais dos gráficos.
4. Verificar o registo em `report_export_audit`.

### Administração
1. Publicar a Edge Function.
2. Convidar operador/financeiro.
3. Confirmar o email de convite e perfil criado.
4. Testar que apenas owner pode atribuir o papel director.
5. Testar que owner e director gerem papéis e permissões abaixo da sua autoridade.
6. Confirmar os registos de auditoria.

## Regras e limites

- `orders.status` continua a ser o estado operacional; a confirmação WhatsApp é guardada em campos separados.
- Só a confirmação financeira altera `payment_status` para paid e cria a entrada confirmada.
- O índice único em `finance_entries.source_order_id` impede duplicação.
- O papel finance recebe `finance.entries.create` e `finance.entries.confirm`, porque a RPC de confirmação cria a entrada e confirma-a. Isso também permite criar entradas manuais na interface atual; se isso não for desejado, a função/trigger deve ser refatorada antes de retirar a permissão.
- PDF é gerado pela janela de impressão do navegador. Excel é `.xls` SpreadsheetML compatível com Excel, não `.xlsx`.
- A identidade está preparada por instalação Supabase. Para clientes diferentes, usar projetos Supabase separados até existir isolamento multi-tenant completo.
- `technical_owner` mantém administração completa durante a implementação. As contas owner/director continuam por criar conforme o plano.
- Nenhuma migração foi executada no Supabase por esta entrega; a Edge Function também precisa de publicação.
