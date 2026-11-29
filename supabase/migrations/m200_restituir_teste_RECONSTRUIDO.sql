-- m200_restituir_teste_RECONSTRUIDO.sql
-- Reconstrução do ficheiro perdido 014_restituir_teste (+ feedback_respostas + origem dos diagnósticos).
-- Origem: definições de funções, colunas e políticas extraídas da base de PRODUÇÃO em 24/11/2026.
-- USO: só para montar um ambiente de TESTE (vem entre a m190 e a m210). NÃO executar em produção:
--      a produção já tem tudo isto aplicado.
-- Repetível: tabelas «if not exists», funções «create or replace», políticas «drop if exists + create».
--
-- ATENÇÃO: o que foi extraído de produção (copiado fielmente): funções, colunas, tipos, defaults,
-- NOT NULL, políticas. O que foi INFERIDO do código e falta confirmar contra produção: chaves
-- primárias/únicas, chaves estrangeiras, índices, papéis das políticas (assumido «authenticated»),
-- grants e o CHECK de av_feedback_reactions.kind. Use a consulta de verificação no fim do ficheiro.
-- Dependências (criadas antes): av_test_caller_staff, av_test_is_team (m070), av_has_session_access (m110),
--   av_can_manage_training, av_is_staff_member (m010/m020), av_is_active_participant (m020),
--   av_test_attempts (m070), av_competencies (m170), av_session_feedback (m010), av_session_materials (m040).

begin;

-- 1. Arranques de teste (um por formando e teste: é isto que bloqueia a 2.ª tentativa)
create table if not exists public.av_test_starts (
  id           uuid primary key default gen_random_uuid(),
  material_id  uuid not null references public.av_session_materials(id) on delete cascade,
  staff_id     uuid not null references public.av_staff(id) on delete cascade,
  started_at   timestamptz not null default now(),
  abandoned_at timestamptz,
  unique (material_id, staff_id)            -- INFERIDO: av_start_test depende de unique_violation
);

-- 2. Diagnósticos por competência
create table if not exists public.av_competency_diagnostics (
  id             uuid primary key default gen_random_uuid(),
  attempt_id     uuid not null references public.av_test_attempts(id) on delete cascade,
  material_id    uuid not null,
  staff_id       uuid not null,
  competency_id  uuid not null references public.av_competencies(id) on delete cascade,
  answered       integer not null default 0,
  correct        integer not null default 0,
  total_mapped   integer not null default 0,
  percentage     numeric,
  level          text not null default 'Ainda sem evidência',
  recommendation text not null default '',
  calculated_at  timestamptz not null default now(),
  unique (attempt_id, competency_id)        -- INFERIDO: «on conflict (attempt_id, competency_id)»
);

-- 3. Reacções e respostas ao feedback das sessões
create table if not exists public.av_feedback_reactions (
  feedback_id uuid not null references public.av_session_feedback(id) on delete cascade,
  user_id     uuid not null default auth.uid(),
  kind        text not null,
  created_at  timestamptz not null default now(),
  primary key (feedback_id, user_id)        -- INFERIDO
);

create table if not exists public.av_feedback_replies (
  id             uuid primary key default gen_random_uuid(),
  feedback_id    uuid not null references public.av_session_feedback(id) on delete cascade,
  author_user_id uuid not null,
  author_name    text,
  body           text not null,
  created_at     timestamptz not null default now()
);

-- 4. RLS
alter table public.av_test_starts            enable row level security;
alter table public.av_competency_diagnostics enable row level security;
alter table public.av_feedback_reactions     enable row level security;
alter table public.av_feedback_replies       enable row level security;

drop policy if exists av_test_starts_select on public.av_test_starts;
create policy av_test_starts_select on public.av_test_starts for select to authenticated
  using (public.av_test_is_team() or staff_id = (select p.staff_id from public.av_profiles p where p.user_id = auth.uid()));
drop policy if exists av_test_starts_delete on public.av_test_starts;
create policy av_test_starts_delete on public.av_test_starts for delete to authenticated
  using (public.av_test_is_team());

drop policy if exists av_comp_diag_select on public.av_competency_diagnostics;
create policy av_comp_diag_select on public.av_competency_diagnostics for select to authenticated
  using (staff_id = (select av_profiles.staff_id from public.av_profiles where av_profiles.user_id = auth.uid())
         or public.av_test_is_team());

drop policy if exists av_feedback_reactions_read_authorized on public.av_feedback_reactions;
create policy av_feedback_reactions_read_authorized on public.av_feedback_reactions for select to authenticated
  using (public.av_can_manage_training() or exists (select 1 from public.av_session_feedback f
          where f.id = av_feedback_reactions.feedback_id and public.av_is_staff_member(f.staff_id) and public.av_has_session_access(f.session_id)));
drop policy if exists av_feedback_reactions_insert_self on public.av_feedback_reactions;
create policy av_feedback_reactions_insert_self on public.av_feedback_reactions for insert to authenticated
  with check (user_id = auth.uid() and public.av_is_active_participant() and exists (select 1 from public.av_session_feedback f
          where f.id = av_feedback_reactions.feedback_id and (public.av_can_manage_training() or (public.av_is_staff_member(f.staff_id) and public.av_has_session_access(f.session_id)))));
drop policy if exists av_feedback_reactions_update_self on public.av_feedback_reactions;
create policy av_feedback_reactions_update_self on public.av_feedback_reactions for update to authenticated
  using (user_id = auth.uid() and exists (select 1 from public.av_session_feedback f
          where f.id = av_feedback_reactions.feedback_id and (public.av_can_manage_training() or (public.av_is_staff_member(f.staff_id) and public.av_has_session_access(f.session_id)))))
  with check (user_id = auth.uid() and public.av_is_active_participant() and exists (select 1 from public.av_session_feedback f
          where f.id = av_feedback_reactions.feedback_id and (public.av_can_manage_training() or (public.av_is_staff_member(f.staff_id) and public.av_has_session_access(f.session_id)))));
drop policy if exists av_feedback_reactions_delete_self on public.av_feedback_reactions;
create policy av_feedback_reactions_delete_self on public.av_feedback_reactions for delete to authenticated
  using (user_id = auth.uid() and exists (select 1 from public.av_session_feedback f
          where f.id = av_feedback_reactions.feedback_id and (public.av_can_manage_training() or (public.av_is_staff_member(f.staff_id) and public.av_has_session_access(f.session_id)))));

drop policy if exists av_feedback_replies_read_authorized on public.av_feedback_replies;
create policy av_feedback_replies_read_authorized on public.av_feedback_replies for select to authenticated
  using (public.av_can_manage_training() or exists (select 1 from public.av_session_feedback f
          where f.id = av_feedback_replies.feedback_id and public.av_is_staff_member(f.staff_id) and public.av_has_session_access(f.session_id)));
drop policy if exists av_feedback_replies_insert_participant on public.av_feedback_replies;
create policy av_feedback_replies_insert_participant on public.av_feedback_replies for insert to authenticated
  with check (author_user_id = auth.uid() and public.av_is_active_participant() and exists (select 1 from public.av_session_feedback f
          where f.id = av_feedback_replies.feedback_id and (public.av_can_manage_training() or (public.av_is_staff_member(f.staff_id) and public.av_has_session_access(f.session_id)))));
drop policy if exists av_feedback_replies_delete_authorized on public.av_feedback_replies;
create policy av_feedback_replies_delete_authorized on public.av_feedback_replies for delete to authenticated
  using (public.av_can_manage_training() or (author_user_id = auth.uid() and public.av_is_active_participant() and exists (select 1 from public.av_session_feedback f
          where f.id = av_feedback_replies.feedback_id and public.av_is_staff_member(f.staff_id) and public.av_has_session_access(f.session_id))));

-- 5. Grants (INFERIDOS: o acesso real é limitado pelas políticas acima)
revoke all on public.av_test_starts, public.av_competency_diagnostics,
              public.av_feedback_reactions, public.av_feedback_replies from public, anon;
grant select, delete         on public.av_test_starts            to authenticated;
grant select                 on public.av_competency_diagnostics to authenticated;
grant select, insert, update, delete on public.av_feedback_reactions to authenticated;
grant select, insert, delete on public.av_feedback_replies       to authenticated;

-- 6. Funções (copiadas de produção)
create or replace function public.av_start_test(p_material uuid)
 returns jsonb language plpgsql security definer set search_path to 'public','pg_temp' as $function$
declare
  v_staff uuid := public.av_test_caller_staff();
  m public.av_session_materials%rowtype;
begin
  select * into m from public.av_session_materials where id=p_material and kind='teste';
  if not found then raise exception 'Teste não encontrado.'; end if;
  if m.opens_at is not null and now()<m.opens_at then raise exception 'Este teste ainda não está aberto.'; end if;
  if m.closes_at is not null and now()>=m.closes_at then raise exception 'Este teste já está fechado.'; end if;
  if exists(select 1 from public.av_test_attempts where material_id=p_material and staff_id=v_staff) then raise exception 'Já submeteu este teste.'; end if;
  if not exists(select 1 from public.av_test_questions where material_id=p_material) then raise exception 'Este teste ainda não tem perguntas.'; end if;
  begin
    insert into public.av_test_starts(material_id,staff_id) values(p_material,v_staff);
  exception when unique_violation then
    update public.av_test_starts set abandoned_at=coalesce(abandoned_at,now()) where material_id=p_material and staff_id=v_staff;
    return jsonb_build_object('locked',true);
  end;
  return jsonb_build_object('locked',false,'purpose',m.test_purpose,'questions',(
    select coalesce(jsonb_agg(jsonb_build_object('id',q.id,'kind',q.kind,'statement',q.statement,'options',q.options) order by q.position),'[]'::jsonb)
    from public.av_test_questions q where q.material_id=p_material));
end $function$;

create or replace function public.av_abandon_test(p_material uuid)
 returns void language plpgsql security definer set search_path to 'public','pg_temp' as $function$
declare v_staff uuid := public.av_test_caller_staff();
begin
  if exists(select 1 from public.av_test_attempts where material_id=p_material and staff_id=v_staff) then return; end if;
  update public.av_test_starts set abandoned_at=coalesce(abandoned_at,now()) where material_id=p_material and staff_id=v_staff;
end $function$;

create or replace function public.av_reset_test_start(p_material uuid, p_staff uuid)
 returns boolean language plpgsql security definer set search_path to 'public' as $function$
declare
  v_role text;
begin
  select role into v_role from av_profiles where user_id = auth.uid();
  if v_role is null or v_role not in ('admin','trainer') then
    raise exception 'Sem permissão para restituir testes.';
  end if;
  if exists (select 1 from av_test_attempts where material_id = p_material and staff_id = p_staff) then
    raise exception 'Este formando já submeteu o teste. Use «Anular» para o repor.';
  end if;
  delete from av_test_starts where material_id = p_material and staff_id = p_staff;
  return true;
end;
$function$;

create or replace function public.av_get_competency_diagnosis(p_material uuid)
 returns jsonb language plpgsql security definer set search_path to 'public','pg_temp' as $function$
declare
  v_staff uuid; v_role text; v_attempt public.av_test_attempts%rowtype; c record;
  v_answered integer; v_correct integer; v_total integer; v_pct numeric(5,2); v_level text;
  v_result jsonb := '[]'::jsonb;
begin
  if auth.uid() is null then raise exception 'Sessão inválida.'; end if;
  select role,staff_id into v_role,v_staff from public.av_profiles where user_id=auth.uid();
  if v_role='collaborator' then
    if v_staff is null or v_staff<>public.av_test_caller_staff() then raise exception 'Sem acesso ao diagnóstico.'; end if;
  elsif v_role in ('admin','trainer') then
    select staff_id into v_staff from public.av_test_attempts where material_id=p_material order by submitted_at desc limit 1;
  else raise exception 'Sem acesso ao diagnóstico.'; end if;
  select * into v_attempt from public.av_test_attempts where material_id=p_material and staff_id=v_staff;
  if not found then raise exception 'Ainda não existe tentativa submetida para este teste.'; end if;
  for c in select co.id,co.code,co.name,co.reinforcement,count(q.id) filter(where q.kind in ('vf','mc'))::integer as mapped_total
    from public.av_competencies co left join public.av_test_questions q on q.competency_id=co.id and q.material_id=p_material
    where co.active=true group by co.id,co.code,co.name,co.reinforcement,co.position order by co.position,co.code loop
    select count(*)::integer,count(*) filter(where case when q.kind='mc' then v_attempt.answers->(q.id::text)=to_jsonb(q.correct_index) else v_attempt.answers->(q.id::text)=to_jsonb(q.answer) end)::integer
      into v_answered,v_correct from public.av_test_questions q where q.material_id=p_material and q.competency_id=c.id and q.kind in ('vf','mc') and v_attempt.answers ? (q.id::text);
    v_total:=coalesce(c.mapped_total,0);
    if v_answered>0 then v_pct:=round(v_correct::numeric/v_answered*100,2); v_level:=case when v_pct>=80 then 'Domínio demonstrado' when v_pct>=60 then 'Em consolidação' else 'Precisa de reforço' end;
    else v_pct:=null; v_level:='Ainda sem evidência'; end if;
    insert into public.av_competency_diagnostics(attempt_id,material_id,staff_id,competency_id,answered,correct,total_mapped,percentage,level,recommendation,calculated_at)
    values(v_attempt.id,p_material,v_staff,c.id,coalesce(v_answered,0),coalesce(v_correct,0),v_total,v_pct,v_level,c.reinforcement,now())
    on conflict(attempt_id,competency_id) do update set answered=excluded.answered,correct=excluded.correct,total_mapped=excluded.total_mapped,percentage=excluded.percentage,level=excluded.level,recommendation=excluded.recommendation,calculated_at=now();
    v_result:=v_result||jsonb_build_array(jsonb_build_object('code',c.code,'name',c.name,'answered',coalesce(v_answered,0),'correct',coalesce(v_correct,0),'total_mapped',v_total,'percentage',v_pct,'level',v_level,'recommendation',c.reinforcement));
  end loop;
  return jsonb_build_object('material_id',p_material,'attempt_id',v_attempt.id,'competencies',v_result,'certification_note_unchanged',true);
end $function$;

grant execute on function public.av_start_test(uuid), public.av_abandon_test(uuid),
  public.av_reset_test_start(uuid, uuid), public.av_get_competency_diagnosis(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;

-- ===== VERIFICAÇÃO CONTRA PRODUÇÃO (correr em produção, só leitura, e comparar) =====
-- select conrelid::regclass as tabela, conname, pg_get_constraintdef(oid) as definicao
--   from pg_constraint
--  where conrelid in ('public.av_test_starts'::regclass,'public.av_competency_diagnostics'::regclass,
--                     'public.av_feedback_reactions'::regclass,'public.av_feedback_replies'::regclass)
--  order by 1,2;
-- select tablename, policyname, roles from pg_policies
--  where tablename in ('av_test_starts','av_competency_diagnostics','av_feedback_reactions','av_feedback_replies');
-- select grantee, table_name, string_agg(privilege_type, ',') from information_schema.role_table_grants
--  where table_name in ('av_test_starts','av_competency_diagnostics','av_feedback_reactions','av_feedback_replies')
--    and grantee in ('anon','authenticated') group by 1,2 order by 2,1;
