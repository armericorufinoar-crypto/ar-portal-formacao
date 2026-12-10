-- m663_crm_chamadas.sql  ·  CRM: registo de chamadas (resultado e próximo passo)
-- Repetível sem erro. Só equipa formativa (admin e trainer) lê e escreve.
-- O próximo passo de uma chamada cria um agendamento em av_crm_events (aparece na Agenda e segue para o Google);
-- aqui guarda-se só a ligação a esse agendamento. Se já usaste m663, muda só o número do ficheiro.

create table if not exists public.av_crm_calls (
  id              uuid primary key default gen_random_uuid(),
  deal_id         text not null references public.av_crm_deals(id) on delete cascade,
  called_at       timestamptz not null default now(),
  result          text not null check (result in ('atendeu','nao_atendeu','caixa_voz','ocupado','numero_errado')),
  note            text,
  next_step       text,
  next_event_id   uuid references public.av_crm_events(id) on delete set null,
  created_by      uuid default auth.uid(),
  created_by_name text,
  created_at      timestamptz not null default now()
);

create index if not exists av_crm_calls_deal_idx on public.av_crm_calls (deal_id, called_at desc);
create index if not exists av_crm_calls_when_idx on public.av_crm_calls (called_at desc);

alter table public.av_crm_calls enable row level security;

drop policy if exists av_crm_calls_equipa on public.av_crm_calls;
create policy av_crm_calls_equipa on public.av_crm_calls
  for all to authenticated
  using (exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')))
  with check (exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')));

revoke all on public.av_crm_calls from anon;
grant select, insert, update, delete on public.av_crm_calls to authenticated;

-- Verificação (correr depois):
--   select policyname, cmd from pg_policies where tablename = 'av_crm_calls';
--   Esperado: 1 política (av_crm_calls_equipa, ALL). Como colaborador, select * deve devolver 0 linhas.
