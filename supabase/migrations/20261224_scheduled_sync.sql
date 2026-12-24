-- Agendamento da sincronização pelo Supabase: a cada 15 minutos o banco pede uma
-- execução do robô ao GitHub Actions (workflow_dispatch). O agendamento do próprio
-- GitHub atrasa horas, e a EA só guarda as 10 últimas partidas de cada tipo.
--
-- Precisa do segredo "github_dispatch_token" no cofre (Integrations → Vault): token
-- fine-grained do GitHub, só deste repositório, com Actions: read and write. O valor é
-- colocado pelo dono no painel, nunca aqui.
--
-- Para conferir: cron.job_run_details (a tarefa rodou?) e net._http_response (o que o
-- GitHub respondeu nas últimas 6 horas; 200 ou 204 = pedido aceito).

create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;

-- Fora do schema public: a API do Supabase não expõe esta função.
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create or replace function private.request_club_sync()
returns bigint
language plpgsql
set search_path = ''
as $$
declare
  token text;
begin
  select btrim(decrypted_secret, E' \t\r\n') into token
  from vault.decrypted_secrets
  where name = 'github_dispatch_token';

  if token is null or token = '' then
    raise exception 'Falta o segredo github_dispatch_token no cofre do Supabase';
  end if;

  -- Sem club_id: o robô sincroniza todos os clubes com dados velhos.
  return net.http_post(
    url := 'https://api.github.com/repos/IagoLeal1/ProClubsStats/actions/workflows/sync-clubs.yml/dispatches',
    body := jsonb_build_object('ref', 'main'),
    headers := jsonb_build_object(
      'Authorization', 'Bearer ' || token,
      'Accept', 'application/vnd.github+json',
      'Content-Type', 'application/json',
      'User-Agent', 'fc-clubs-stats',
      'X-GitHub-Api-Version', '2022-11-28'
    ),
    timeout_milliseconds := 10000
  );
end;
$$;

revoke all on function private.request_club_sync() from public, anon, authenticated;

-- Mesmo nome = atualiza a tarefa existente (pode rodar de novo sem duplicar).
select cron.schedule('sync-clubs', '*/15 * * * *', 'select private.request_club_sync()');
