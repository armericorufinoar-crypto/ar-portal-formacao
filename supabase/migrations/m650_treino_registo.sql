-- m650_treino_registo.sql · Fase 3, Etapa 5: o Treino só serve perguntas «de registo» se a sessão tiver registo VALIDADO
-- Repetível. Acrescenta UMA coluna e altera UMA função (av_train_pick). Não apaga nem altera dados.
-- Perguntas antigas (from_record = false, o valor por omissão) comportam-se exactamente como hoje.
-- Perguntas com from_record = true só são servidas se existir av_session_records validado para o seu session_id.
-- Reabrir o registo (volta a rascunho) suspende-as; validar de novo volta a servi-las. Não há nada para apagar.
-- GUARDA: só corre se av_train_pick tiver a definição esperada (a de produção em 25/11/2026) e ainda sem from_record.
-- Requer a m640_registo_sessao.sql aplicada.

begin;

do $$
declare v_src text;
begin
  if to_regclass('public.av_session_records') is null then
    raise exception 'Falta public.av_session_records (m640_registo_sessao).'; end if;
  if to_regclass('public.av_train_questions') is null then
    raise exception 'Falta public.av_train_questions.'; end if;
  if to_regprocedure('public.av_train_pick(uuid,date,text,text[],text[],integer,text,boolean)') is null then
    raise exception 'av_train_pick tem outra assinatura: nada foi alterado.'; end if;
  select prosrc into v_src from pg_proc where oid = 'public.av_train_pick(uuid,date,text,text[],text[],integer,text,boolean)'::regprocedure;
  if position('from_record' in v_src) > 0 then
    raise notice 'av_train_pick já tem a condição from_record: nada a alterar na função.';
  elsif position('(q.session_id is null or exists (select 1 from public.av_sessions ses' in v_src) = 0
     or position('left join public.av_train_progress p on p.staff_id = p_staff and p.question_id = q.id' in v_src) = 0 then
    raise exception 'av_train_pick não tem a definição esperada: nada foi alterado. Envie a definição actual.';
  end if;
end $$;

alter table public.av_train_questions add column if not exists from_record boolean not null default false;

-- Só substitui a função se ainda não tiver a condição (a guarda acima já validou o resto).
do $$
begin
  if position('from_record' in (select prosrc from pg_proc
        where oid = 'public.av_train_pick(uuid,date,text,text[],text[],integer,text,boolean)'::regprocedure)) = 0 then
    execute $fn$
create or replace function public.av_train_pick(p_staff uuid, p_day date, p_level text, p_themes text[], p_kinds text[], p_limit integer, p_source text, p_prefer_seen boolean default false)
 returns integer
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_n int; v_base int; v_th text[];
begin
  if p_limit is null or p_limit <= 0 then return 0; end if;
  if p_themes is not null and cardinality(p_themes) > 0 then
    v_th := array(select lower(btrim(x)) from unnest(p_themes) x);
  end if;
  select coalesce(max(position),0) into v_base
    from public.av_train_items where staff_id = p_staff and day = p_day;
  insert into public.av_train_items (staff_id, day, position, question_id, source)
  select p_staff, p_day, v_base + row_number() over (order by s.o1, s.o2, s.o3, s.o4), s.id, p_source
    from (
      select q.id,
             case when p_prefer_seen then (p.question_id is null)::int else (p.question_id is not null)::int end as o1,
             case when p_kinds is not null and q.kind = any(p_kinds) then 0 else 1 end as o2,
             p.last_at as o3,
             random() as o4
        from public.av_train_questions q
        left join public.av_train_progress p on p.staff_id = p_staff and p.question_id = q.id
       where q.active and p_level = any(q.levels)
         and (v_th is null or lower(btrim(coalesce(q.theme,''))) = any(v_th))
         and (p.question_id is null or p.next_due is null)
         and (q.session_id is null or exists (select 1 from public.av_sessions ses
                                               where ses.id = q.session_id and ses.session_date::date <= p_day))
         and (not q.from_record or exists (select 1 from public.av_session_records r
                                            where r.session_id = q.session_id and r.status = 'validado'))
         and not exists (select 1 from public.av_train_items i
                          where i.staff_id = p_staff and i.day = p_day and i.question_id = q.id)
       order by o1, o2, o3, o4
       limit p_limit
    ) s;
  get diagnostics v_n = row_count;
  return v_n;
end $function$;
    $fn$;
  end if;
end $$;

notify pgrst, 'reload schema';
commit;

-- ===== VERIFICAÇÃO (só leitura) =====
-- select position('from_record' in prosrc) > 0 as tem_condicao from pg_proc where proname = 'av_train_pick';
-- select count(*) filter (where from_record) as de_registo, count(*) as total from public.av_train_questions;
-- Grants: create or replace mantém os grants existentes. Confirme com:
-- select grantee, privilege_type from information_schema.routine_privileges where routine_name = 'av_train_pick';
