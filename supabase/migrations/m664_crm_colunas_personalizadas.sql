-- m664_crm_colunas_personalizadas.sql
-- CRM · Colunas personalizadas dos contactos (só admin e formador).
-- Executar no Supabase: SQL Editor > New query > colar tudo > Run.
-- Pode correr-se mais do que uma vez sem erro e sem apagar dados.

begin;

-- 1) Verificações antes de criar seja o que for
do $$
begin
  if to_regclass('public.av_crm_contacts') is null then
    raise exception 'Falta a tabela av_crm_contacts. Executa primeiro a migração m660_crm_contactos.sql.';
  end if;
  if not exists (
    select 1
      from pg_index i
      join pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[0]
     where i.indrelid = 'public.av_crm_contacts'::regclass
       and i.indisunique and i.indimmediate and i.indpred is null
       and i.indnkeyatts = 1 and a.attname = 'phone'
  ) then
    raise exception 'O telefone não está marcado como único em av_crm_contacts. A m664 parou sem alterar nada.';
  end if;
end $$;

-- 2) Definições das colunas
create table if not exists public.av_crm_fields (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(btrim(name)) between 1 and 40),
  kind       text not null check (kind in ('text','number','date','list')),
  options    jsonb not null default '[]'::jsonb check (jsonb_typeof(options) = 'array'),
  position   integer not null default 0,
  created_at timestamptz not null default now(),
  constraint av_crm_fields_list_options
    check (case when kind = 'list' then jsonb_array_length(options) > 0 else true end)
);

create unique index if not exists av_crm_fields_name_uq
  on public.av_crm_fields (lower(btrim(name)));

-- 3) Valores: um por contacto e por coluna (chave no telefone 244…)
create table if not exists public.av_crm_field_values (
  field_id uuid not null references public.av_crm_fields(id) on delete cascade,
  phone    text not null references public.av_crm_contacts(phone) on update cascade on delete cascade,
  value    text not null check (char_length(value) between 1 and 500),
  primary key (field_id, phone)
);

create index if not exists av_crm_field_values_phone_idx
  on public.av_crm_field_values (phone);

-- 4) O tipo de uma coluna não muda depois de criada
create or replace function public.av_crm_fields_keep_kind()
returns trigger language plpgsql as $$
begin
  if new.kind is distinct from old.kind then
    raise exception 'O tipo de uma coluna não pode ser alterado.';
  end if;
  return new;
end $$;

drop trigger if exists av_crm_fields_keep_kind on public.av_crm_fields;
create trigger av_crm_fields_keep_kind
  before update on public.av_crm_fields
  for each row execute function public.av_crm_fields_keep_kind();

-- 5) Permissões
alter table public.av_crm_fields       enable row level security;
alter table public.av_crm_field_values enable row level security;

revoke all on public.av_crm_fields, public.av_crm_field_values from anon;
grant select, insert, update, delete
  on public.av_crm_fields, public.av_crm_field_values to authenticated;

-- Colunas: admin e formador vêem, criam e editam; só o admin elimina
drop policy if exists av_crm_fields_select on public.av_crm_fields;
create policy av_crm_fields_select on public.av_crm_fields
  for select to authenticated
  using (exists (select 1 from public.av_profiles p
                  where p.user_id = auth.uid() and p.role in ('admin','trainer')));

drop policy if exists av_crm_fields_insert on public.av_crm_fields;
create policy av_crm_fields_insert on public.av_crm_fields
  for insert to authenticated
  with check (exists (select 1 from public.av_profiles p
                       where p.user_id = auth.uid() and p.role in ('admin','trainer')));

drop policy if exists av_crm_fields_update on public.av_crm_fields;
create policy av_crm_fields_update on public.av_crm_fields
  for update to authenticated
  using (exists (select 1 from public.av_profiles p
                  where p.user_id = auth.uid() and p.role in ('admin','trainer')))
  with check (exists (select 1 from public.av_profiles p
                       where p.user_id = auth.uid() and p.role in ('admin','trainer')));

drop policy if exists av_crm_fields_delete on public.av_crm_fields;
create policy av_crm_fields_delete on public.av_crm_fields
  for delete to authenticated
  using (exists (select 1 from public.av_profiles p
                  where p.user_id = auth.uid() and p.role = 'admin'));

-- Valores: admin e formador (apagar um valor é esvaziar o campo na ficha)
drop policy if exists av_crm_field_values_all on public.av_crm_field_values;
create policy av_crm_field_values_all on public.av_crm_field_values
  for all to authenticated
  using (exists (select 1 from public.av_profiles p
                  where p.user_id = auth.uid() and p.role in ('admin','trainer')))
  with check (exists (select 1 from public.av_profiles p
                       where p.user_id = auth.uid() and p.role in ('admin','trainer')));

notify pgrst, 'reload schema';

commit;

-- 6) Confirmação: deve mostrar 2 linhas, ambas com rls = true (4 e 1 políticas)
select c.relname as tabela,
       c.relrowsecurity as rls,
       (select count(*) from pg_policies p
         where p.schemaname = 'public' and p.tablename = c.relname) as politicas
  from pg_class c
 where c.oid in ('public.av_crm_fields'::regclass, 'public.av_crm_field_values'::regclass)
 order by c.relname;
