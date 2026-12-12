# MULT TRADE Finance — guia de instalação e validação

Projeto Supabase: `dmpfqpipgxfgunhwcaty`

## Antes de começar

- Fazer backup do projeto e confirmar que existe um caminho de recuperação.
- Confirmar que a conta técnica consegue entrar.
- Não criar ainda contas owner/director antes da fase de entrega acordada.
- Não alterar `main` até terminar os testes do branch de trabalho.

## Aplicar as migrações pela ordem

No Supabase → SQL Editor, executar cada ficheiro completo e confirmar sucesso antes de avançar:

1. `supabase/migrations/20261212_01_identity_and_order_double_confirmation.sql`
2. `supabase/migrations/20261212_02_governance_exports_and_roles.sql`
3. `supabase/migrations/20261212_03_order_confirmation_audit.sql`

Se uma migração falhar, parar. Guardar a mensagem integral e não executar a migração seguinte.

## Publicar Edge Function de convites

Com Supabase CLI autenticado:

```bash
supabase functions deploy invite-user --project-ref dmpfqpipgxfgunhwcaty
```

A função utiliza secrets do servidor: `SUPABASE_URL`, `SUPABASE_ANON_KEY` e `SUPABASE_SERVICE_ROLE_KEY`. Nunca inserir a service-role key no frontend.

## Consultas de verificação

Executar depois das três migrações:

```sql
select id, company_name, logo_url, logo_path, updated_at
from public.company_settings;

select column_name, data_type
from information_schema.columns
where table_schema='public'
  and table_name='orders'
  and column_name in (
    'whatsapp_confirmed_by',
    'whatsapp_confirmed_at',
    'whatsapp_confirmation_note'
  )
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

A tabela `order_confirmation_audit` começa vazia e regista novas confirmações depois da instalação da terceira migração.

## Testes funcionais

### Identidade
- Alterar nome e logótipo em Configurações.
- Guardar e atualizar a página.
- Confirmar que a identidade persiste e aparece no login/navegação.
- Confirmar que apenas perfis autorizados conseguem alterar a identidade.

### Confirmações
- Confirmar WhatsApp e verificar que isso não altera estado operacional nem totais financeiros.
- Confirmar a entrada financeira depois da etapa comercial.
- Verificar `payment_status`, `finance_entries` e `order_confirmation_audit`.
- Repetir a confirmação para testar a proteção contra duplicação.

### Exportações
- Selecionar um período curto com registos conhecidos.
- Gerar PDF e Excel.
- Conferir datas, totais, tabelas, resumo e registo de auditoria.
- Repetir com outro intervalo e confirmar que os dados mudam de acordo com o filtro.

### Governação
- Publicar a Edge Function e testar um convite.
- Confirmar que só owner atribui director.
- Confirmar que director só gere utilizadores abaixo da sua autoridade.
- Confirmar que technical_owner mantém poderes administrativos nesta fase.

## Limites

- PDF é gerado pela janela de impressão do navegador.
- Excel é `.xls` SpreadsheetML, não `.xlsx`; gráficos exportados são informação textual.
- A instalação é isolada por projeto Supabase. Multi-tenant numa base de dados partilhada não está ativado.
- O dashboard financeiro continua dedicado a entradas; não introduzir despesas/saídas.
- `orders.status` e `orders.payment_status` continuam independentes.
- As migrações e a Edge Function precisam de ser aplicadas/publicadas manualmente; esta entrega no GitHub não altera o Supabase.
