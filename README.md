# FC Clubs Stats

Estatísticas para clubes do **EA SPORTS FC 27 Pro Clubs** — um mini Sofascore/Tracker:
pesquise um clube e veja resumo, jogadores, rankings internos, histórico de partidas e
(em breve) formações.

O diferencial é o **histórico próprio**: a EA só expõe as 10 partidas mais recentes de cada
tipo. Cada sincronização salva as partidas novas no nosso banco, e nada é apagado — com o
tempo o clube acumula 100, 500, 1000 partidas.

## Stack

Next.js 16 (App Router, Server Components, Server Actions) · TypeScript strict ·
Tailwind CSS 4 · shadcn/ui · Supabase (PostgreSQL) · Zod · ESLint · deploy na Vercel.

## Como rodar

Requisitos: Node.js ≥ 20.9 e um projeto no [Supabase](https://supabase.com) (o plano grátis serve).

```bash
npm install
cp .env.example .env.local   # preencha as variáveis (abaixo)
npm run dev                  # http://localhost:3000
```

### 1. Banco de dados

No painel do Supabase → **SQL Editor**, cole e rode [`supabase/schema.sql`](supabase/schema.sql).
O script é idempotente (pode rodar de novo sem erro).

### 2. Variáveis de ambiente (`.env.local`)

| Variável | Onde achar | Uso |
| -------- | ---------- | --- |
| `NEXT_PUBLIC_SUPABASE_URL` | Project Settings → API | URL do projeto |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Project Settings → API (anon / publishable) | Leituras no servidor (RLS somente-select) |
| `SUPABASE_SERVICE_ROLE_KEY` | Project Settings → API (service_role / secret) | Escrita da sincronização — **somente servidor** |
| `EA_API_BASE_URL` | opcional | Sobrescreve `https://proclubs.ea.com/api/fc` |
| `GITHUB_DISPATCH_TOKEN` | opcional (produção) | Faz o "Atualizar" pedir a sincronização ao GitHub Actions |
| `NEXT_PUBLIC_SITE_URL` | opcional | URL pública para prévias de link (na Vercel é detectada) |

A service role nunca chega ao browser: os módulos que a usam importam `server-only`, e o
build falha se algum Client Component tentar importá-los.

### Scripts

```bash
npm run dev        # desenvolvimento
npm run lint       # ESLint
npm run typecheck  # gera tipos de rota do Next + tsc --noEmit
npm run build      # build de produção
npm run sync       # sincroniza clubes com dados velhos (CLUB_ID=… para um clube)
```

## Deploy na Vercel

1. Importe o repositório na Vercel e configure as variáveis do Supabase (Production e Preview).
2. **Sincronização pelo GitHub Actions.** A EA (Akamai) bloqueia os IPs da Vercel/AWS — testado:
   HTTP 403 a partir da Vercel, HTTP 200 a partir do GitHub Actions com Node 22+ (o Node 20 é
   bloqueado pela "impressão digital" da conexão). Por isso quem conversa com a EA em produção é
   o workflow [`.github/workflows/sync-clubs.yml`](.github/workflows/sync-clubs.yml) (grátis em
   repositório público), que grava direto no Supabase. Configure em
   **Settings → Secrets and variables → Actions**:

   | Tipo | Nome | Valor |
   | ---- | ---- | ----- |
   | Variable | `NEXT_PUBLIC_SUPABASE_URL` | URL do projeto |
   | Variable | `NEXT_PUBLIC_SUPABASE_ANON_KEY` | chave publicável |
   | Secret | `SUPABASE_SERVICE_ROLE_KEY` | chave secreta |

   Para adicionar um clube novo manualmente: **Actions → Sincronizar clubes → Run workflow** com
   o ID do clube na EA.
3. **Agendamento a cada 15 min.** Quem chama o workflow é o próprio Supabase (pg_cron + pg_net,
   [`20261224_scheduled_sync.sql`](supabase/migrations/20261224_scheduled_sync.sql)): o
   agendamento do GitHub atrasa horas e só fica de reserva
   ([`sync-clubs-reserva.yml`](.github/workflows/sync-clubs-reserva.yml)). No painel do Supabase,
   em **Integrations → Vault**, crie o segredo `github_dispatch_token` com um token
   *fine-grained* igual ao do passo 4.
4. **Opcional — "Atualizar" na hora.** Crie um token *fine-grained* no GitHub com acesso só a
   este repositório e permissão **Actions: Read and write**, e coloque em `GITHUB_DISPATCH_TOKEN`
   na Vercel. Aí o botão "Atualizar" e a abertura de um clube com dados velhos pedem a
   sincronização ao Actions (os dados chegam em 1–2 min). Sem o token, vale o agendamento.

Localmente (rede residencial) a EA responde normalmente: o site sincroniza direto, sem Actions.

## Arquitetura

Visão geral interativa em [`/arquitetura`](https://pro-clubs-stats-two.vercel.app/arquitetura) (textos em [`src/components/architecture/content.ts`](src/components/architecture/content.ts); atualize junto quando a arquitetura mudar).

```
src/
├── app/                      # rotas (Server Components por padrão)
│   ├── page.tsx              # /            busca + clubes recentes
│   ├── search/               # /search      resultados da EA + clubes já salvos
│   ├── clubs/[clubId]/       # dashboard, players, matches, sessions, records, team-of-the-week, awards, formations
│   ├── actions/sync-club.ts  # Server Actions: abrir clube / atualizar
├── components/
│   ├── clubs/ players/ matches/ formations/ layout/
│   └── ui/                   # shadcn/ui
├── lib/
│   ├── ea/                   # ÚNICA camada que fala com a EA
│   │   ├── client.ts         # EAClient: base URL, headers, timeout, retries, parse + Zod
│   │   ├── types.ts          # schemas Zod das respostas da EA (formato externo)
│   │   ├── mappers.ts        # EA → modelos internos (ClubSnapshot, PlayerSnapshot, MatchSnapshot)
│   │   ├── clubs.ts players.ts matches.ts
│   │   └── constants.ts positions.ts errors.ts
│   ├── db/                   # Supabase: clientes + repositórios (linhas ↔ modelos internos)
│   ├── stats/                # métricas derivadas (aproveitamento, G+A, rankings, ordenação)
│   ├── env.ts errors.ts format.ts
├── services/sync/            # orquestração da sincronização (idempotente)
scripts/sync-clubs.ts         # sincronização fora da Vercel (GitHub Actions)
└── types/                    # modelos de domínio + tipos do banco
```

Separação de camadas: **EA (externo) → mappers → modelos internos → repositórios (banco) → UI**.
Componentes nunca veem o formato da EA nem linhas do banco.

### Fluxo de sincronização

```
pesquisa → resultado da EA → "Ver estatísticas" (Server Action)
  → clubs/info + overallStats      → upsert clubs        (falha aqui = erro para o usuário)
  → members/stats                  → upsert players      (ex-membros: is_member = false)
  → clubs/matches (liga/playoff/amistoso, em paralelo)
      → upsert matches por (club_id, fingerprint)        (antigas nunca são apagadas)
      → upsert match_team_stats por (match_id, side)
      → vincula jogadores (ID EA ↔ gamertag) e upsert player_match_stats por (match_id, player_id)
  → redirect para o dashboard
```

- **Idempotente**: tudo é upsert sobre unique constraints; rodar duas vezes não duplica nada.
- **Dados parciais**: falha em jogadores ou em um tipo de partida não aborta — vira aviso.
- **Proteção da EA**: o mesmo clube não é ressincronizado em menos de 2 minutos.
- **Gatilhos**: Supabase a cada 15 min (chama o GitHub Actions); botão "Atualizar"; abertura do
  clube com dados com mais de 20 min (em segundo plano). Onde a EA bloqueia o servidor (Vercel),
  os dois últimos pedem a sincronização ao GitHub Actions (`requestClubSync`).
- **Fingerprint**: `ea:<matchId>`; sem ID confiável, `fp:sha256(clube|adversário|data|placar)`.

### Banco

`clubs`, `players`, `matches`, `match_team_stats`, `player_match_stats`, `player_match_events`
(contadores crus da EA), `club_progress`, `player_progress`, `formations`, `formation_players` —
ver [`supabase/schema.sql`](supabase/schema.sql).

Decisões em relação ao modelo inicial:

- `clubs`: unicidade é `(ea_club_id, platform)` — o ID da EA é por plataforma.
- `matches`: a EA não diz quem foi mandante → em vez de `home_club_name/away_club_name`,
  guardamos `opponent_*` do ponto de vista do clube, mais `match_type`.
- `match_team_stats` (nova): estatísticas agregadas de cada equipe, usadas na comparação.
- `players`: a EA lista membros só pelo gamertag; unicidade `(club_id, name)` e
  `ea_player_id` preenchido a partir das partidas.

### Tratamento de erros

| Situação | Comportamento |
| -------- | ------------- |
| Clube não encontrado | Busca vazia com dica; `clubs/info` 500 `INVALID_CLUB_ID` → mensagem própria |
| EA indisponível / timeout / 429 | Retry com backoff (2×) e mensagem amigável |
| Resposta inválida | Validação Zod → erro `invalid_response`; partidas malformadas são ignoradas individualmente |
| Banco indisponível | `DatabaseError` → mensagem amigável; páginas mostram error boundary com "Tentar novamente" |
| Dados parciais | Sincronização continua e mostra avisos |

Stack traces ficam só no log do servidor.

## Integração com a EA

Detalhes, respostas e pendências em [`docs/ea-endpoints.md`](docs/ea-endpoints.md).

**Funcionando (validado contra a API real):** busca por nome e por ID, dados do clube, escudo,
skill rating, recorde, membros com estatísticas, partidas de liga e amistosos com estatísticas
por equipe e por jogador.

**Bloqueado:** chamadas a partir da Vercel (HTTP 403 do Akamai) — resolvido sincronizando pelo
GitHub Actions (ver Deploy).

**Pendente de validação:** partidas de playoff (sem amostra), cartões amarelos e interceptações
(sem campo), mandante/visitante (sem campo), códigos de posição além de CB/CM/ST, nome da
região, semântica de `winnerByDnf`.

## Funcionalidades

- **Dashboard**: campanha, aproveitamento, últimos jogos, atalho para a última noite, time da
  semana, fase do elenco, evolução do skill rating e rankings do elenco (inclui MVPs).
- **Jogadores** e **perfil de cada jogador**: temporada (EA) com posição no elenco, histórico
  salvo, gráfico de notas, melhor partida, rendimento por posição (nota em cada setor) e
  parcerias.
- **Raio-X** (perfil): números da temporada por jogo (gols, assistências, passes, desarmes,
  % de acerto, MVPs, nota) com a barra do percentil dentro do elenco, estilo Sofascore.
- **Impacto em campo**: aproveitamento do time com e sem cada jogador (compara quando há 3+
  jogos dos dois lados).
- **O cara decisivo**: cada gol vale a parte dele nos pontos do jogo (no 2×1, 1,5; no 2×0, 1;
  no 8×1, 0,375) e quem marca e quem dá a assistência levam esse valor. Destaque na visão
  geral, ranking em Recordes, "Decisivo da noite", "Decisivo do mês" e selo no perfil.
- **Duelo x1** (`/clubs/[clubId]/players/[a]/vs/[b]`): gols, assistências, pré-assistências,
  passes certos e errados, conversão e desarmes lado a lado, em três abas: jogando juntos
  (só os jogos com os dois em campo), todos os jogos salvos (totais) e por jogo (médias), com
  placar de estatísticas vencidas, campanha dos dois
  juntos e com só um deles, e card de prévia para o WhatsApp.
- **Rei do x1** (`/clubs/[clubId]/players/x1`): todos contra todos no elenco com o mesmo duelo
  (mínimo de 5 jogos juntos), em tabela de campeonato (3 pontos por vitória, 1 por empate,
  saldo de estatísticas vencidas) e grade com o placar de cada confronto.
- **Pré-assistências e interceptações**: lidas dos contadores de eventos da EA desde
  26/10/2026 (ver [`docs/ea-endpoints.md`](docs/ea-endpoints.md)). Aparecem na partida, no
  resumo da noite (Armador e Ladrão de bola), nos prêmios do mês, nos recordes e no perfil.
- **Tipos de gol** (pé fraco, cobertura, de primeira, na trave): dos mesmos contadores, na
  visão geral (total do clube e quem lidera cada tipo) e no perfil.
- **Jogos apertados**: campanha nas partidas decididas por até 1 gol e quem tem nota melhor
  nelas do que no geral.
- **Prêmios do mês**: Bola de Ouro, artilheiro, garçom, muralha (desarmes) e bagre do mês, com
  card para o WhatsApp.
- **Em alta / em baixa**: média dos últimos 5 jogos comparada com a média da temporada; ±0,3
  ou mais marca a fase (precisa de 3+ partidas salvas).
- **Time da semana** (segunda a domingo, horário de Brasília): titulares por setor num 4-3-3,
  pela nota média de quem jogou ao menos um terço das partidas da semana; craque, banco e
  card para o WhatsApp.
- **Partidas** agrupadas por noite (partidas a menos de 3 h uma da outra) e **resumo da noite**
  com MVP, artilheiro, garçom e notas — com botão de compartilhar.
- **Recordes**: goleadas, sequências, cansaço da noite (aproveitamento do 1º ao último jogo e
  1ª × 2ª metade), atuações individuais, hat-tricks, duplas e conexões de assistência
  (somente as garantidas pelos números de cada partida — a EA não informa lance a lance).
- **Prévias para WhatsApp**: links do resumo da noite, do time da semana, dos prêmios do mês,
  das formações e do perfil geram imagem com os números (`opengraph-image.tsx`, fontes Barlow em `assets/fonts`, licença SIL
  OFL).
- **Evolução do skill rating**: a EA só informa o valor atual; cada jogo de liga novo vira um
  ponto em `club_progress`.
- **Divisão e acessos**: divisão atual e melhor (só a busca do ranking geral da EA informa),
  acessos e quedas, no topo do clube e num card do painel; cada jogo de liga registra a divisão
  em `club_progress` para mostrar as subidas e quedas.
- **Evolução do Pro**: o OVR de cada membro é registrado em `player_progress` a cada
  sincronização (por nº de jogos), com gráfico no perfil e "Quem mais subiu de OVR" na lista de
  jogadores. Bancos antigos: rode
  [`20261015_division_and_player_progress.sql`](supabase/migrations/20261015_division_and_player_progress.sql).

## Montador de formação

`/clubs/[clubId]/formations` — escolha um dos 27 esquemas prontos (linha de 4, de 3 e de 5,
com variações como "4-3-3 (ofensivo)" e "4-1-2-1-2 (aberto)") ou monte o seu: a prancheta deixa
**arrastar cada carta** (ou mover com as setas do teclado) — a sigla acompanha a região do campo
— e **subir ou descer a linha inteira** (defesa, meio, ataque) pelas alças ao lado. Mexeu, vira
"personalizado" (ex.: "3-5-2 personalizado") e dá para voltar ao esquema de partida. Clique em
cada posição e defina jogador (ou IA), a sigla, o arquétipo do FC 27, até 6 pontos fortes
(atributos como Curva e Passe curto) e uma observação. Ao
escolher o jogador, o montador mostra a nota de cada um naquele setor e sugere quem rende mais.
Também dá para definir capitão e cobradores de pênalti, falta e escanteio, e guardar o **código
da tática no FC** (gerado pelo próprio jogo ao compartilhar a tática; o site só guarda e mostra
com botão de copiar).

Abrir uma formação mostra a **escalação de TV**: cartas estilo FUT (OVR, vaga, arquétipo, nota
no setor e fase), **linhas de química** ligando quem dá assistência para quem entre os
escalados, ficha do time, bola parada e o plano de jogo de cada vaga. A edição fica em
`/formations/[id]/edit`.

- Arquétipos, atributos e esquemas são dados em [`src/lib/formations/`](src/lib/formations/) —
  se a EA mudar algo num patch, só esses arquivos mudam.
- Trocar o esquema remapeia as vagas por setor e proximidade (o atacante continua atacante).
- O servidor valida sigla e coordenadas de cada vaga (dentro do campo, goleiro fixo no gol) e
  calcula o nome do esquema a partir delas.
- Bancos criados antes desta versão: rode, nesta ordem,
  [`20261005_formation_slots.sql`](supabase/migrations/20261005_formation_slots.sql),
  [`20261006_formation_roles.sql`](supabase/migrations/20261006_formation_roles.sql),
  [`20261006_formation_free_layout.sql`](supabase/migrations/20261006_formation_free_layout.sql) e
  [`20261006_formation_game_code.sql`](supabase/migrations/20261006_formation_game_code.sql).

> Sem login nesta versão: qualquer pessoa com o link pode editar as formações.

## Próximos passos sugeridos

- Proteger a edição de formações (ex.: código do clube) quando o link circular além do grupo.
- Estatísticas por jogador calculadas a partir do histórico salvo (não só o total da EA).
- Filtro de partidas por tipo e por adversário.
- Tratar troca de gamertag (mesmo `ea_player_id` com nome diferente).
