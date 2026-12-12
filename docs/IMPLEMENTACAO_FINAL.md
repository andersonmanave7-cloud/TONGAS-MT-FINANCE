# Entrega final — MULT TRADE Finance

## Conteúdo desta entrega

- `index.html`: frontend atualizado com identidade empresarial, filtros por data, exportações PDF/Excel, gestão de papéis/permissões e fluxo de dupla confirmação.
- `supabase/migrations/20261212_01_identity_and_order_double_confirmation.sql`: identidade, auditoria comercial/financeira e RPCs da dupla confirmação.\n- `supabase/migrations/20261212_02_governance_exports_and_roles.sql`: matriz de permissões, bloqueio adicional, exportações e administração de papéis/permissões.
- `supabase/functions/invite-user/index.ts`: Edge Function para convidar colaboradores através da Auth Admin API sem expor a service-role key no navegador.

## Ordem de instalação

### 1. Fazer backup

Antes de alterar a base de dados, exporte um backup do projeto Supabase e confirme que consegue restaurá-lo.

### 2. Aplicar a migração SQL

No Supabase do projeto `dmpfqpipgxfgunhwcaty`:

1. Abra SQL Editor.
2. Abra o ficheiro `supabase/migrations/20261212_mult_trade_finance_final.sql`.
3. Reveja o conteúdo e execute-o uma única vez.
4. Se houver erro, pare e guarde a mensagem completa. Não execute blocos parciais por tentativa.

A migração não substitui `finance_entries_guard()`, não altera o modo DEMO e não cria antecipadamente perfis owner/director.

### 3. Publicar a Edge Function de convites

Com Supabase CLI autenticado e ligado ao projeto:

```bash
supabase functions deploy invite-user --project-ref dmpfqpipgxfgunhwcaty
```

A função utiliza `SUPABASE_URL`, `SUPABASE_ANON_KEY` e `SUPABASE_SERVICE_ROLE_KEY` no ambiente seguro do servidor. Se o projeto não disponibilizar automaticamente algum destes secrets, configure-o no painel/CLI. **Nunca coloque a service-role key no index.html, Vercel ou código do navegador.**

### 4. Publicar o frontend

Use o `index.html` deste branch de trabalho no Vercel ou faça merge/release depois da revisão. O branch principal não foi alterado nesta entrega.

## Fluxos a testar após instalação

### Identidade empresarial

1. Entrar com a conta técnica.
2. Abrir Configurações → Identidade da empresa.
3. Alterar o nome e carregar um logótipo PNG/JPG/WebP até 3 MB.
4. Guardar e atualizar a página.
5. Confirmar a marca no login, navegação e PDF.

### Dupla confirmação

1. Criar um pedido de teste.
2. Em Vendas, registar a confirmação comercial via WhatsApp.
3. Confirmar que o pedido continua sem ser contabilizado financeiramente.
4. Em Pagamentos, confirmar a entrada na fila financeira.
5. Confirmar financeiramente com um utilizador autorizado.
6. Verificar que existe apenas uma entrada ligada ao pedido e que `payment_status` só muda no passo financeiro.

### Exportações

1. Escolher data inicial e final.
2. Exportar PDF e guardar como PDF na janela de impressão.
3. Exportar Excel; o ficheiro é `.xls` SpreadsheetML, compatível com Excel, com folhas de resumo, tabelas e dados textuais dos gráficos.
4. Confirmar o registo em `report_export_audit`.

### Administração

1. Publicar a Edge Function.
2. Entrar com owner/director.
3. Convidar um operador/financeiro.
4. Confirmar que o convite chega e o perfil é criado.
5. Testar que apenas owner consegue atribuir o papel director.
6. Testar atribuição de permissões individuais e respetivo histórico.

## Decisões e limites importantes

- `orders.status` continua a representar o estado operacional; não é usado como confirmação financeira.
- `orders.payment_status` só é alterado pelo processo financeiro existente.
- A confirmação WhatsApp regista utilizador e timestamp próprios. A confirmação financeira mantém `confirmed_by` e `confirmed_at` em `finance_entries`.
- O índice único existente em `finance_entries.source_order_id` continua a impedir entradas duplicadas para o mesmo pedido.
- A RPC `finance_confirm_order_payment` exige `finance.entries.create` e `finance.entries.confirm`; por isso, o papel finance recebe ambas na segunda migração. Isso também permite criar entradas manuais pela interface atual. Se a regra final for que finance só confirma e nunca cria entradas manuais, será necessário refatorar e rever a função/trigger existentes antes de retirar essa permissão.
- O PDF é produzido através da janela de impressão do navegador (escolher “Guardar como PDF”).
- O Excel é exportado como `.xls` SpreadsheetML, não como `.xlsx` OOXML.
- A personalização empresarial está preparada para uma instalação/projeto Supabase por cliente. Uma base de dados multiempresa partilhada exigiria tenant_id e isolamento RLS em todas as tabelas; isso não foi ativado nesta entrega.
- A criação de convites usa Edge Function e precisa de publicação separada. Não há service-role key no frontend.
- As duas migrações SQL ainda não foram executadas no Supabase nesta entrega. O frontend pode mostrar erros até a migração e a Edge Function serem publicadas.
- A conta `technical_owner` mantém o acesso administrativo completo enquanto `finance_is_admin()` a reconhecer. As contas owner/director continuam por criar conforme o plano de entrega.
