-- m662_crm_sequencias.sql  ·  CRM: Sequências (lembretes de mensagens ao dia 1, 7 e 30)
-- Repetível sem erro. Só equipa formativa (admin e trainer) lê e escreve.
-- As sequências NÃO enviam nada sozinhas: só lembram o formador e guardam o que já foi enviado.
-- Se já usaste m662, muda só o número do ficheiro.

create table if not exists public.av_crm_seq_templates (
  id          uuid primary key default gen_random_uuid(),
  day_offset  int  not null check (day_offset between 0 and 365),
  label       text not null default '',
  body        text not null default '',
  active      boolean not null default true,
  updated_at  timestamptz not null default now(),
  constraint av_crm_seq_templates_day_uq unique (day_offset)
);

create table if not exists public.av_crm_seq_sends (
  id          uuid primary key default gen_random_uuid(),
  deal_id     text not null references public.av_crm_deals(id) on delete cascade,
  day_offset  int  not null,
  status      text not null default 'sent' check (status in ('sent','skipped')),
  sent_by     uuid default auth.uid(),
  sent_at     timestamptz not null default now(),
  constraint av_crm_seq_sends_uq unique (deal_id, day_offset)
);

create or replace function public.av_crm_seq_templates_touch() returns trigger
language plpgsql set search_path = public as $$
begin new.updated_at := now(); return new; end $$;

drop trigger if exists av_crm_seq_templates_touch on public.av_crm_seq_templates;
create trigger av_crm_seq_templates_touch before update on public.av_crm_seq_templates
  for each row execute function public.av_crm_seq_templates_touch();

alter table public.av_crm_seq_templates enable row level security;
alter table public.av_crm_seq_sends     enable row level security;

drop policy if exists av_crm_seq_templates_equipa on public.av_crm_seq_templates;
create policy av_crm_seq_templates_equipa on public.av_crm_seq_templates
  for all to authenticated
  using (exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')))
  with check (exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')));

drop policy if exists av_crm_seq_sends_equipa on public.av_crm_seq_sends;
create policy av_crm_seq_sends_equipa on public.av_crm_seq_sends
  for all to authenticated
  using (exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')))
  with check (exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')));

revoke all on public.av_crm_seq_templates from anon;
revoke all on public.av_crm_seq_sends     from anon;
grant select, insert, update, delete on public.av_crm_seq_templates to authenticated;
grant select, insert, update, delete on public.av_crm_seq_sends     to authenticated;

-- Modelos de partida (editáveis no portal). Variáveis: {nome} {nome_completo} {turma} {assinatura}
insert into public.av_crm_seq_templates (day_offset, label, body) values
 (1,  'Dia 1',  'Olá {nome}, tudo bem? Sou {assinatura}, da Academia do Empreendedor. Obrigado pelo seu interesse na formação. Posso esclarecer alguma dúvida ou ajudá-lo(a) a garantir a sua vaga?'),
 (7,  'Dia 7',  'Olá {nome}, é {assinatura}, da Academia do Empreendedor. Passo para saber se ainda tem interesse na formação e se posso ajudar com alguma questão. Fico ao dispor.'),
 (30, 'Dia 30', 'Olá {nome}, é {assinatura}, da Academia do Empreendedor. Já passou algum tempo desde o nosso contacto. Quer que lhe envie os detalhes da próxima turma?')
on conflict (day_offset) do nothing;

-- Verificação (correr depois):
--   select tablename, policyname, cmd from pg_policies where tablename in ('av_crm_seq_templates','av_crm_seq_sends');
--   Esperado: 1 política ALL em cada tabela. select * from av_crm_seq_templates; devolve 3 linhas (dia 1, 7, 30).
--   Como colaborador (sem ser admin/trainer), os dois select devolvem 0 linhas.
