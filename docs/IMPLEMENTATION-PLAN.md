# MULT TRADE Finance — Plano de evolução

## Estado de partida
- Repositório: andersonmanave7-cloud/TONGAS-MT-FINANCE
- Base de produção observada: commit d2c46182fb653421bcaae823f62549e0ef53ceb8
- Artefacto versionado: index.html (bundle compilado; não há código-fonte organizado no commit de referência).
- Supabase associado: projeto dmpfqpipgxfgunhwcaty.
- Esta branch é de trabalho isolada: work/finance-evolution.

## Regras inegociáveis
1. Não alterar o site operacional Tongas BBQ nem os seus fluxos de escrita em `orders`.
2. Não apagar, reinicializar ou renomear tabelas existentes.
3. Não executar migrations nem alterar RLS antes de receber e rever o esquema real, constraints, funções, triggers e políticas.
4. Não publicar em produção nem alterar a branch `main` nesta fase.
5. Preservar autenticação, recuperação de palavra-passe, dashboard, indicadores, exportação existente e identidade visual.
6. Recuperar a definição original dos cinco níveis de acesso; não inventar nomes ou responsabilidades se a fonte não estiver disponível.
7. Separar dados de demonstração dos dados reais.

## Modelo funcional aprovado

### 1. Confirmação de pedidos
Estados propostos: aguardando confirmação, em validação, confirmado, recusado e cancelado. A confirmação é manual após contacto com o cliente pelo WhatsApp; o Finance não presume confirmação automática pelo WhatsApp.

### 2. Execução/comercial
Acompanhar preparação, entrega, levantamento e não concretização. Pedido confirmado não equivale automaticamente a venda concluída.

### 3. Recebimentos
Registar pagamentos por receber, parciais, completos e reembolsos. Permitir múltiplos recebimentos por venda, com método, valor, funcionário, data e hora. Confirmação do pedido, conclusão da venda e recebimento são eventos independentes.

### 4. Auditoria
Registar utilizador responsável, data/hora, ação, entidade, estado anterior, estado novo e justificação quando aplicável. Recusas e cancelamentos exigem motivo.

### 5. Permissões
Manter cinco níveis originais, a recuperar de fonte verificável. Permissões granulares para consultar, confirmar, recusar, cancelar, registar vendas/entregas, registar recebimentos, consultar comprovativos, relatórios e exportações. A autorização deve ser aplicada no backend/RLS, não apenas na interface.

### 6. Dashboard e relatórios
Separar indicadores operacionais (pedidos), comerciais (vendas concluídas/entregues/levantadas) e financeiros (recebimentos, saldos, parciais e reembolsos). Não somar pedidos pendentes como recebimentos. Prever relatórios filtráveis e exportação XLSX real e PDF, após validar a arquitetura.

## Próximos pré-requisitos antes de implementar
- Fonte React/TypeScript original e definição dos cinco níveis, se existir.
- Exportação do esquema Supabase: tabelas/colunas, PK/FK, constraints, índices, views, funções, triggers e políticas RLS.
- Valores reais distintos de status, payment_status e payment_method.
- Confirmação das regras de negócio para entrega, levantamento, pagamentos e reembolsos.
- Plano de recuperação/compilação do frontend, comparado com a produção.

## Sequência de execução
1. Recuperar e validar código-fonte; criar build reproduzível.
2. Rever esquema e segurança Supabase em modo leitura.
3. Aprovar desenho de dados e migrations incrementais/reversíveis.
4. Implementar primeiro em branch isolada e ambiente de teste.
5. Testar permissões, integridade, cálculos, exportações e regressões.
6. Rever alterações e só então abrir PR para aprovação; nunca publicar automaticamente.

## Estado
Planeamento registado. Nenhuma alteração de código, esquema, autenticação, RLS ou produção foi feita por este documento.
