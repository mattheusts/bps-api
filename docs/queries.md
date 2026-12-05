# Queries SQL do projeto

Este documento explica todas as queries SQL do `bps-api`: o que cada uma faz, de onde é chamada, quais parâmetros recebe e por que foi escrita assim.

O projeto não usa ORM. Todo o SQL é escrito à mão e executado com `mysql2`, então os únicos lugares onde o banco é tocado são os listados aqui. Requer MySQL 8.0.16+, porque as queries usam CTEs (`WITH`), funções de janela (`ROW_NUMBER() OVER`) e `CHECK` constraints.

## Sumário

1. [Como as queries são executadas](#1-como-as-queries-são-executadas)
2. [Mapa rápido](#2-mapa-rápido)
3. [Fragmentos reutilizados nos dashboards](#3-fragmentos-reutilizados-nos-dashboards)
4. [Autenticação](#4-autenticação)
5. [Dashboards](#5-dashboards)
6. [CRUD genérico](#6-crud-genérico)
7. [Importação de CSV](#7-importação-de-csv)
8. [Scripts de linha de comando](#8-scripts-de-linha-de-comando)
9. [DDL e seed](#9-ddl-e-seed)
10. [Observações de desempenho](#10-observações-de-desempenho)

---

## 1. Como as queries são executadas

Toda query da API passa pelo [`DatabaseService`](../src/database/database.service.ts), que cria um pool de 10 conexões e expõe quatro métodos:

| Método | Uso | Retorno |
|---|---|---|
| `query(sql, params)` | SELECT | lista de linhas |
| `one(sql, params)` | SELECT que devolve no máximo uma linha | a primeira linha ou `null` |
| `execute(sql, params)` | INSERT / UPDATE / DELETE | `ResultSetHeader` (`insertId`, `affectedRows`) |
| `transaction(fn)` | abre transação, faz commit ou rollback | o retorno de `fn` |

Configurações do pool que mudam o formato dos resultados:

- `decimalNumbers: true`: colunas `DECIMAL` voltam como `number`, não como string.
- `dateStrings: true`: colunas `DATE` voltam como `'AAAA-MM-DD'`, sem conversão de fuso.

**Parâmetros.** Todos os valores vindos do usuário entram como `?`. O `DatabaseService` chama `pool.query` (e não o `execute` de prepared statements do `mysql2`), ou seja, o escape é feito no cliente e o valor é inserido no texto do SQL. Por isso `LIMIT ?` e `OFFSET ?` funcionam com números, e por isso um `?` literal dentro de uma string SQL seria tratado como placeholder (ver [genéricos](#mercado)).

**Identificadores.** Nomes de tabela e coluna nunca vêm da requisição. No CRUD genérico eles saem da lista fixa [`TABELAS`](../src/crud/tables.ts); nos dashboards são fixos no código.

**Log.** Com `LOG_SQL=1` no `.env`, cada query é registrada em nível debug com os parâmetros (ver [`config.ts`](../src/config.ts)).

**Erros.** O [`MysqlErrorFilter`](../src/database/mysql-error.filter.ts) traduz erros do MySQL em respostas HTTP: 1062 (UNIQUE duplicada) → 409, 1451 (registro em uso por FK) → 409, 1452 (FK inexistente) → 400, 3819 (CHECK violada) → 400, 1406 (valor longo demais) → 400, 1048 (NULL em coluna obrigatória) → 400.

---

## 2. Mapa rápido

| # | Query | Onde | Chamada por | Tipo | Tabelas |
|---|---|---|---|---|---|
| A1 | Login | [auth.controller.ts:25](../src/auth/auth.controller.ts#L25) | `POST /auth/login` | SELECT | usuario |
| D1 | Valores dos filtros | [dashboard.service.ts:87](../src/dashboard/dashboard.service.ts#L87) | `GET /dashboard/filtros` | 3× SELECT DISTINCT | processo_compra, instituicao |
| D2 | Autocomplete de medicamento | [dashboard.service.ts:97](../src/dashboard/dashboard.service.ts#L97) | `GET /dashboard/medicamentos?q=` | SELECT | medicamento, item_compra |
| D3 | Mapa por estado | [dashboard.service.ts:116](../src/dashboard/dashboard.service.ts#L116) | `GET /dashboard/mapa/estados` | SELECT | base dos dashboards |
| D4 | Mapa por município | [dashboard.service.ts:131](../src/dashboard/dashboard.service.ts#L131) | `GET /dashboard/mapa/estados/:uf/municipios` | SELECT | base dos dashboards |
| D5 | Resumo do mapa | [dashboard.service.ts:146](../src/dashboard/dashboard.service.ts#L146) | `GET /dashboard/mapa/resumo` | 3× SELECT | base dos dashboards |
| D6 | Unidades de fornecimento | [dashboard.service.ts:180](../src/dashboard/dashboard.service.ts#L180) | `GET /dashboard/precos/:catmat/unidades` | SELECT | base dos dashboards |
| D7 | Preço de referência | [dashboard.service.ts:190](../src/dashboard/dashboard.service.ts#L190) | `GET /dashboard/precos/:catmat` | 6× SELECT (CTE) | base + fornecedor |
| D8 | Sobrepreço | [dashboard.service.ts:247](../src/dashboard/dashboard.service.ts#L247) | `GET /dashboard/sobrepreco` | 4× SELECT (CTE) | base + fornecedor |
| D9 | Mercado | [dashboard.service.ts:322](../src/dashboard/dashboard.service.ts#L322) | `GET /dashboard/mercado` | 7× SELECT | base + fornecedor, fabricante |
| C1 | Listar | [crud.service.ts:36](../src/crud/crud.service.ts#L36) | `GET /crud/:tabela` | SELECT + COUNT | qualquer tabela de `TABELAS` |
| C2 | Obter | [crud.service.ts:57](../src/crud/crud.service.ts#L57) | `GET /crud/:tabela/:id` | SELECT | idem |
| C3 | Opções de FK | [crud.service.ts:66](../src/crud/crud.service.ts#L66) | `GET /crud/:tabela/opcoes?q=` | SELECT | idem |
| C4 | Criar | [crud.service.ts:76](../src/crud/crud.service.ts#L76) | `POST /crud/:tabela` | INSERT | idem |
| C5 | Atualizar | [crud.service.ts:94](../src/crud/crud.service.ts#L94) | `PUT /crud/:tabela/:id` | UPDATE | idem |
| C6 | Excluir | [crud.service.ts:110](../src/crud/crud.service.ts#L110) | `DELETE /crud/:tabela/:id` | DELETE | idem |
| I1 | Caches iniciais | [importacao.service.ts:215](../src/importacao/importacao.service.ts#L215) | importação | 2× SELECT | estado, processo_compra |
| I2 | Contagem antes/depois | [importacao.service.ts:245](../src/importacao/importacao.service.ts#L245) | importação | SELECT | 8 tabelas |
| I3–I8 | Upserts de dimensões | [importacao.service.ts:272-312](../src/importacao/importacao.service.ts#L272) | importação | INSERT … ON DUPLICATE KEY | municipio, instituicao, fornecedor, fabricante, pdm, medicamento |
| I9 | Novo processo de compra | [importacao.service.ts:322](../src/importacao/importacao.service.ts#L322) | importação | INSERT | processo_compra |
| I10 | Lote de itens | [importacao.service.ts:349](../src/importacao/importacao.service.ts#L349) | importação | INSERT multi-linha … ON DUPLICATE KEY | item_compra |
| S1 | Criar banco | [criar-banco.ts:19](../src/scripts/criar-banco.ts#L19) | `npm run db:criar` | executa os `.sql` | todas |
| S2 | Criar admin | [criar-admin.ts:20](../src/scripts/criar-admin.ts#L20) | `npm run criar-admin` | INSERT … ON DUPLICATE KEY | usuario |
| S3 | Usuário da importação | [importar.ts:18](../src/scripts/importar.ts#L18) | `npm run importar` | SELECT | usuario |

---

## 3. Fragmentos reutilizados nos dashboards

Os dashboards montam suas queries a partir de quatro trechos de SQL definidos no topo de [`dashboard.service.ts`](../src/dashboard/dashboard.service.ts) e de um método que monta o `WHERE`.

### 3.1 `BASE`: as junções

[dashboard.service.ts:44](../src/dashboard/dashboard.service.ts#L44)

```sql
FROM item_compra ic
JOIN processo_compra pc ON pc.id_processo_compra = ic.id_processo_compra
JOIN instituicao i      ON i.id_instituicao = pc.id_instituicao
JOIN municipio m        ON m.id_municipio = i.id_municipio
JOIN estado e           ON e.id_estado = m.id_estado
JOIN medicamento med    ON med.id_medicamento = ic.id_medicamento
```

Liga cada item comprado ao processo, à instituição compradora, ao município, ao estado e ao medicamento. Todas as consultas de dashboard partem daqui, então os aliases (`ic`, `pc`, `i`, `m`, `e`, `med`) são os mesmos em todo o arquivo. Fornecedor e fabricante não entram na base: são juntados só nas queries que precisam deles.

### 3.2 `filtrar()`: o `WHERE` comum

[dashboard.service.ts:68](../src/dashboard/dashboard.service.ts#L68)

Recebe os filtros da query string e devolve `{ where, params }`. Cada filtro preenchido vira uma condição:

| Filtro (query string) | Condição | Conversão |
|---|---|---|
| `ano` | `pc.ano_compra = ?` | `Number` |
| `uf` | `e.sg_uf = ?` | maiúsculas |
| `id_municipio` | `m.id_municipio = ?` | `Number` |
| `catmat` | `med.co_catmat = ?` | `Number` |
| `esfera` | `i.ds_esfera = ?` | — |
| `tp_compra` | `pc.tp_compra = ?` | — |
| `atipicos` | `ic.id_item_compra NOT IN (ATIPICOS)` | aplicado **a menos que** `atipicos=incluir` |

O segundo argumento, `ignorar`, lista filtros que a query específica não deve aplicar. Exemplo: o mapa por estado ignora `uf` e `id_municipio`, senão só o estado selecionado apareceria pintado.

### 3.3 `ORDENADOS` e `ATIPICOS`: exclusão de preços absurdos

[dashboard.service.ts:19](../src/dashboard/dashboard.service.ts#L19) e [:33](../src/dashboard/dashboard.service.ts#L33)

```sql
-- ORDENADOS: numera os itens por preço dentro de (medicamento, unidade, ano)
SELECT ic2.id_item_compra, ic2.vl_preco_unitario AS p, ic2.id_medicamento AS med,
       COALESCE(ic2.un_fornecimento, '') AS un, pc2.ano_compra AS ano,
       ROW_NUMBER() OVER (PARTITION BY ic2.id_medicamento, COALESCE(ic2.un_fornecimento, ''), pc2.ano_compra
                          ORDER BY ic2.vl_preco_unitario) AS rn,
       COUNT(*) OVER (PARTITION BY ic2.id_medicamento, COALESCE(ic2.un_fornecimento, ''), pc2.ano_compra) AS n
FROM item_compra ic2
JOIN processo_compra pc2 ON pc2.id_processo_compra = ic2.id_processo_compra

-- ATIPICOS: itens com preço acima de 100× a mediana do grupo
SELECT o.id_item_compra
FROM (${ORDENADOS}) o
JOIN (SELECT med, un, ano, AVG(p) AS mediana, MAX(n) AS n
        FROM (${ORDENADOS}) x
       WHERE rn IN (FLOOR((n + 1) / 2), CEIL((n + 1) / 2))
       GROUP BY med, un, ano) r
  ON r.med = o.med AND r.un = o.un AND r.ano = o.ano
WHERE r.n >= 5 AND o.p > r.mediana * 100
```

**Por que existe.** No CSV de 2026, 89 itens (0,6%) somam 80% do valor total, quase sempre por erro de digitação (ex.: amoxicilina 500 mg a R$ 51.038,16 a cápsula, com mediana de R$ 0,19). Sem excluí-los, o mapa e o mercado mostram R$ 24 bi em vez de ~R$ 4,7 bi.

**Como funciona.**

1. `ORDENADOS` numera os preços de cada grupo (medicamento + unidade de fornecimento + ano) do menor para o maior (`rn`) e conta o tamanho do grupo (`n`). A unidade nula vira `''` para que itens sem unidade formem um grupo próprio.
2. A subquery `r` calcula a mediana de cada grupo: pega a linha do meio (`n` ímpar) ou as duas linhas do meio (`n` par) e tira a média. Para `n = 5`, `FLOOR(3) = CEIL(3) = 3`; para `n = 6`, pega `rn` 3 e 4.
3. Um item é atípico se o grupo tem pelo menos 5 compras e o preço passa de `FATOR_ATIPICO` (100) × a mediana.

O fragmento é calculado sobre a base inteira, sem os filtros do usuário: um item é atípico em relação ao seu grupo nacional, independentemente da UF selecionada.

### 3.4 `ESTATISTICAS`: mediana e quartis

[dashboard.service.ts:53](../src/dashboard/dashboard.service.ts#L53)

```sql
COUNT(*) AS n,
MIN(p) AS minimo,
MAX(CASE WHEN rn = GREATEST(1, CEIL(0.25 * n)) THEN p END) AS p25,
AVG(CASE WHEN rn IN (FLOOR((n + 1) / 2), CEIL((n + 1) / 2)) THEN p END) AS mediana,
MAX(CASE WHEN rn = GREATEST(1, CEIL(0.75 * n)) THEN p END) AS p75,
MAX(p) AS maximo,
AVG(p) AS media,
SUM(p * q) / SUM(q) AS media_ponderada
```

O MySQL não tem `MEDIAN()` nem `PERCENTILE_CONT()`. Este trecho calcula os quartis pelo método *nearest-rank* a partir de duas colunas que a query precisa fornecer: `rn` (posição do preço no grupo) e `n` (tamanho do grupo).

- `p25` e `p75`: o preço na posição `⌈0,25·n⌉` e `⌈0,75·n⌉`. O `CASE` deixa só essa linha com valor e o `MAX` a extrai.
- `mediana`: mesma lógica de 3.3, com `AVG` para tirar a média das duas linhas do meio quando `n` é par.
- `media_ponderada`: média do preço unitário ponderada pela quantidade comprada (`q`), ou seja, quanto se pagou em média por unidade.

Só funciona se `rn` e `n` forem calculados com a mesma partição do `GROUP BY` (ver [preço de referência](#d7-preço-de-referência)).

---

## 4. Autenticação

### A1. Login

[auth.controller.ts:25](../src/auth/auth.controller.ts#L25) · `POST /auth/login`

```sql
SELECT id_usuario, no_usuario, ds_senha_hash, tp_perfil, fg_ativo
  FROM usuario
 WHERE ds_email = ?
```

- **Parâmetro:** e-mail em minúsculas e sem espaços.
- **Depois da query:** o hash é conferido em código (`conferirSenha`). E-mail inexistente e senha errada devolvem a mesma mensagem, para não revelar quais e-mails estão cadastrados. Usuário com `fg_ativo <> 'S'` é recusado.
- **Índice:** `uk_usuario_email` (UNIQUE em `ds_email`).

`GET /auth/me` não consulta o banco: devolve o usuário contido no token.

---

## 5. Dashboards

Todas as rotas exigem login e aceitam os filtros da seção 3.2 por query string, por exemplo `?ano=2026&uf=ES&esfera=MUNICIPAL`. Quando um método roda várias queries, elas são disparadas em paralelo com `Promise.all`.

### D1. Valores dos filtros

[dashboard.service.ts:87](../src/dashboard/dashboard.service.ts#L87) · `GET /dashboard/filtros`

```sql
SELECT DISTINCT ano_compra AS v FROM processo_compra ORDER BY v DESC
SELECT DISTINCT ds_esfera  AS v FROM instituicao     ORDER BY v
SELECT DISTINCT tp_compra  AS v FROM processo_compra ORDER BY v
```

Preenche os selects de ano, esfera e tipo de compra do frontend com os valores que existem no banco. Retorna `{ anos, esferas, tipos }`.

### D2. Autocomplete de medicamento

[dashboard.service.ts:97](../src/dashboard/dashboard.service.ts#L97) · `GET /dashboard/medicamentos?q=`

```sql
SELECT med.co_catmat, med.ds_item, COUNT(*) AS n
  FROM medicamento med
  JOIN item_compra ic ON ic.id_medicamento = med.id_medicamento
 WHERE med.co_catmat = ?        -- se q for só dígitos
    -- ou: med.ds_item LIKE ?   -- com '%q%'
 GROUP BY med.id_medicamento, med.co_catmat, med.ds_item
 ORDER BY n DESC
 LIMIT 20
```

- Com menos de 2 caracteres, retorna `[]` sem consultar o banco.
- O `JOIN` com `item_compra` faz aparecerem só medicamentos que têm compras: não adianta sugerir um CATMAT que deixaria o dashboard vazio.
- Ordena pelos mais comprados.

### D3. Mapa por estado

[dashboard.service.ts:116](../src/dashboard/dashboard.service.ts#L116) · `GET /dashboard/mapa/estados`

```sql
SELECT e.sg_uf, e.no_estado,
       SUM(ic.vl_preco_total)                AS vl_total,
       COUNT(*)                              AS qt_itens,
       COUNT(DISTINCT pc.id_processo_compra) AS qt_processos,
       COUNT(DISTINCT i.id_instituicao)      AS qt_instituicoes
${BASE} ${where}
GROUP BY e.id_estado, e.sg_uf, e.no_estado
```

- **Filtros:** todos menos `uf` e `id_municipio`, para que o mapa mostre o país inteiro mesmo com um estado selecionado.
- Estados sem compra não aparecem no resultado; o frontend os pinta como zero.

### D4. Mapa por município

[dashboard.service.ts:131](../src/dashboard/dashboard.service.ts#L131) · `GET /dashboard/mapa/estados/:uf/municipios`

```sql
SELECT m.id_municipio, m.no_municipio, m.co_ibge,
       SUM(ic.vl_preco_total)                AS vl_total,
       COUNT(*)                              AS qt_itens,
       COUNT(DISTINCT pc.id_processo_compra) AS qt_processos,
       COUNT(DISTINCT i.id_instituicao)      AS qt_instituicoes
${BASE} ${where}
GROUP BY m.id_municipio, m.no_municipio, m.co_ibge
```

- **Filtros:** a `uf` vem do caminho da URL e é sempre aplicada; `id_municipio` é ignorado para mostrar todos os municípios do estado.
- `co_ibge` pode ser nulo (o CSV de 2026 não tem essa coluna); nesse caso o frontend casa o município com o GeoJSON pelo nome.

### D5. Resumo do mapa

[dashboard.service.ts:146](../src/dashboard/dashboard.service.ts#L146) · `GET /dashboard/mapa/resumo`

Painel lateral da região selecionada (Brasil, UF ou município). Aplica todos os filtros e roda três queries:

```sql
-- kpi
SELECT COALESCE(SUM(ic.vl_preco_total), 0)   AS vl_total,
       COUNT(*)                              AS qt_itens,
       COUNT(DISTINCT pc.id_processo_compra) AS qt_processos,
       COUNT(DISTINCT i.id_instituicao)      AS qt_instituicoes,
       COUNT(DISTINCT med.id_medicamento)    AS qt_medicamentos,
       COUNT(DISTINCT ic.id_fornecedor)      AS qt_fornecedores
${BASE} ${where}

-- medicamentos: top 10 em valor
SELECT med.co_catmat, med.ds_item, SUM(ic.vl_preco_total) AS vl_total, SUM(ic.qt_medicamento) AS qt
${BASE} ${where}
GROUP BY med.id_medicamento, med.co_catmat, med.ds_item
ORDER BY vl_total DESC LIMIT 10

-- instituicoes: top 10 compradoras
SELECT i.no_instituicao, m.no_municipio, e.sg_uf, SUM(ic.vl_preco_total) AS vl_total
${BASE} ${where}
GROUP BY i.id_instituicao, i.no_instituicao, m.no_municipio, e.sg_uf
ORDER BY vl_total DESC LIMIT 10
```

O `COALESCE(..., 0)` garante que uma região sem compras devolva zero em vez de `null`.

### D6. Unidades de fornecimento

[dashboard.service.ts:180](../src/dashboard/dashboard.service.ts#L180) · `GET /dashboard/precos/:catmat/unidades`

```sql
SELECT COALESCE(ic.un_fornecimento, '') AS un, COUNT(*) AS n
${BASE} ${where}
GROUP BY un ORDER BY n DESC
```

Preço só é comparável dentro da mesma unidade (um comprimido e uma caixa com 30 comprimidos têm o mesmo CATMAT). Esta query lista em quais unidades o medicamento foi comprado, para o frontend oferecer a escolha antes de mostrar as estatísticas. Os atípicos entram na contagem.

### D7. Preço de referência

[dashboard.service.ts:190](../src/dashboard/dashboard.service.ts#L190) · `GET /dashboard/precos/:catmat?un=`

- **Validação:** `catmat` precisa ser só dígitos; senão, 400.
- **Filtros:** todos, **com** os atípicos. A mediana é robusta a eles e a tabela de compras mais caras serve justamente para encontrá-los.
- **Unidade:** se `un` for informado, acrescenta `COALESCE(ic.un_fornecimento, '') = ?`. O valor `(vazio)` seleciona itens sem unidade.

As estatísticas usam uma CTE com a partição variável:

```sql
WITH base AS (
  SELECT ic.vl_preco_unitario AS p, ic.qt_medicamento AS q, e.sg_uf, ic.id_fornecedor,
         DATE_FORMAT(pc.dt_compra, '%Y-%m') AS mes
  ${BASE} ${where}
),
ord AS (
  SELECT b.*,
         ROW_NUMBER() OVER (${particao} ORDER BY p) AS rn,
         COUNT(*)     OVER (${particao})            AS n
  FROM base b
)
```

`base` traz o recorte filtrado; `ord` numera os preços dentro de cada grupo, que é o que `ESTATISTICAS` precisa. A mesma CTE é gerada com partições diferentes para cada resultado:

| Resultado | Partição | Query final |
|---|---|---|
| `medicamento` | — | `SELECT co_catmat, ds_item FROM medicamento WHERE co_catmat = ?` |
| `geral` | nenhuma (`OVER ( ORDER BY p)`) | `SELECT ${ESTATISTICAS} FROM ord` |
| `porUf` | `PARTITION BY sg_uf` | `SELECT sg_uf, ${ESTATISTICAS} FROM ord GROUP BY sg_uf ORDER BY mediana` |
| `porMes` | `PARTITION BY mes` | `SELECT mes, ${ESTATISTICAS} FROM ord GROUP BY mes ORDER BY mes` |
| `porFornecedor` | `PARTITION BY id_fornecedor` | agrupa por fornecedor, junta `fornecedor` para o nome, `ORDER BY x.n DESC LIMIT 15` |

E a lista das 50 compras com maior preço unitário:

```sql
SELECT ic.co_seq_bps, pc.dt_compra, e.sg_uf, m.no_municipio, i.no_instituicao, f.no_fornecedor,
       ic.qt_medicamento, ic.vl_preco_unitario, ic.vl_preco_total
${BASE} JOIN fornecedor f ON f.id_fornecedor = ic.id_fornecedor
${where}
ORDER BY ic.vl_preco_unitario DESC LIMIT 50
```

Retorna `{ medicamento, geral, porUf, porMes, porFornecedor, compras }`.

### D8. Sobrepreço

[dashboard.service.ts:247](../src/dashboard/dashboard.service.ts#L247) · `GET /dashboard/sobrepreco`

Lista itens comprados acima de `fator` × a mediana nacional do mesmo CATMAT, unidade e ano.

**Parâmetros próprios** (além dos filtros comuns):

| Parâmetro | Padrão | Limites | Significado |
|---|---|---|---|
| `fator` | 1,5 | ≥ 1 | quantas vezes acima da mediana para ser suspeito |
| `min_amostra` | 5 | ≥ 2 | mínimo de compras no grupo para a mediana valer |
| `limite` | 100 | 1 a 500 | itens na lista |

**Dois conjuntos de filtros.**

- `ref`: usado para calcular a mediana de referência. Só aplica `ano` e `catmat`; ignora `uf`, `id_municipio`, `esfera`, `tp_compra` e `atipicos`. A referência é sempre nacional e inclui os atípicos, já que a mediana é robusta a eles.
- `lista`: todos os filtros, inclusive a exclusão de atípicos. Restringe quais itens aparecem como suspeitos. Com os atípicos, o valor pago a mais em 2026 salta de R$ 127 mi para R$ 19,7 bi.

**A CTE:**

```sql
WITH precos AS (                          -- preços do recorte de referência
  SELECT med.co_catmat, COALESCE(ic.un_fornecimento, '') AS un, pc.ano_compra, ic.vl_preco_unitario AS p
  ${BASE} ${ref.where}
),
ord AS (                                  -- numerados dentro de (catmat, unidade, ano)
  SELECT co_catmat, un, ano_compra, p,
         ROW_NUMBER() OVER (PARTITION BY co_catmat, un, ano_compra ORDER BY p) AS rn,
         COUNT(*)     OVER (PARTITION BY co_catmat, un, ano_compra)            AS n
  FROM precos
),
referencia AS (                           -- mediana de cada grupo com amostra suficiente
  SELECT co_catmat, un, ano_compra, AVG(p) AS mediana, MAX(n) AS n
  FROM ord
  WHERE rn IN (FLOOR((n + 1) / 2), CEIL((n + 1) / 2))
  GROUP BY co_catmat, un, ano_compra
  HAVING MAX(n) >= ?                      -- min_amostra
),
suspeitos AS (                            -- itens acima de fator × mediana
  SELECT ic.id_item_compra, ic.co_seq_bps, med.co_catmat, med.ds_item, COALESCE(ic.un_fornecimento, '') AS un,
         pc.ano_compra, pc.dt_compra, pc.nu_processo_compra, e.sg_uf, m.no_municipio, i.no_instituicao,
         i.ds_esfera, ic.id_fornecedor, ic.qt_medicamento, ic.vl_preco_unitario, ic.vl_preco_total,
         r.mediana, r.n AS n_amostra,
         ic.vl_preco_unitario / r.mediana                       AS razao,
         (ic.vl_preco_unitario - r.mediana) * ic.qt_medicamento AS vl_excedente
  ${BASE}
  JOIN referencia r ON r.co_catmat = med.co_catmat
                   AND r.un = COALESCE(ic.un_fornecimento, '')
                   AND r.ano_compra = pc.ano_compra
  WHERE r.mediana > 0 AND ic.vl_preco_unitario > r.mediana * ? ${listaWhere}   -- fator
)
```

- `razao`: quantas vezes o preço pago é maior que a mediana.
- `vl_excedente`: quanto se pagou a mais que a mediana, multiplicado pela quantidade.
- `r.mediana > 0` evita divisão por zero em grupos cuja mediana é zero.
- `listaWhere` é o `WHERE` de `lista` com a palavra `WHERE` trocada por `AND`.
- Ordem dos parâmetros: `[...ref.params, minAmostra, fator, ...lista.params]`, mais `limite` na última query.

**Queries finais sobre `suspeitos`:**

| Resultado | Query |
|---|---|
| `resumo` | `COUNT(*)`, `SUM(vl_excedente)`, `SUM(vl_preco_total)` e `COUNT(DISTINCT co_catmat)` |
| `porUf` | agrupado por `sg_uf`, ordenado por excedente |
| `porFornecedor` | junta `fornecedor`, agrupa, top 10 por excedente |
| `itens` | `s.*` + nome do fornecedor, ordenado por excedente, `LIMIT ?` |

Retorna também `parametros: { fator, minAmostra, limite }` com os valores efetivamente usados após os limites.

### D9. Mercado

[dashboard.service.ts:322](../src/dashboard/dashboard.service.ts#L322) · `GET /dashboard/mercado`

Aplica todos os filtros e roda sete queries:

```sql
-- fornecedores: top 10 em valor
SELECT fo.no_fornecedor AS nome, SUM(ic.vl_preco_total) AS vl_total, COUNT(*) AS qt_itens
${BASE} JOIN fornecedor fo ON fo.id_fornecedor = ic.id_fornecedor
${where}
GROUP BY fo.id_fornecedor, fo.no_fornecedor ORDER BY vl_total DESC LIMIT 10

-- fabricantes: top 10 em valor
SELECT fa.no_fabricante AS nome, SUM(ic.vl_preco_total) AS vl_total, COUNT(*) AS qt_itens
${BASE} JOIN fabricante fa ON fa.id_fabricante = ic.id_fabricante
${where}
GROUP BY fa.id_fabricante, fa.no_fabricante ORDER BY vl_total DESC LIMIT 10
```

**HHI (concentração de fornecedores)**

```sql
WITH s AS (SELECT ic.id_fornecedor, SUM(ic.vl_preco_total) AS v ${BASE} ${where} GROUP BY ic.id_fornecedor)
SELECT COUNT(*) AS qt_fornecedores,
       COALESCE(SUM(POW(s.v / t.total, 2)) * 10000, 0) AS hhi,
       COALESCE(SUM(s.v), 0) AS vl_total
FROM s CROSS JOIN (SELECT SUM(v) AS total FROM s) t
```

O Índice Herfindahl-Hirschman é a soma dos quadrados das participações de mercado de cada fornecedor, multiplicada por 10.000. Vai de perto de 0 (muitos fornecedores pequenos) a 10.000 (um único fornecedor). Leitura usual: abaixo de 1.500, pouco concentrado; entre 1.500 e 2.500, moderado; acima de 2.500, muito concentrado. A CTE `s` soma o valor por fornecedor e o `CROSS JOIN` traz o total para calcular a participação de cada um.

```sql
-- genericos: 'S', 'N' ou 'I' (não informado)
SELECT COALESCE(ic.fg_generico, 'I') AS fg_generico, SUM(ic.vl_preco_total) AS vl_total, COUNT(*) AS qt_itens
${BASE} ${where} GROUP BY COALESCE(ic.fg_generico, 'I')
```

O valor para nulo é `'I'`, e não `'?'`, porque o `mysql2` trataria um `?` literal como placeholder.

```sql
-- modalidades
SELECT pc.modalidade AS nome, SUM(ic.vl_preco_total) AS vl_total, COUNT(DISTINCT pc.id_processo_compra) AS qt_processos
${BASE} ${where} GROUP BY pc.modalidade ORDER BY vl_total DESC

-- esferas: valor por esfera × tipo de compra (administrativa/judicial)
SELECT i.ds_esfera AS nome, pc.tp_compra, SUM(ic.vl_preco_total) AS vl_total
${BASE} ${where} GROUP BY i.ds_esfera, pc.tp_compra ORDER BY i.ds_esfera, pc.tp_compra

-- mensal: série temporal
SELECT DATE_FORMAT(pc.dt_compra, '%Y-%m') AS mes, SUM(ic.vl_preco_total) AS vl_total, COUNT(*) AS qt_itens
${BASE} ${where} GROUP BY mes ORDER BY mes
```

Retorna `{ fornecedores, fabricantes, hhi, genericos, modalidades, esferas, mensal }`.

---

## 6. CRUD genérico

[`crud.service.ts`](../src/crud/crud.service.ts) atende todas as tabelas com as mesmas rotas (`/crud/:tabela`). O SQL é montado a partir da definição de cada tabela em [`tables.ts`](../src/crud/tables.ts):

| Campo | Uso no SQL |
|---|---|
| `nome`, `pk` | nome da tabela e da chave primária |
| `colunas` | colunas do SELECT, INSERT e UPDATE |
| `busca` | colunas pesquisadas com `LIKE` |
| `ordem` | ordenação padrão da listagem |
| `rotuloSql` | expressão que descreve uma linha em selects de FK |
| `leitura` / `escrita` | perfis autorizados (checados antes de montar o SQL) |

Se o nome da tabela na URL não estiver em `TABELAS`, a resposta é 404 antes de qualquer SQL. Os exemplos abaixo usam a tabela `municipio`.

### Auxiliares

**`selectComRotulos`** ([crud.service.ts:129](../src/crud/crud.service.ts#L129)) gera a lista de colunas e, para cada FK, uma subquery correlacionada com o texto legível da linha referenciada, devolvida como `<coluna>__rotulo`:

```sql
t.id_municipio, t.no_municipio, t.id_estado, t.co_ibge,
(SELECT CONCAT(sg_uf, ' - ', no_estado) FROM estado WHERE estado.id_estado = t.id_estado) AS id_estado__rotulo
```

Assim o frontend mostra "ES - Espírito Santo" sem uma segunda requisição.

**`filtroBusca`** ([crud.service.ts:139](../src/crud/crud.service.ts#L139)) gera o `WHERE` da busca textual:

- um `coluna LIKE '%termo%'` para cada coluna de `busca`, unidos por `OR`;
- se o termo for só dígitos, também `pk = termo` e, quando a tabela tiver, `co_catmat`, `co_pdm`, `co_ibge` ou `co_seq_bps = termo`.

```sql
-- q = 'vit'
WHERE (t.no_municipio LIKE ?)
-- q = '3205309'
WHERE (t.no_municipio LIKE ? OR t.id_municipio = ? OR t.co_ibge = ?)
```

### C1. Listar

[crud.service.ts:36](../src/crud/crud.service.ts#L36) · `GET /crud/:tabela?q=&pagina=&tamanho=&ordem=&dir=`

```sql
SELECT ${select} FROM municipio t ${where}
ORDER BY t.no_municipio ASC, t.id_municipio ASC
LIMIT ? OFFSET ?

SELECT COUNT(*) AS n FROM municipio t ${where}
```

- Colunas: todas menos as `secreta` (hash de senha) e `ocultaNaLista` (textos longos).
- `tamanho`: 1 a 100, padrão 20. `pagina`: a partir de 1.
- `ordem` só é aceita se for uma das colunas listadas; senão usa a ordem padrão da tabela. `dir` só aceita `desc`; qualquer outro valor vira `ASC`.
- A PK entra como segundo critério de ordenação para a paginação ser estável quando há empates.
- As duas queries rodam em paralelo. Retorna `{ linhas, total, pagina, tamanho }`.

### C2. Obter

[crud.service.ts:57](../src/crud/crud.service.ts#L57) · `GET /crud/:tabela/:id`

```sql
SELECT ${select} FROM municipio t WHERE t.id_municipio = ?
```

Inclui as colunas `ocultaNaLista`, mas nunca as `secreta`. 404 se não encontrar. Também é chamada no fim de criar e atualizar para devolver o registro gravado.

### C3. Opções de FK

[crud.service.ts:66](../src/crud/crud.service.ts#L66) · `GET /crud/:tabela/opcoes?q=`

```sql
SELECT id_municipio AS id,
       CONCAT(no_municipio, ' / ', (SELECT e.sg_uf FROM estado e WHERE e.id_estado = municipio.id_estado)) AS rotulo
FROM municipio
WHERE (municipio.no_municipio LIKE ?)
ORDER BY rotulo LIMIT 50
```

Alimenta os selects com busca dos formulários. Aqui a tabela fica sem alias (`filtroBusca` recebe o nome da tabela como prefixo) porque o `rotuloSql` de algumas tabelas cita a tabela pelo nome, como o `municipio.id_estado` acima.

### C4. Criar

[crud.service.ts:76](../src/crud/crud.service.ts#L76) · `POST /crud/:tabela`

```sql
INSERT INTO municipio (no_municipio, id_estado, co_ibge) VALUES (?, ?, ?)
```

Antes do INSERT:

1. Lê do corpo só as colunas conhecidas e não automáticas, convertendo e validando por tipo (inteiro, decimal, data, `S`/`N`, enum, CNPJ, tamanho máximo). String vazia vira `NULL`.
2. Preenche as automáticas: `usuarioAtual` → id do usuário logado; `hoje` → data atual.
3. Roda o `antesDeGravar` da tabela. Em `usuario`, faz o hash da senha e põe o e-mail em minúsculas; em `processo_compra`, deriva `ano_compra` de `dt_compra`; em `item_compra`, calcula `vl_preco_total` = quantidade × preço unitário.
4. Confere os campos obrigatórios.

Depois, lê o registro com `insertId` (C2). Violações de UNIQUE, FK ou CHECK viram 409 ou 400 pelo `MysqlErrorFilter`.

### C5. Atualizar

[crud.service.ts:94](../src/crud/crud.service.ts#L94) · `PUT /crud/:tabela/:id`

```sql
UPDATE municipio SET no_municipio = ?, co_ibge = ? WHERE id_municipio = ?
```

Só atualiza as colunas enviadas no corpo (atualização parcial). Corpo sem nenhuma coluna válida → 400. `affectedRows = 0` → 404. Em `usuario`, enviar a senha vazia mantém a atual.

### C6. Excluir

[crud.service.ts:110](../src/crud/crud.service.ts#L110) · `DELETE /crud/:tabela/:id`

```sql
DELETE FROM municipio WHERE id_municipio = ?
```

O usuário não pode excluir a si mesmo. Se o registro for referenciado por outra tabela, a FK (`ON DELETE RESTRICT`) impede e a resposta é 409. A exceção é `processo_compra`: seus itens têm `ON DELETE CASCADE` e são apagados junto.

---

## 7. Importação de CSV

[`importacao.service.ts`](../src/importacao/importacao.service.ts) lê o CSV do BPS linha a linha e popula o modelo normalizado. Usa uma única conexão do pool (`getConnection`) e grava em lotes de 500 itens, cada lote numa transação.

**Fluxo de [`importar()`](../src/importacao/importacao.service.ts#L94):**

1. Conta os registros de cada tabela (I2).
2. Carrega os caches (I1).
3. Para cada linha: valida, abre a transação se o lote estiver vazio, resolve as dimensões (I3–I9) e guarda o item no lote.
4. A cada 500 itens, grava o lote (I10) e faz commit.
5. No fim, grava o lote restante e conta de novo para montar o relatório.

Linhas com erro de validação (campo obrigatório vazio, data inválida, CNPJ inválido) são ignoradas e registradas no relatório. Erros na montagem do item (UF desconhecida, número inválido ou erro do banco) fazem rollback do lote atual e abortam a importação; os lotes anteriores já estão gravados.

### I1. Caches iniciais

[importacao.service.ts:215](../src/importacao/importacao.service.ts#L215)

```sql
SELECT id_estado, sg_uf FROM estado

SELECT id_processo_compra, id_instituicao, nu_processo_compra, ano_compra, DATE_FORMAT(dt_compra, '%Y-%m-%d') AS dt_compra,
       tp_compra, modalidade, validade_compra, nu_ata FROM processo_compra
```

- Se `estado` estiver vazia, a importação para e pede para rodar `02_seed_estados.sql`.
- Os processos existentes são carregados inteiros para identificar duplicados sem consultar o banco a cada linha (ver I9).
- As demais dimensões começam com cache vazio e são preenchidas conforme aparecem.

### I2. Contagem antes e depois

[importacao.service.ts:245](../src/importacao/importacao.service.ts#L245)

```sql
SELECT (SELECT COUNT(*) FROM municipio) AS municipio,
       (SELECT COUNT(*) FROM instituicao) AS instituicao,
       -- ... fornecedor, fabricante, pdm, medicamento, processo_compra
       (SELECT COUNT(*) FROM item_compra) AS item_compra
```

A diferença entre as duas contagens dá quantos registros novos cada tabela recebeu. `inseridos` = itens novos; `existentes` = linhas válidas cujo `co_seq_bps` já existia e foram atualizadas.

### O truque do `LAST_INSERT_ID(pk)`

Os upserts de dimensão (I3–I8) seguem o mesmo padrão:

```sql
INSERT INTO tabela (...) VALUES (...)
ON DUPLICATE KEY UPDATE id_tabela = LAST_INSERT_ID(id_tabela), ...
```

Quando a linha é nova, `insertId` traz o id gerado. Quando a chave única já existe, o `UPDATE` executa `LAST_INSERT_ID(id_tabela)`, que faz o `insertId` trazer o id da linha existente. Com isso, um único comando resolve "insere ou acha" e devolve o id em qualquer caso. Cada id fica em cache, então cada dimensão vai ao banco no máximo uma vez por importação.

### I3. Município

[importacao.service.ts:272](../src/importacao/importacao.service.ts#L272)

```sql
INSERT INTO municipio (no_municipio, id_estado, co_ibge) VALUES (?, ?, ?)
ON DUPLICATE KEY UPDATE id_municipio = LAST_INSERT_ID(id_municipio), co_ibge = COALESCE(VALUES(co_ibge), co_ibge)
```

Chave única: (`no_municipio`, `id_estado`). O `COALESCE` preenche o código IBGE se o arquivo trouxer e não apaga um código já gravado quando o arquivo não tem a coluna.

### I4. Instituição

[importacao.service.ts:281](../src/importacao/importacao.service.ts#L281)

```sql
INSERT INTO instituicao (cnpj_instituicao, no_instituicao, ds_esfera, id_municipio) VALUES (?, ?, ?, ?)
ON DUPLICATE KEY UPDATE id_instituicao = LAST_INSERT_ID(id_instituicao),
  no_instituicao = IF(VALUES(no_instituicao) = 'NÃO INFORMADO', no_instituicao, VALUES(no_instituicao)),
  ds_esfera = VALUES(ds_esfera), id_municipio = VALUES(id_municipio)
```

Chave única: CNPJ. O CSV tem 276 linhas sem nome de instituição; elas entram como `NÃO INFORMADO`. O `IF` impede que esse texto sobrescreva um nome real. No sentido contrário, se o CNPJ apareceu antes sem nome e depois aparece com nome, o cache marca `semNome` e o upsert roda de novo para gravar o nome.

### I5–I8. Fornecedor, fabricante, PDM e medicamento

[importacao.service.ts:291-312](../src/importacao/importacao.service.ts#L291)

```sql
INSERT INTO fornecedor (cnpj_fornecedor, no_fornecedor) VALUES (?, ?)
ON DUPLICATE KEY UPDATE id_fornecedor = LAST_INSERT_ID(id_fornecedor), no_fornecedor = VALUES(no_fornecedor)

INSERT INTO fabricante (cnpj_fabricante, no_fabricante) VALUES (?, ?)
ON DUPLICATE KEY UPDATE id_fabricante = LAST_INSERT_ID(id_fabricante), no_fabricante = VALUES(no_fabricante)

INSERT INTO pdm (co_pdm, no_pdm, co_classe, no_classe) VALUES (?, ?, ?, ?)
ON DUPLICATE KEY UPDATE id_pdm = LAST_INSERT_ID(id_pdm), no_pdm = VALUES(no_pdm),
  co_classe = VALUES(co_classe), no_classe = VALUES(no_classe)

INSERT INTO medicamento (co_catmat, ds_item, id_pdm) VALUES (?, ?, ?)
ON DUPLICATE KEY UPDATE id_medicamento = LAST_INSERT_ID(id_medicamento), ds_item = VALUES(ds_item), id_pdm = VALUES(id_pdm)
```

Chaves únicas: CNPJ (fornecedor e fabricante), `co_pdm` e `co_catmat`. Os nomes e descrições são atualizados com o valor do arquivo; prevalece a primeira ocorrência de cada chave na importação, porque depois dela o id já está em cache.

### I9. Processo de compra

[importacao.service.ts:322](../src/importacao/importacao.service.ts#L322)

```sql
INSERT INTO processo_compra (id_instituicao, id_usuario_cadastro, nu_processo_compra, nu_ata, ano_compra,
  dt_compra, tp_compra, modalidade, validade_compra) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
```

INSERT simples, sem upsert, porque `processo_compra` não tem chave única natural. No CSV, (instituição, nº do processo, ano) não identifica um processo: o mesmo número aparece com datas, modalidades e atas diferentes (959 combinações viram 1.516 processos). Por isso a deduplicação é feita em memória, com uma chave formada por todos os atributos (`chaveProcesso`): instituição, número, ano, data, tipo, modalidade, validade e ata. O cache começa com os processos já gravados (I1), então reimportar o mesmo arquivo não duplica processos.

### I10. Lote de itens

[importacao.service.ts:349](../src/importacao/importacao.service.ts#L349)

```sql
INSERT INTO item_compra (co_seq_bps, id_processo_compra, id_medicamento, id_fornecedor, id_fabricante,
  id_usuario_insercao, dt_insercao, fg_generico, registro_anvisa, un_fornecimento, un_medida_capacidade,
  sg_unidade_medida, vl_capacidade, qt_medicamento, vl_preco_unitario, vl_preco_total, ds_observacao)
VALUES ?
ON DUPLICATE KEY UPDATE id_processo_compra = VALUES(id_processo_compra), id_medicamento = VALUES(id_medicamento),
  -- ... todas as colunas, exceto co_seq_bps e id_usuario_insercao
  ds_observacao = VALUES(ds_observacao)
COMMIT
```

- `VALUES ?` recebe um array de arrays: o `mysql2` expande em `VALUES (...), (...), ...`, um único INSERT para até 500 linhas.
- `co_seq_bps` é UNIQUE: reimportar o arquivo atualiza os itens em vez de duplicar.
- `id_usuario_insercao` fica fora do UPDATE para preservar quem inseriu o item pela primeira vez.
- Em caso de erro, faz rollback do lote e propaga o erro.

---

## 8. Scripts de linha de comando

Os scripts em [`src/scripts/`](../src/scripts) rodam fora da API, depois do build (`npm run build`).

### S1. Criar banco

[criar-banco.ts:19](../src/scripts/criar-banco.ts#L19) · `npm run db:criar`

Conecta sem banco selecionado (ele pode ainda não existir) e com `multipleStatements: true`, e executa cada arquivo `.sql` de `database/` em ordem alfabética. **Atenção:** `01_schema.sql` apaga e recria todas as tabelas.

### S2. Criar admin

[criar-admin.ts:20](../src/scripts/criar-admin.ts#L20) · `npm run criar-admin -- <email> <senha> "<nome>"`

```sql
INSERT INTO usuario (no_usuario, ds_email, ds_senha_hash, tp_perfil, fg_ativo)
VALUES (?, ?, ?, 'ADMIN', 'S')
ON DUPLICATE KEY UPDATE ds_senha_hash = VALUES(ds_senha_hash), tp_perfil = 'ADMIN', fg_ativo = 'S'
```

Cria o primeiro usuário ADMIN, necessário para o primeiro login. Se o e-mail já existir, redefine a senha e garante que o usuário seja ADMIN e ativo, o que também serve para recuperar acesso.

### S3. Usuário da importação

[importar.ts:18](../src/scripts/importar.ts#L18) · `npm run importar -- <arquivo.csv> [email]`

```sql
SELECT id_usuario FROM usuario WHERE ds_email = ?                                  -- com e-mail
SELECT id_usuario FROM usuario WHERE tp_perfil = 'ADMIN' ORDER BY id_usuario LIMIT 1  -- sem e-mail
```

Define em nome de quem os registros importados ficam (`id_usuario_cadastro` e `id_usuario_insercao`). Depois chama a mesma importação da seção 7.

---

## 9. DDL e seed

### `database/01_schema.sql`

[01_schema.sql](../database/01_schema.sql) cria o banco `bps` (utf8mb4, collation `utf8mb4_0900_ai_ci`, que ignora acento e caixa nas comparações) e as dez tabelas, depois de apagar as existentes com `FOREIGN_KEY_CHECKS = 0`.

| Tabela | Chave única natural | Observações |
|---|---|---|
| `estado` | `sg_uf`, `no_estado` | CHECK: `sg_uf` com 2 letras maiúsculas |
| `municipio` | (`no_municipio`, `id_estado`); `co_ibge` | `co_ibge` aceita nulo |
| `fabricante`, `fornecedor`, `instituicao` | CNPJ | CHECK: CNPJ com 14 dígitos |
| `usuario` | `ds_email` | CHECK: perfil `ADMIN`/`OPERADOR`/`CONSULTA`; `fg_ativo` `S`/`N` |
| `pdm` | `co_pdm` | `no_classe` com 100 caracteres `[AJUSTE]` |
| `medicamento` | `co_catmat` | `ds_item` com 600 caracteres `[AJUSTE]` |
| `processo_compra` | — | CHECK: ano entre 2000 e 2100, validade > 0; índices em `ano_compra`, `dt_compra` e (`id_instituicao`, `nu_processo_compra`, `ano_compra`) |
| `item_compra` | `co_seq_bps` | CHECK: quantidade > 0, preços ≥ 0, `fg_generico` `S`/`N`/nulo |

Todas as FKs são `ON DELETE RESTRICT ON UPDATE CASCADE`, exceto `item_compra → processo_compra`, que é `ON DELETE CASCADE`. O InnoDB cria automaticamente um índice para cada FK, então os JOINs de `BASE` usam índice em todas as junções. Os `[AJUSTE]` são diferenças em relação ao modelo lógico, explicadas no README.

### `database/02_seed_estados.sql`

[02_seed_estados.sql](../database/02_seed_estados.sql) insere as 27 UFs com `ON DUPLICATE KEY UPDATE`, então pode ser rodado mais de uma vez. É necessário porque o CSV do BPS traz só a sigla do estado.

---

## 10. Observações de desempenho

Pontos a ter em mente ao mexer nas queries ou ao investigar lentidão. Não são problemas conhecidos, só o comportamento atual.

- **`ATIPICOS` é recalculado em toda query de dashboard** que exclui atípicos. Ele percorre `item_compra` inteira duas vezes (as duas referências a `ORDENADOS`) com funções de janela. O resumo do mapa roda 3 queries com esse filtro, e o mercado roda 7, todas em paralelo. Se a base crescer muito, é o primeiro candidato a virar tabela materializada ou coluna calculada na importação.
- **Filtros sem índice próprio:** `i.ds_esfera`, `pc.tp_compra` e `ic.un_fornecimento` não têm índice. `ano_compra`, `dt_compra`, `sg_uf`, `co_catmat` e as FKs têm.
- **Subqueries correlacionadas no CRUD:** `selectComRotulos` roda uma subquery por FK por linha. Com páginas de no máximo 100 linhas e busca pela PK da tabela referenciada, o custo é baixo.
- **`LIKE '%termo%'`** (busca do CRUD e autocomplete de medicamento) não usa índice e varre a tabela. Nas tabelas de dimensão isso é aceitável; em `item_compra` a busca textual é só por `registro_anvisa` e `un_fornecimento`.
- **`COUNT(*)` da listagem** roda a cada página. Em `item_compra`, com busca, também é uma varredura.
- **Importação:** o custo dominante é o INSERT em lote; os caches em memória evitam ir ao banco para dimensões já vistas.
