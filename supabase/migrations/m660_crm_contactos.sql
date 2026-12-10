-- m660_crm_contactos.sql  ·  CRM fase 2: tabela de contactos (uma ficha por pessoa)
-- Repetível sem erro. Só equipa formativa (admin e trainer) lê e escreve.
-- Chave: telefone no formato internacional sem «+» (ex.: 244923000001).
-- Não altera av_crm_deals: os negócios ligam-se ao contacto pelo telefone.
-- Se já tiveres usado m660, muda só o número do ficheiro.

create table if not exists public.av_crm_contacts (
  id          uuid primary key default gen_random_uuid(),
  phone       text not null,
  name        text not null default '',
  email       text,
  profession  text,
  origin      text,
  notes       text,
  consent_on  date,
  created_by  uuid default auth.uid(),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint av_crm_contacts_phone_fmt check (phone ~ '^[0-9]{10,15}$')
);

create unique index if not exists av_crm_contacts_phone_uq on public.av_crm_contacts (phone);

create or replace function public.av_crm_contacts_touch() returns trigger
language plpgsql set search_path = public as $$
begin new.updated_at := now(); return new; end $$;

drop trigger if exists av_crm_contacts_touch on public.av_crm_contacts;
create trigger av_crm_contacts_touch before update on public.av_crm_contacts
  for each row execute function public.av_crm_contacts_touch();

alter table public.av_crm_contacts enable row level security;

drop policy if exists av_crm_contacts_equipa on public.av_crm_contacts;
create policy av_crm_contacts_equipa on public.av_crm_contacts
  for all to authenticated
  using (exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')))
  with check (exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')));

revoke all on public.av_crm_contacts from anon;
grant select, insert, update, delete on public.av_crm_contacts to authenticated;

-- Verificação (correr depois):
--   select policyname, cmd from pg_policies where tablename = 'av_crm_contacts';
--   Esperado: 1 política (av_crm_contacts_equipa, ALL). Como colaborador, select * deve devolver 0 linhas.
