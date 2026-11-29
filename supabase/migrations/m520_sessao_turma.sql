-- Liga cada sessão formativa a uma turma.
-- Executar uma vez no SQL Editor do Supabase.
alter table public.av_sessions
  add column if not exists cohort_id uuid references public.av_cohorts(id) on delete set null;

create index if not exists av_sessions_cohort_idx on public.av_sessions(cohort_id);
