-- m500_visto_materiais.sql
-- Regista em Supabase que um formando abriu um material (substitui o localStorage do navegador).
-- Idempotente: pode ser executado mais de uma vez.
-- Regra: "visto" = o formando abriu o material. Abrir duas vezes não altera nada.
-- Os formandos só escrevem através das funções abaixo; o formador e a administração só leem.

create table if not exists public.av_material_views (
  staff_id      uuid        not null references public.av_staff(id) on delete cascade,
  material_id   uuid        not null references public.av_session_materials(id) on delete cascade,
  first_seen_at timestamptz not null default now(),
  primary key (staff_id, material_id)
);

create index if not exists av_material_views_material_idx on public.av_material_views (material_id);

alter table public.av_material_views enable row level security;

-- Sem escrita directa a partir do cliente.
revoke all on public.av_material_views from anon, authenticated;
grant select on public.av_material_views to authenticated;

drop policy if exists av_material_views_select on public.av_material_views;
create policy av_material_views_select on public.av_material_views
  for select to authenticated
  using (
    staff_id in (select p.staff_id from public.av_profiles p where p.user_id = auth.uid())
    or exists (select 1 from public.av_profiles p
                where p.user_id = auth.uid() and p.role in ('admin','trainer'))
  );

-- Marca um material como visto pelo formando que chama.
-- Devolve true se registou agora, false se já estava registado ou não há acesso.
create or replace function public.av_mark_seen(p_material uuid)
returns boolean
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
declare
  v_staff uuid;
  v_n     int;
begin
  select p.staff_id into v_staff
    from public.av_profiles p
   where p.user_id = auth.uid() and p.role = 'collaborator';
  if v_staff is null then return false; end if;

  -- só materiais que não são testes e de sessões a que o formando tem acesso (ou sem área)
  if not exists (
    select 1
      from public.av_session_materials m
      join public.av_sessions s on s.id = m.session_id
      join public.av_staff st   on st.id = v_staff
     where m.id = p_material
       and m.kind <> 'teste'
       and (s.area is null or s.area = any (st.areas))
  ) then
    return false;
  end if;

  insert into public.av_material_views (staff_id, material_id)
  values (v_staff, p_material)
  on conflict (staff_id, material_id) do nothing;
  get diagnostics v_n = row_count;
  return v_n > 0;
end $$;

-- Versão em lote, usada uma só vez para enviar os vistos que estavam no navegador.
create or replace function public.av_mark_seen_many(p_materials uuid[])
returns int
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
declare
  v_staff uuid;
  v_n     int;
begin
  select p.staff_id into v_staff
    from public.av_profiles p
   where p.user_id = auth.uid() and p.role = 'collaborator';
  if v_staff is null or p_materials is null then return 0; end if;

  insert into public.av_material_views (staff_id, material_id)
  select v_staff, m.id
    from public.av_session_materials m
    join public.av_sessions s on s.id = m.session_id
    join public.av_staff st   on st.id = v_staff
   where m.id = any (p_materials)
     and m.kind <> 'teste'
     and (s.area is null or s.area = any (st.areas))
  on conflict (staff_id, material_id) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

revoke all on function public.av_mark_seen(uuid)        from public, anon;
revoke all on function public.av_mark_seen_many(uuid[]) from public, anon;
grant execute on function public.av_mark_seen(uuid)        to authenticated;
grant execute on function public.av_mark_seen_many(uuid[]) to authenticated;

-- VERIFICAÇÃO: deve devolver tabela = true, rls = true, funcoes = 2
select
  to_regclass('public.av_material_views') is not null as tabela,
  (select relrowsecurity from pg_class where oid = 'public.av_material_views'::regclass) as rls,
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('av_mark_seen','av_mark_seen_many')) as funcoes;
