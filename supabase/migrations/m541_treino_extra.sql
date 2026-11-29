-- m541_treino_extra.sql
-- «Treinar mais»: sessões de treino extra, sem limite, depois (ou além) do compromisso diário.
-- Não toca em av_train_items / av_train_days: a sessão do dia, a sequência, a meta semanal,
-- a liga e as missões continuam exactamente como estão.
--   · tabela nova  av_train_extra  (acesso só pelas funções abaixo)
--   · av_train_session_extra()      -> cria (ou retoma) um lote de perguntas extra do nível do formando
--   · av_train_answer_extra(...)    -> corrige e actualiza o banco de erros (av_train_progress)
--   · av_train_answer_extra_xp(...) -> igual, com XP (mesmo tecto diário de 300 e 1 pontuação por pergunta/dia;
--                                       sem bónus de sessão completa, para não encorajar abuso)
-- Idempotente: pode ser executado várias vezes.
-- Pré-requisitos: av_staff, av_train_items, av_train_progress, av_train_questions, av_train_settings,
--                 av_student_profile, av_train_xp_day, av_train_xp_log, av_train_staff_id/today/role.

begin;

-- 1. Tabela
create table if not exists public.av_train_extra (
  staff_id    uuid not null references public.av_staff(id) on delete cascade,
  day         date not null,
  batch       integer not null check (batch >= 1),
  position    integer not null,
  question_id uuid not null references public.av_train_questions(id) on delete cascade,
  source      text not null default 'nova' check (source in ('erro','nova','repeticao')),
  answered_at timestamptz,
  correct     boolean,
  given       jsonb,
  primary key (staff_id, day, question_id),
  unique (staff_id, day, batch, position)
);
create index if not exists av_train_extra_open_idx on public.av_train_extra (staff_id, day) where answered_at is null;

alter table public.av_train_extra enable row level security;
revoke all on public.av_train_extra from anon, authenticated;

-- 2. Iniciar (ou retomar) um lote extra
create or replace function public.av_train_session_extra()
returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare
  v_staff uuid := public.av_train_staff_id();
  v_today date := public.av_train_today();
  v_status text; v_lvl text; v_cfg public.av_train_settings%rowtype;
  v_size jsonb; v_n int; v_batch int; v_list jsonb; v_tot int; v_ans int; v_ok int;
begin
  if v_staff is null or public.av_train_role() <> 'collaborator' then raise exception 'apenas_formando'; end if;
  select s.status into v_status from public.av_staff s where s.id = v_staff;
  if v_status is distinct from 'Activo' then raise exception 'formando_inactivo'; end if;
  select sp.level_final into v_lvl from public.av_student_profile sp where sp.staff_id = v_staff;
  if v_lvl is null then raise exception 'sem_perfil_treino'; end if;

  select * into v_cfg from public.av_train_settings where id = 1;
  v_size := v_cfg.session_sizes -> v_lvl;
  v_n := greatest(1, coalesce((v_size->>'questions')::int, 5));

  perform pg_advisory_xact_lock(hashtext('av_train:' || v_staff::text || ':' || v_today::text));

  -- lote por acabar? retoma-o
  select max(batch) into v_batch from public.av_train_extra
   where staff_id = v_staff and day = v_today and answered_at is null;

  if v_batch is null then
    select coalesce(max(batch), 0) + 1 into v_batch from public.av_train_extra
     where staff_id = v_staff and day = v_today;

    -- ordem: erros vencidos -> perguntas nunca vistas -> já certas (as mais antigas primeiro)
    insert into public.av_train_extra (staff_id, day, batch, position, question_id, source)
    select v_staff, v_today, v_batch,
           row_number() over (order by s.o1, s.o2, s.o3),
           s.id,
           case s.o1 when 0 then 'erro' when 1 then 'nova' else 'repeticao' end
      from (
        select q.id,
               case when p.question_id is not null and p.next_due is not null and p.next_due <= v_today then 0
                    when p.question_id is null then 1 else 2 end as o1,
               coalesce(p.next_due, (p.last_at at time zone 'Africa/Luanda')::date, date '1900-01-01') as o2,
               random() as o3
          from public.av_train_questions q
          left join public.av_train_progress p on p.staff_id = v_staff and p.question_id = q.id
         where q.active and v_lvl = any(q.levels)
           and (p.question_id is null or p.next_due is null or p.next_due <= v_today)
           and (q.session_id is null or exists (select 1 from public.av_sessions ses
                                                 where ses.id = q.session_id and ses.session_date::date <= v_today))
           and not exists (select 1 from public.av_train_items i
                            where i.staff_id = v_staff and i.day = v_today and i.question_id = q.id)
           and not exists (select 1 from public.av_train_extra e
                            where e.staff_id = v_staff and e.day = v_today and e.question_id = q.id)
         order by o1, o2, o3
         limit v_n
      ) s;
  end if;

  select count(*), count(*) filter (where e.answered_at is not null), count(*) filter (where e.correct)
    into v_tot, v_ans, v_ok
    from public.av_train_extra e where e.staff_id = v_staff and e.day = v_today and e.batch = v_batch;

  if v_tot = 0 then
    return jsonb_build_object('day', v_today, 'rest', false, 'empty', true, 'extra', true, 'level', v_lvl,
      'items', '[]'::jsonb, 'total', 0, 'answered', 0, 'correct', 0, 'completed', false);
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', q.id, 'kind', q.kind, 'statement', q.statement, 'context', q.case_context,
           'options', case when q.kind = 'order' then
                        (select jsonb_agg(jsonb_build_object('i', o.ord - 1, 't', o.t)
                                 order by md5(v_staff::text || v_today::text || q.id::text || o.ord::text))
                           from jsonb_array_elements_text(q.options) with ordinality as o(t, ord))
                      else q.options end,
           'source', e.source, 'answered', e.answered_at is not null, 'correct', e.correct
         ) order by e.position), '[]'::jsonb)
    into v_list
    from public.av_train_extra e join public.av_train_questions q on q.id = e.question_id
   where e.staff_id = v_staff and e.day = v_today and e.batch = v_batch;

  return jsonb_build_object('day', v_today, 'rest', false, 'empty', false, 'extra', true, 'batch', v_batch,
    'level', v_lvl, 'minutes', coalesce((v_size->>'min')::int, 3), 'theme', null, 'items', v_list,
    'total', v_tot, 'answered', v_ans, 'correct', v_ok, 'completed', v_ans = v_tot);
end $f$;

-- 3. Responder numa sessão extra (corrige e actualiza o banco de erros; não toca em av_train_days)
create or replace function public.av_train_answer_extra(p_question uuid, p_answer jsonb)
returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare
  v_staff uuid := public.av_train_staff_id();
  v_today date := public.av_train_today();
  v_item public.av_train_extra%rowtype;
  v_q    public.av_train_questions%rowtype;
  v_cfg  public.av_train_settings%rowtype;
  v_p    public.av_train_progress%rowtype;
  v_ok boolean; v_idx int; v_arr int[]; v_n int; v_streak int; v_due date; v_sol jsonb;
  v_tot int; v_ans int; v_cor int; v_done boolean; v_found boolean; v_repeat boolean := false;
begin
  if v_staff is null or public.av_train_role() <> 'collaborator' then raise exception 'apenas_formando'; end if;
  if p_answer is null or jsonb_typeof(p_answer) = 'null' then raise exception 'resposta_invalida'; end if;

  perform pg_advisory_xact_lock(hashtext('av_train:' || v_staff::text || ':' || v_today::text));
  select * into v_item from public.av_train_extra
   where staff_id = v_staff and day = v_today and question_id = p_question for update;
  if not found then raise exception 'pergunta_nao_servida'; end if;
  select * into v_q from public.av_train_questions where id = p_question;

  v_sol := case v_q.kind
    when 'vf' then jsonb_build_object('answer', v_q.answer_bool)
    when 'mc' then jsonb_build_object('index', v_q.correct_index, 'text', v_q.options ->> v_q.correct_index)
    when 'case' then jsonb_build_object('index', v_q.correct_index, 'text', v_q.options ->> v_q.correct_index)
    when 'num' then jsonb_build_object('value', v_q.expected_value, 'tolerance', coalesce(v_q.tolerance, 0))
    when 'order' then jsonb_build_object('order', to_jsonb(v_q.correct_order),
        'texts', (select jsonb_agg(v_q.options ->> t.x order by t.ord)
                    from unnest(v_q.correct_order) with ordinality as t(x, ord)))
    else null end;

  if v_item.answered_at is not null then
    v_repeat := true;
    v_ok := v_item.correct;
  else
    begin
      if v_q.kind = 'vf' then
        if jsonb_typeof(p_answer) <> 'boolean' then raise exception 'resposta_invalida'; end if;
        v_ok := (p_answer #>> '{}')::boolean = v_q.answer_bool;
      elsif v_q.kind in ('mc','case') then
        if v_q.correct_index is null then raise exception 'tipo_nao_suportado'; end if;
        if jsonb_typeof(p_answer) <> 'number' or (p_answer #>> '{}') !~ '^[0-9]+$' then
          raise exception 'resposta_invalida'; end if;
        v_idx := (p_answer #>> '{}')::int;
        if v_idx >= jsonb_array_length(v_q.options) then raise exception 'resposta_invalida'; end if;
        v_ok := v_idx = v_q.correct_index;
      elsif v_q.kind = 'num' then
        if jsonb_typeof(p_answer) <> 'number' then raise exception 'resposta_invalida'; end if;
        v_ok := abs((p_answer #>> '{}')::numeric - v_q.expected_value) <= coalesce(v_q.tolerance, 0);
      elsif v_q.kind = 'order' then
        if jsonb_typeof(p_answer) <> 'array' then raise exception 'resposta_invalida'; end if;
        v_n := jsonb_array_length(v_q.options);
        if jsonb_array_length(p_answer) <> v_n
           or exists (select 1 from jsonb_array_elements_text(p_answer) as e(x) where e.x !~ '^[0-9]+$') then
          raise exception 'resposta_invalida'; end if;
        select array_agg(e.x::int order by e.ord) into v_arr
          from jsonb_array_elements_text(p_answer) with ordinality as e(x, ord);
        if (select count(distinct u) from unnest(v_arr) u where u < v_n) <> v_n then
          raise exception 'resposta_invalida'; end if;
        v_ok := v_arr = v_q.correct_order;
      else
        raise exception 'tipo_nao_suportado';
      end if;
    exception when data_exception then
      raise exception 'resposta_invalida';
    end;
    v_ok := coalesce(v_ok, false);

    -- banco de erros: mesma escada do treino diário
    select * into v_cfg from public.av_train_settings where id = 1;
    select * into v_p from public.av_train_progress where staff_id = v_staff and question_id = p_question for update;
    v_found := found;
    if v_ok then
      if v_found and v_p.next_due is not null then
        v_streak := v_p.streak + 1;
        if v_streak >= v_cfg.exit_streak then
          v_due := null;
        else
          v_due := v_today + coalesce((v_cfg.ladder ->> v_streak)::int,
                                      (v_cfg.ladder ->> (jsonb_array_length(v_cfg.ladder) - 1))::int, 1);
        end if;
      else
        v_streak := 0; v_due := null;
      end if;
    else
      v_streak := 0;
      v_due := v_today + coalesce((v_cfg.ladder ->> 0)::int, 1);
    end if;
    insert into public.av_train_progress (staff_id, question_id, streak, next_due, last_result, last_at)
    values (v_staff, p_question, v_streak, v_due, v_ok, now())
    on conflict (staff_id, question_id) do update
      set streak = excluded.streak, next_due = excluded.next_due,
          last_result = excluded.last_result, last_at = excluded.last_at;

    update public.av_train_extra
       set answered_at = now(), correct = v_ok, given = p_answer
     where staff_id = v_staff and day = v_today and question_id = p_question;
  end if;

  select count(*), count(*) filter (where answered_at is not null), count(*) filter (where correct)
    into v_tot, v_ans, v_cor
    from public.av_train_extra where staff_id = v_staff and day = v_today and batch = v_item.batch;
  v_done := v_tot > 0 and v_ans = v_tot;

  return jsonb_build_object('repeat', v_repeat, 'correct', v_ok, 'solution', v_sol,
    'explanation', v_q.explanation, 'total', v_tot, 'answered', v_ans, 'correct_total', v_cor,
    'completed', v_done, 'streak', null);
end $f$;

-- 4. Responder com XP (mesmo tecto diário e mesma regra de «1 pontuação por pergunta/dia»; sem bónus de sessão)
create or replace function public.av_train_answer_extra_xp(p_question uuid, p_answer jsonb)
returns jsonb
language plpgsql security definer set search_path to 'public' as $f$
declare
  uid uuid := auth.uid(); d jsonb; ok boolean; dep int; base int; mult numeric; gain int := 0;
  today date := public.av_train_today();
  cap constant int := 300; rev boolean := false; staff uuid := public.av_train_staff_id();
  cur_xp int; cur_combo int; newc int; ins int; bonus int := 0; tot int;
begin
  if uid is null then raise exception 'not authenticated'; end if;
  select coalesce(e.source = 'erro' and e.answered_at is null, false) into rev
    from public.av_train_extra e
   where e.staff_id = staff and e.day = today and e.question_id = p_question;
  d := public.av_train_answer_extra(p_question, p_answer);
  ok := coalesce((d->>'correct')::boolean, false);
  insert into public.av_train_xp_day(user_id, day) values (uid, today) on conflict do nothing;
  select xp, combo into cur_xp, cur_combo from public.av_train_xp_day where user_id = uid and day = today for update;
  newc := case when ok then cur_combo + 1 else 0 end;
  mult := case when newc >= 5 then 1.5 when newc >= 3 then 1.2 else 1 end;
  if ok then
    select coalesce(depth, 1) into dep from public.av_train_questions where id = p_question;
    base := case coalesce(dep, 1) when 1 then 10 when 2 then 12 when 3 then 15 else 20 end;
    gain := round(base * mult);
  end if;
  insert into public.av_train_xp_log(user_id, day, question_id, xp) values (uid, today, p_question, 0)
    on conflict do nothing;
  get diagnostics ins = row_count;
  if ins = 0 then gain := 0; newc := cur_combo; mult := 1; end if;
  if ins = 1 and ok and rev then bonus := 5; end if;
  tot := least(gain + bonus, greatest(0, cap - cur_xp));
  update public.av_train_xp_day set xp = xp + tot, combo = newc, best_combo = greatest(best_combo, newc)
   where user_id = uid and day = today returning xp into cur_xp;
  update public.av_train_xp_log set xp = gain where user_id = uid and day = today and question_id = p_question and ins = 1;
  return d || jsonb_build_object('xp_gain', least(gain, tot), 'xp_bonus', greatest(0, tot - least(gain, tot)),
    'xp_review', (ins = 1 and ok and rev), 'xp_today', cur_xp, 'combo', newc, 'mult', mult,
    'xp_cap', cap, 'xp_capped', (cur_xp >= cap));
end $f$;

revoke all on function public.av_train_session_extra()                 from public, anon;
revoke all on function public.av_train_answer_extra(uuid, jsonb)       from public, anon;
revoke all on function public.av_train_answer_extra_xp(uuid, jsonb)    from public, anon;
grant execute on function public.av_train_session_extra()              to authenticated;
grant execute on function public.av_train_answer_extra(uuid, jsonb)    to authenticated;
grant execute on function public.av_train_answer_extra_xp(uuid, jsonb) to authenticated;

commit;

-- 5. Verificação (tudo true)
select
  to_regclass('public.av_train_extra') is not null                                        as tabela,
  (select relrowsecurity from pg_class where oid = 'public.av_train_extra'::regclass)     as rls,
  to_regprocedure('public.av_train_session_extra()') is not null                          as f_sessao,
  to_regprocedure('public.av_train_answer_extra(uuid,jsonb)') is not null                 as f_resposta,
  to_regprocedure('public.av_train_answer_extra_xp(uuid,jsonb)') is not null              as f_resposta_xp,
  to_regprocedure('public.av_train_today()') is not null                                  as dep_today;
