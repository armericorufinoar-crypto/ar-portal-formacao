-- m600_licoes_pilar.sql
-- Lições do Pilar (Treino) geridas pelo formador, em vez de estarem no código.
-- Executar uma vez no Supabase (SQL Editor). É seguro repetir.

create table if not exists public.av_lessons (
  id          uuid primary key default gen_random_uuid(),
  ord         int  not null default 1,
  title       text not null,
  day_label   text,
  theme       text,
  cards       jsonb not null default '[]'::jsonb,
  active      boolean not null default true,
  created_by  uuid default auth.uid(),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create index if not exists av_lessons_ord_idx on public.av_lessons (ord);

alter table public.av_lessons enable row level security;

-- Formandos vêem as lições activas; administração e formadores vêem todas.
drop policy if exists av_lessons_read on public.av_lessons;
create policy av_lessons_read on public.av_lessons
  for select to authenticated
  using (
    active
    or exists (select 1 from public.av_profiles p
               where p.user_id = auth.uid() and p.role in ('admin','trainer'))
  );

-- Só a administração e os formadores criam, editam e eliminam.
drop policy if exists av_lessons_write on public.av_lessons;
create policy av_lessons_write on public.av_lessons
  for all to authenticated
  using (exists (select 1 from public.av_profiles p
                 where p.user_id = auth.uid() and p.role in ('admin','trainer')))
  with check (exists (select 1 from public.av_profiles p
                      where p.user_id = auth.uid() and p.role in ('admin','trainer')));

grant select, insert, update, delete on public.av_lessons to authenticated;
