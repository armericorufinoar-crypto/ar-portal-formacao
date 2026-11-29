-- m530_crm_notas.sql
-- Notas (sticks) no CRM real. Idempotente: pode ser executado mais de uma vez.
-- Depende de: av_crm_deals (m430) e av_profiles.

do $m$
declare t text;
begin
  -- O tipo de deal_id acompanha o tipo real de av_crm_deals.id
  select format_type(a.atttypid, a.atttypmod) into t
  from pg_attribute a
  where a.attrelid = 'public.av_crm_deals'::regclass
    and a.attname = 'id' and not a.attisdropped;
  if t is null then
    raise exception 'av_crm_deals.id não encontrado';
  end if;

  execute format($f$
    create table if not exists public.av_crm_notes(
      id uuid primary key default gen_random_uuid(),
      deal_id %s not null references public.av_crm_deals(id) on delete cascade,
      body text not null check (length(btrim(body)) > 0 and length(body) <= 2000),
      color text not null default 'amarelo'
        check (color in ('amarelo','rosa','verde','azul','laranja')),
      pinned boolean not null default false,
      author_id uuid default auth.uid(),
      author_name text,
      created_at timestamptz not null default now(),
      updated_at timestamptz not null default now()
    )$f$, t);
end
$m$;

create index if not exists av_crm_notes_deal_idx on public.av_crm_notes(deal_id, created_at desc);

create or replace function public.av_crm_notes_touch() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists av_crm_notes_touch on public.av_crm_notes;
create trigger av_crm_notes_touch before update on public.av_crm_notes
  for each row execute function public.av_crm_notes_touch();

alter table public.av_crm_notes enable row level security;

-- Vê e escreve notas quem é admin ou formador E consegue ver o negócio
-- (a subconsulta a av_crm_deals respeita as políticas desse negócio).
-- Editar/eliminar: o autor ou um admin.
drop policy if exists av_crm_notes_select on public.av_crm_notes;
create policy av_crm_notes_select on public.av_crm_notes for select to authenticated
  using (
    exists (select 1 from public.av_profiles p
            where p.user_id = auth.uid() and p.role in ('admin','trainer'))
    and exists (select 1 from public.av_crm_deals d where d.id = av_crm_notes.deal_id)
  );

drop policy if exists av_crm_notes_insert on public.av_crm_notes;
create policy av_crm_notes_insert on public.av_crm_notes for insert to authenticated
  with check (
    author_id = auth.uid()
    and exists (select 1 from public.av_profiles p
                where p.user_id = auth.uid() and p.role in ('admin','trainer'))
    and exists (select 1 from public.av_crm_deals d where d.id = av_crm_notes.deal_id)
  );

drop policy if exists av_crm_notes_update on public.av_crm_notes;
create policy av_crm_notes_update on public.av_crm_notes for update to authenticated
  using (
    exists (select 1 from public.av_profiles p
            where p.user_id = auth.uid() and p.role in ('admin','trainer'))
    and (author_id = auth.uid()
         or exists (select 1 from public.av_profiles p
                    where p.user_id = auth.uid() and p.role = 'admin'))
  )
  with check (
    exists (select 1 from public.av_profiles p
            where p.user_id = auth.uid() and p.role in ('admin','trainer'))
  );

drop policy if exists av_crm_notes_delete on public.av_crm_notes;
create policy av_crm_notes_delete on public.av_crm_notes for delete to authenticated
  using (
    exists (select 1 from public.av_profiles p
            where p.user_id = auth.uid() and p.role in ('admin','trainer'))
    and (author_id = auth.uid()
         or exists (select 1 from public.av_profiles p
                    where p.user_id = auth.uid() and p.role = 'admin'))
  );

grant select, insert, update, delete on public.av_crm_notes to authenticated;
