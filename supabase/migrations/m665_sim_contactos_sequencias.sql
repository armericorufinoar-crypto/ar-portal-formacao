-- m665_sim_contactos_sequencias.sql
-- CRM de treino: dados da ficha de contacto, data de entrada dos leads e Sequências.
-- Executar no Supabase: SQL Editor > New query > colar tudo > Run.
-- Pode correr-se mais do que uma vez sem erro e sem apagar dados. Não toca no CRM real.

begin;

-- 1) Verificações antes de alterar seja o que for
do $$
begin
  if to_regclass('public.av_sim_contacts') is null or to_regclass('public.av_sim_deals') is null then
    raise exception 'Faltam as tabelas do CRM de treino. A m665 parou sem alterar nada.';
  end if;
  if to_regprocedure('public.av_sim_seed_core(text)') is null or to_regprocedure('public.av_sim_is_staff()') is null then
    raise exception 'Faltam funções do CRM de treino (av_sim_seed_core ou av_sim_is_staff). A m665 parou sem alterar nada.';
  end if;
end $$;

-- 2) Ficha de contacto igual à do CRM real
alter table public.av_sim_contacts add column if not exists email      text check (char_length(email) <= 200);
alter table public.av_sim_contacts add column if not exists profession text check (char_length(profession) <= 80);
alter table public.av_sim_contacts add column if not exists consent_on date;
alter table public.av_sim_contacts add column if not exists notes      text check (char_length(notes) <= 2000);

-- 3) Data de entrada do lead (as Sequências contam a partir dela; vazio = data de criação)
alter table public.av_sim_deals add column if not exists entered_on date;

-- 4) Cenário guiado: os mesmos dados de antes, agora com data de entrada
create or replace function public.av_sim_seed_core(p_mode text default 'guiado'::text)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  uid uuid := auth.uid();
  r   record;
  cid uuid;
  did uuid;
begin
  if uid is null then raise exception 'Sessão inválida'; end if;
  if p_mode <> 'guiado' then raise exception 'Só o cenário guiado tem dados iniciais'; end if;
  if exists (select 1 from av_sim_deals where user_id = uid and mode = 'guiado') then return; end if;

  for r in
    select * from (values
      (1,'Ana Beatriz Mateus','923100001','Indicação',  'NOVO',       'Turma de empreendedores', 27000,  1, 2,20,  1),
      (2,'Joana Kiala',       '923100002','Instagram',  'CONTACTADO', 'Turma de empreendedores', 27000,  2, 1,15,  7),
      (3,'Joana Kyala',       '923100002','Instagram',  'CONTACTADO', 'Turma de empreendedores', 27000,  2, 1,15,  3),
      (4,'Pedro Manuel',      '923100004','Facebook',   'CONTACTADO', 'Consultoria no negócio',  60000, 20, 3,10, 23),
      (5,'Domingos Lemos',    '923100005','Indicação',  'PROPOSTA',   'Turma de empreendedores', 27000,  3,null, 8,  9),
      (6,'Fernando Chivela',  '923100006','Indicação',  'PROPOSTA',   'Consultoria no negócio', 150000,  2, 1, 5, 30),
      (7,'Cristina Bento',    '923100007','WhatsApp',   'GANHO',      'Turma de empreendedores', 27000, 10, 4,null, 25)
    ) as t(n,name,phone,source,stage,title,value,last_days,task_days,close_days,entry_days)
    order by n
  loop
    insert into av_sim_contacts(user_id, mode, name, phone, source)
    values (uid, 'guiado', r.name, r.phone, r.source) returning id into cid;
    insert into av_sim_deals(user_id, mode, contact_id, title, stage, value, expected_close, last_activity, entered_on)
    values (uid, 'guiado', cid, r.title, r.stage, r.value,
            case when r.close_days is null then null else current_date + r.close_days end,
            current_date - r.last_days,
            current_date - r.entry_days)
    returning id into did;
    if r.task_days is not null then
      insert into av_sim_tasks(user_id, mode, deal_id, title, due)
      values (uid, 'guiado', did, 'Contacto de follow-up', current_date + r.task_days);
    end if;
  end loop;
end;
$function$;

-- Cenários guiados já criados: preenche só a data de entrada que está vazia
update public.av_sim_deals d
   set entered_on = current_date - v.dias
  from public.av_sim_contacts c,
       (values ('Ana Beatriz Mateus',1),('Joana Kiala',7),('Joana Kyala',3),('Pedro Manuel',23),
               ('Domingos Lemos',9),('Fernando Chivela',30),('Cristina Bento',25)) as v(nome,dias)
 where d.contact_id = c.id and d.mode = 'guiado' and d.entered_on is null and c.name = v.nome;

-- 5) Sequências de treino: modelos de cada formando e registo do que já tratou
create table if not exists public.av_sim_seq_templates (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  day_offset integer not null check (day_offset in (1,7,30)),
  body       text not null check (char_length(btrim(body)) between 1 and 2000),
  active     boolean not null default true,
  unique (user_id, day_offset)
);

create table if not exists public.av_sim_seq_sends (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  deal_id    uuid not null references public.av_sim_deals(id) on delete cascade,
  day_offset integer not null check (day_offset in (1,7,30)),
  status     text not null check (status in ('sent','skipped')),
  created_at timestamptz not null default now(),
  unique (deal_id, day_offset)
);

alter table public.av_sim_seq_templates enable row level security;
alter table public.av_sim_seq_sends     enable row level security;

revoke all on public.av_sim_seq_templates, public.av_sim_seq_sends from anon;
grant select, insert, update, delete
  on public.av_sim_seq_templates, public.av_sim_seq_sends to authenticated;

drop policy if exists sim_sqt_own on public.av_sim_seq_templates;
create policy sim_sqt_own on public.av_sim_seq_templates
  for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists sim_sqt_staff on public.av_sim_seq_templates;
create policy sim_sqt_staff on public.av_sim_seq_templates
  for select to authenticated using (av_sim_is_staff());

drop policy if exists sim_sqs_own on public.av_sim_seq_sends;
create policy sim_sqs_own on public.av_sim_seq_sends
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid()
              and exists (select 1 from public.av_sim_deals d
                           where d.id = av_sim_seq_sends.deal_id and d.user_id = auth.uid()));

drop policy if exists sim_sqs_staff on public.av_sim_seq_sends;
create policy sim_sqs_staff on public.av_sim_seq_sends
  for select to authenticated using (av_sim_is_staff());

notify pgrst, 'reload schema';

commit;

-- 6) Confirmação: deve mostrar 5 colunas novas e 2 tabelas com rls = true e 2 políticas cada
select 'colunas novas' as item, count(*)::text as valor
  from information_schema.columns
 where table_schema = 'public'
   and ((table_name = 'av_sim_contacts' and column_name in ('email','profession','consent_on','notes'))
     or (table_name = 'av_sim_deals' and column_name = 'entered_on'))
union all
select c.relname::text,
       'rls = ' || c.relrowsecurity::text || ', políticas = ' ||
       (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname)::text
  from pg_class c
 where c.oid in ('public.av_sim_seq_templates'::regclass, 'public.av_sim_seq_sends'::regclass)
 order by 1;
