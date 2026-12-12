# Entrega técnica — MULT TRADE Finance

## Componentes incluídos

- `index.html`: identidade empresarial persistida no Supabase, filtros de período, exportação PDF/Excel, gestão de utilizadores e permissões, e fluxo de confirmação comercial/financeira.
- `supabase/migrations/20261212_01_identity_and_order_double_confirmation.sql`: tabela de identidade, bucket de logótipo, campos WhatsApp e RPCs de confirmação.
- `supabase/migrations/20261212_02_governance_exports_and_roles.sql`: matriz de permissões, bloqueio de confirmação financeira sem WhatsApp, auditoria de exportações e gestão hierárquica de papéis/permissões.
- `supabase/migrations/20261212_03_order_confirmation_audit.sql`: auditoria automática das confirmações WhatsApp e financeiras.
- `supabase/functions/invite-user/index.ts`: convites Auth através de Edge Function, sem expor a service-role key no browser.

## Ordem obrigatória de instalação

1. Fazer backup do projeto Supabase e confirmar o procedimento de recuperação.
2. Executar integralmente a migração **01** no SQL Editor.
3. Confirmar que terminou sem erros.
4. Executar integralmente a migração **02**.
5. Confirmar que terminou sem erros.
6. Executar integralmente a migração **03**.
7. Só depois publicar a Edge Function e o frontend.

Não saltar etapas nem executar as migrações fora de ordem. Se uma migração falhar, parar e guardar a mensagem completa; não executar a seguinte nem repetir blocos isolados sem rever o estado da base de dados.

## Publicar convites de colaboradores

Com Supabase CLI autenticado e ligado ao projeto:

```bash
supabase functions deploy invite-user --project-ref dmpfqpipgxfgunhwcaty
```

A função usa os secrets do servidor `SUPABASE_URL`, `SUPABASE_ANON_KEY` e `SUPABASE_SERVICE_ROLE_KEY`. A service-role key nunca pode ser colocada no `index.html`, no Vercel ou em código executado no navegador.

## Publicar frontend

Publicar o `index.html` deste branch através de Preview/Deploy do Vercel. Não fazer merge para `main` antes da revisão funcional. O branch de trabalho está 35 commits à frente de `main`; `main` permanece inalterado.

## Testes obrigatórios após instalação

### Identidade empresarial
1. Entrar com a conta técnica.
2. Abrir Configurações → Identidade da empresa.
3. Alterar o nome e carregar PNG/JPG/WebP até 3 MB.
4. Guardar, atualizar a página e confirmar persistência no login e navegação.
5. Confirmar a marca num PDF.

### Dupla confirmação
1. Criar um pedido de teste.
2. Confirmar comercialmente via WhatsApp.
3. Confirmar que a etapa WhatsApp não altera `orders.status` nem contabiliza dinheiro.
4. Confirmar financeiramente apenas depois da etapa comercial.
5. Verificar uma única entrada em `finance_entries`, ligada ao pedido.
6. Verificar as duas ações em `order_confirmation_audit`.
7. Tentar repetir a operação e confirmar que não há duplicação.

### Exportações
1. Escolher data inicial e final na página aplicável.
2. Exportar PDF e escolher “Guardar como PDF” na janela de impressão.
3. Exportar Excel e verificar as folhas de resumo, tabelas e informação textual dos gráficos.
4. Confirmar o registo em `report_export_audit`.

### Administração
1. Publicar a Edge Function.
2. Testar convite de operador/financeiro.
3. Confirmar que apenas owner atribui o papel director.
4. Testar permissões individuais e consultar a auditoria administrativa.

## Limites conhecidos e decisões preservadas

- `orders.status` é estado operacional; `orders.payment_status` é estado financeiro. WhatsApp e confirmação financeira são etapas separadas.
- A função financeira cria e confirma a entrada numa única operação, depois da confirmação WhatsApp. O índice único de `finance_entries.source_order_id` impede duplicações.
- O papel finance recebe `finance.entries.create` e `finance.entries.confirm`; isso também permite criar entradas manuais na interface atual. Se isso não for desejado, a lógica deve ser refatorada antes de retirar a permissão.
- PDF é preparado pela janela de impressão do navegador. Excel é exportado como `.xls` SpreadsheetML, não `.xlsx`; os gráficos são representados por informação textual, não por gráficos nativos do Excel.
- As exportações usam os dados apresentados na página e o intervalo de datas passado pelo frontend. É obrigatório validar os resultados com registos reais e diferentes períodos antes da entrega.
- A identidade está preparada para uma instalação Supabase por empresa. Não é uma arquitetura multi-tenant partilhada; cada cliente deve ter projeto Supabase próprio até existir isolamento tenant_id/RLS completo.
- `technical_owner` mantém acesso administrativo durante a implementação. As contas owner/director só devem ser criadas na fase de entrega acordada.
- Nenhuma migração foi executada no Supabase nem a Edge Function foi publicada por esta alteração. A conclusão depende da aplicação e dos testes acima.
