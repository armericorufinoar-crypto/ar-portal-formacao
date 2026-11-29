-- m540_agendamentos.sql
-- Agendamentos (ligações, WhatsApp, reuniões, visitas, tarefas) para:
--   · CRM real     -> public.av_crm_events  (admin e formador)
--   · CRM de treino -> public.av_sim_events (cada utilizador vê só os seus; admin vê todos)
-- Liga o agendamento pendente mais próximo a av_crm_deals.next_step / next_contact_date.
-- Idempotente: pode ser executado várias vezes sem duplicar nada.
-- Pré-requisitos: av_crm_deals, av_sim_deals, av_profiles (já existem).

begin;

-- 1. Tabelas (o tipo da coluna deal_id é lido das tabelas de negócios, para não depender de uuid/text)
do $do$
declare
  t_crm text;
  t_sim text;
begin
  select format_type(a.atttypid, a.atttypmod) into t_crm
    from pg_attribute a
   where a.attrelid = 'public.av_crm_deals'::regclass and a.attname = 'id' and not a.attisdropped;
  select format_type(a.atttypid, a.atttypmod) into t_sim
    from pg_attribute a
   where a.attrelid = 'public.av_sim_deals'::regclass and a.attname = 'id' and not a.attisdropped;

  if t_crm is null or t_sim is null then
    raise exception 'm540: não encontrei av_crm_deals.id ou av_sim_deals.id';
  end if;

  execute format($f$
    create table if not exists public.av_crm_events (
      id              uuid primary key default gen_random_uuid(),
      deal_id         %s not null references public.av_crm_deals(id) on delete cascade,
      kind            text not null default 'tarefa'
                      check (kind in ('ligacao','whatsapp','reuniao','visita','tarefa','outro')),
      title           text not null check (char_length(btrim(title)) between 1 and 120),
      note            text check (note is null or char_length(note) <= 500),
      starts_at       timestamptz not null,
      duration_min    integer not null default 30 check (duration_min between 5 and 480),
      done            boolean not null default false,
      done_at         timestamptz,
      created_by      uuid default auth.uid() references auth.users(id) on delete set null,
      created_by_name text,
      created_at      timestamptz not null default now(),
      updated_at      timestamptz not null default now()
    )$f$, t_crm);

  execute format($f$
    create table if not exists public.av_sim_events (
      id              uuid primary key default gen_random_uuid(),
      deal_id         %s not null references public.av_sim_deals(id) on delete cascade,
      user_id         uuid not null default auth.uid() references auth.users(id) on delete cascade,
      mode            text not null default 'guiado' check (mode in ('guiado','negocio')),
      kind            text not null default 'tarefa'
                      check (kind in ('ligacao','whatsapp','reuniao','visita','tarefa','outro')),
      title           text not null check (char_length(btrim(title)) between 1 and 120),
      note            text check (note is null or char_length(note) <= 500),
      starts_at       timestamptz not null,
      duration_min    integer not null default 30 check (duration_min between 5 and 480),
      done            boolean not null default false,
      done_at         timestamptz,
      created_at      timestamptz not null default now(),
      updated_at      timestamptz not null default now()
    )$f$, t_sim);
end
$do$;

create index if not exists av_crm_events_deal_idx on public.av_crm_events (deal_id);
create index if not exists av_crm_events_due_idx  on public.av_crm_events (starts_at) where not done;
create index if not exists av_sim_events_deal_idx on public.av_sim_events (deal_id);
create index if not exists av_sim_events_user_idx on public.av_sim_events (user_id, starts_at) where not done;

-- Coluna que diz qual o agendamento que alimenta o «próximo passo» do negócio (só no CRM real)
alter table public.av_crm_deals add column if not exists next_event_id uuid;

-- 2. Funções e triggers
create or replace function public.av_events_touch() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  if new.done then
    if tg_op = 'INSERT' or not old.done then
      new.done_at := coalesce(new.done_at, now());
    end if;
  else
    new.done_at := null;
  end if;
  return new;
end $$;

-- Recalcula o próximo passo de um negócio a partir do agendamento pendente mais próximo
create or replace function public.av_crm_recalc_next(p_deal public.av_crm_events.deal_id%type)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_stage   text;
  v_next_id uuid;
  v_ev      record;
begin
  select stage, next_event_id into v_stage, v_next_id
    from public.av_crm_deals where id = p_deal;
  if not found then return; end if;

  -- negócio fechado: não há próximo passo
  if v_stage in ('GANHO','PERDIDO') then
    if v_next_id is not null then
      update public.av_crm_deals
         set next_step = null, next_contact_date = null, next_event_id = null
       where id = p_deal;
    end if;
    return;
  end if;

  select id, title, starts_at into v_ev
    from public.av_crm_events
   where deal_id = p_deal and not done
   order by starts_at
   limit 1;

  if found then
    update public.av_crm_deals
       set next_step = v_ev.title,
           next_contact_date = (v_ev.starts_at at time zone 'Africa/Luanda')::date,
           next_event_id = v_ev.id
     where id = p_deal
       and (next_step is distinct from v_ev.title
            or next_contact_date is distinct from (v_ev.starts_at at time zone 'Africa/Luanda')::date
            or next_event_id is distinct from v_ev.id);
  elsif v_next_id is not null then
    -- só limpa se o próximo passo vinha de um agendamento (não apaga o que foi escrito à mão)
    update public.av_crm_deals
       set next_step = null, next_contact_date = null, next_event_id = null
     where id = p_deal;
  end if;
end $$;

create or replace function public.av_crm_events_sync() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    perform public.av_crm_recalc_next(old.deal_id);
    return old;
  end if;
  perform public.av_crm_recalc_next(new.deal_id);
  if tg_op = 'UPDATE' and old.deal_id is distinct from new.deal_id then
    perform public.av_crm_recalc_next(old.deal_id);
  end if;
  return new;
end $$;

create or replace function public.av_crm_deal_stage_next() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.av_crm_recalc_next(new.id);
  return new;
end $$;

-- No CRM de treino, concluir um agendamento conta como contacto (actualiza a «última actividade»)
create or replace function public.av_sim_events_activity() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.done and (tg_op = 'INSERT' or not old.done) then
    update public.av_sim_deals
       set last_activity = (now() at time zone 'Africa/Luanda')::date
     where id = new.deal_id;
  end if;
  return new;
end $$;

drop trigger if exists av_crm_events_touch on public.av_crm_events;
create trigger av_crm_events_touch before insert or update on public.av_crm_events
  for each row execute function public.av_events_touch();

drop trigger if exists av_crm_events_sync on public.av_crm_events;
create trigger av_crm_events_sync after insert or update or delete on public.av_crm_events
  for each row execute function public.av_crm_events_sync();

drop trigger if exists av_crm_deals_stage_next on public.av_crm_deals;
create trigger av_crm_deals_stage_next after update of stage on public.av_crm_deals
  for each row when (old.stage is distinct from new.stage)
  execute function public.av_crm_deal_stage_next();

drop trigger if exists av_sim_events_touch on public.av_sim_events;
create trigger av_sim_events_touch before insert or update on public.av_sim_events
  for each row execute function public.av_events_touch();

drop trigger if exists av_sim_events_activity on public.av_sim_events;
create trigger av_sim_events_activity after insert or update on public.av_sim_events
  for each row execute function public.av_sim_events_activity();

-- 3. RLS
alter table public.av_crm_events enable row level security;
alter table public.av_sim_events enable row level security;

-- CRM real: administração e formadores
drop policy if exists av_crm_events_staff on public.av_crm_events;
create policy av_crm_events_staff on public.av_crm_events
  for all to authenticated
  using (exists (select 1 from public.av_profiles p
                  where p.user_id = auth.uid() and p.role in ('admin','trainer')))
  with check (exists (select 1 from public.av_profiles p
                       where p.user_id = auth.uid() and p.role in ('admin','trainer')));

-- CRM de treino: cada um nos seus negócios; a administração vê tudo
drop policy if exists av_sim_events_own on public.av_sim_events;
create policy av_sim_events_own on public.av_sim_events
  for all to authenticated
  using (user_id = auth.uid()
         or exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role = 'admin'))
  with check (
    (user_id = auth.uid()
     and exists (select 1 from public.av_sim_deals d where d.id = deal_id and d.user_id = auth.uid()))
    or exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role = 'admin'));

revoke all on public.av_crm_events from anon;
revoke all on public.av_sim_events from anon;
grant select, insert, update, delete on public.av_crm_events to authenticated;
grant select, insert, update, delete on public.av_sim_events to authenticated;

-- 4. Migração: cada próximo passo já escrito num negócio aberto passa a ser um agendamento (às 09:00, hora de Luanda)
insert into public.av_crm_events (deal_id, kind, title, starts_at, created_by_name)
select d.id, 'tarefa', left(btrim(d.next_step), 120),
       ((d.next_contact_date::timestamp + time '09:00') at time zone 'Africa/Luanda'),
       'Migração m540'
  from public.av_crm_deals d
 where d.stage not in ('GANHO','PERDIDO')
   and d.next_step is not null and btrim(d.next_step) <> ''
   and d.next_contact_date is not null
   and not exists (select 1 from public.av_crm_events e where e.deal_id = d.id);

commit;

-- 5. Verificação (tudo deve vir a true; eventos_migrados = nº de próximos passos convertidos)
select
  to_regclass('public.av_crm_events') is not null                                         as crm_tabela,
  to_regclass('public.av_sim_events') is not null                                         as sim_tabela,
  (select relrowsecurity from pg_class where oid = 'public.av_crm_events'::regclass)      as crm_rls,
  (select relrowsecurity from pg_class where oid = 'public.av_sim_events'::regclass)      as sim_rls,
  (select count(*) from pg_trigger where tgname in
     ('av_crm_events_sync','av_crm_events_touch','av_crm_deals_stage_next',
      'av_sim_events_touch','av_sim_events_activity') and not tgisinternal) = 5            as triggers,
  exists (select 1 from information_schema.columns
           where table_name = 'av_crm_deals' and column_name = 'next_event_id')           as coluna_next_event,
  (select count(*) from public.av_crm_events where created_by_name = 'Migração m540')     as eventos_migrados;
