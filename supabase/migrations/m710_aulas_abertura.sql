-- m710 · Calendarização da abertura das lições (Aprender) e Treino só das aulas abertas
-- Executar no Supabase (SQL Editor). Pode ser executado mais de uma vez.
alter table public.av_lessons add column if not exists opens_at timestamptz;
comment on column public.av_lessons.opens_at is 'Quando a lição abre aos formandos. Vazio = aberta.';

-- IDs das perguntas do Treino cujo tema pertence só a lições ainda fechadas.
-- Perguntas sem lição associada, ou de temas com pelo menos uma lição aberta, não são afectadas.
create or replace function public.av_lessons_closed_question_ids()
returns setof text language sql stable security definer set search_path = public as $$
  select q.id::text
  from public.av_train_questions q
  where q.theme in (
    select l.theme from public.av_lessons l
     where l.active and coalesce(l.theme,'') <> '' and l.opens_at is not null and l.opens_at > now()
    except
    select l.theme from public.av_lessons l
     where l.active and coalesce(l.theme,'') <> '' and (l.opens_at is null or l.opens_at <= now())
  );
$$;
revoke all on function public.av_lessons_closed_question_ids() from public;
grant execute on function public.av_lessons_closed_question_ids() to authenticated;
