-- m635_respostas_assinatura.sql · Fase 3: respostas do Aprender com «assinatura» do cartão
-- Repetível. Não apaga dados. Redefine av_lesson_progress_save (m620) e cria av_card_hash e uma vista.
--
-- PROBLEMA: as respostas de «Verificar» ficam guardadas pelo NÚMERO do cartão. Se a lição for editada
-- (p. ex. inserir uma cena), os números deslocam-se e uma resposta antiga passaria a apontar para outro cartão.
-- SOLUÇÃO: cada resposta guarda também uma assinatura (qh) do texto, das opções e da resposta certa do cartão.
-- A vista av_lesson_answers_current só devolve respostas cuja assinatura ainda corresponde ao cartão actual:
-- é a que o Treino (Etapa 6) e o painel do formador (Etapa 7) devem usar.
-- Respostas já guardadas sem assinatura (anteriores a esta migração) ficam de fora da vista, por segurança.

begin;

do $$
begin
  if to_regprocedure('public.av_lesson_progress_save(uuid,int,int,boolean)') is null then
    raise exception 'Falta a m620 (av_lesson_progress_save).'; end if;
  if not exists (select 1 from information_schema.columns
                  where table_schema='public' and table_name='av_lessons' and column_name='session_id') then
    raise exception 'Falta a m610 (av_lessons.session_id).'; end if;
end $$;

create or replace function public.av_card_hash(c jsonb) returns text
language sql immutable as $$
  select left(md5(coalesce(c->>'k','') || '|' || coalesce(c->>'x','') || '|' ||
                  coalesce((c->'o')::text,'') || '|' || coalesce(c->>'a','')), 12)
$$;

create or replace function public.av_lesson_progress_save(
  p_lesson uuid, p_card int, p_pick int default null, p_done boolean default false) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_staff uuid := public.av_train_staff_id();
  v_cards jsonb; v_active boolean; c jsonb; v_ok boolean := null; v_n int; v_ans jsonb := '{}'::jsonb;
begin
  if auth.uid() is null then raise exception 'Sessão inválida.'; end if;
  if v_staff is null then return jsonb_build_object('skipped', true); end if;
  select cards, active into v_cards, v_active from public.av_lessons where id = p_lesson;
  if not found or (not v_active and not public.av_train_is_staff()) then raise exception 'Lição não encontrada.'; end if;
  if p_card is null or p_card < 0 or p_card >= jsonb_array_length(v_cards) then raise exception 'Cartão inválido.'; end if;

  if p_pick is not null then
    c := v_cards -> p_card;
    if c ->> 'k' = 'Verificar' and p_pick >= 0 and p_pick < jsonb_array_length(coalesce(c -> 'o', '[]'::jsonb)) then
      v_ok := ((c -> 'o') ->> p_pick) = (c ->> 'a');
      select coalesce((answers -> p_card::text ->> 'n')::int, 0) + 1 into v_n
        from public.av_lesson_progress where staff_id = v_staff and lesson_id = p_lesson;
      v_ans := jsonb_build_object(p_card::text,
                 jsonb_build_object('pick', p_pick, 'correct', v_ok, 'n', coalesce(v_n, 1),
                                    'at', now(), 'qh', public.av_card_hash(c)));
    end if;
  end if;

  insert into public.av_lesson_progress as lp (staff_id, lesson_id, last_card, done_at, answers, updated_at)
  values (v_staff, p_lesson, case when p_done then 0 else p_card end, case when p_done then now() end, v_ans, now())
  on conflict (staff_id, lesson_id) do update
     set last_card  = case when p_done then 0 else p_card end,
         done_at    = coalesce(lp.done_at, case when p_done then now() end),
         answers    = lp.answers || v_ans,
         updated_at = now();

  return jsonb_build_object('done', p_done, 'correct', v_ok);
end $$;

-- Respostas válidas (assinatura igual à do cartão actual). Herda o RLS de quem consulta:
-- o formando vê só as suas; admin e formador vêem as de todos.
create or replace view public.av_lesson_answers_current with (security_invoker = true) as
select p.staff_id, p.lesson_id, l.session_id, l.theme,
       a.key::int as card,
       (a.value ->> 'correct')::boolean as correct,
       (a.value ->> 'n')::int           as attempts,
       (a.value ->> 'at')::timestamptz  as answered_at
  from public.av_lesson_progress p
  join public.av_lessons l on l.id = p.lesson_id
 cross join lateral jsonb_each(p.answers) a
 where a.key ~ '^[0-9]+$'
   and a.value ? 'qh'
   and a.value ->> 'qh' = public.av_card_hash(l.cards -> (a.key)::int);

revoke all on public.av_lesson_answers_current from public, anon;
grant select on public.av_lesson_answers_current to authenticated;
grant execute on function public.av_card_hash(jsonb) to authenticated;
revoke all on function public.av_lesson_progress_save(uuid, int, int, boolean) from public, anon;
grant execute on function public.av_lesson_progress_save(uuid, int, int, boolean) to authenticated;

notify pgrst, 'reload schema';
commit;
