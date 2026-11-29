-- m531_sim_notas.sql
-- Notas (sticks) no CRM de treino. Idempotente: pode ser executado mais de uma vez.
-- Depende de: av_sim_deals e av_profiles.
-- As notas são apagadas em cascata quando o negócio é eliminado
-- (por exemplo ao repor o cenário guiado).

do $m$
declare t text;
begin
  select format_type(a.atttypid, a.atttypmod) into t
  from pg_attribute a
  where a.attrelid = 'public.av_sim_deals'::regclass
    and a.attname = 'id' and not a.attisdropped;
  if t is null then
    raise exception 'av_sim_deals.id não encontrado';
  end if;

  execute format($f$
    create table if not exists public.av_sim_notes(
      id uuid primary key default gen_random_uuid(),
      deal_id %s not null references public.av_sim_deals(id) on delete cascade,
      body text not null check (length(btrim(body)) > 0 and length(body) <= 2000),
      color text not null default 'amarelo'
        check (color in ('amarelo','rosa','verde','azul','laranja')),
      pinned boolean not null default false,
      user_id uuid default auth.uid(),
      author_name text,
      created_at timestamptz not null default now(),
      updated_at timestamptz not null default now()
    )$f$, t);
end
$m$;

create index if not exists av_sim_notes_deal_idx on public.av_sim_notes(deal_id, created_at desc);

create or replace function public.av_sim_notes_touch() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists av_sim_notes_touch on public.av_sim_notes;
create trigger av_sim_notes_touch before update on public.av_sim_notes
  for each row execute function public.av_sim_notes_touch();

alter table public.av_sim_notes enable row level security;

-- Vê e escreve notas quem consegue ver o negócio de treino
-- (a subconsulta a av_sim_deals respeita as políticas desse negócio).
-- Editar/eliminar: o autor ou um admin.
drop policy if exists av_sim_notes_select on public.av_sim_notes;
create policy av_sim_notes_select on public.av_sim_notes for select to authenticated
  using (exists (select 1 from public.av_sim_deals d where d.id = av_sim_notes.deal_id));

drop policy if exists av_sim_notes_insert on public.av_sim_notes;
create policy av_sim_notes_insert on public.av_sim_notes for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (select 1 from public.av_sim_deals d where d.id = av_sim_notes.deal_id)
  );

drop policy if exists av_sim_notes_update on public.av_sim_notes;
create policy av_sim_notes_update on public.av_sim_notes for update to authenticated
  using (
    user_id = auth.uid()
    or exists (select 1 from public.av_profiles p
               where p.user_id = auth.uid() and p.role = 'admin')
  )
  with check (
    user_id = auth.uid()
    or exists (select 1 from public.av_profiles p
               where p.user_id = auth.uid() and p.role = 'admin')
  );

drop policy if exists av_sim_notes_delete on public.av_sim_notes;
create policy av_sim_notes_delete on public.av_sim_notes for delete to authenticated
  using (
    user_id = auth.uid()
    or exists (select 1 from public.av_profiles p
               where p.user_id = auth.uid() and p.role = 'admin')
  );

grant select, insert, update, delete on public.av_sim_notes to authenticated;
