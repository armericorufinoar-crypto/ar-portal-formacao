-- m640_registo_sessao.sql · Fase 3, Etapa 4: registo da sessão presencial (o que foi MESMO leccionado)
-- Repetível. Só cria objectos novos; não altera nenhuma tabela existente nem o Treino.
--
-- PREVISTO ≠ LECCIONADO: o previsto continua em av_sessions (título, descrição, exercício). Esta tabela guarda
-- só o que o formador regista depois da aula. Estados: rascunho -> validado. Só um registo VALIDADO pode (na
-- Etapa 5) servir de base ao Treino. Corrigir um registo validado = reabri-lo com motivo (fica no histórico).
-- Acesso: admin e formador (todos os formadores vêem tudo). O formando não tem acesso nenhum.
-- Todas as escritas passam pelas funções av_record_*; não há DML directo para utilizadores.

begin;

do $$
begin
  if to_regclass('public.av_sessions') is null then raise exception 'Falta public.av_sessions.'; end if;
  if to_regclass('public.av_competencies') is null then raise exception 'Falta public.av_competencies (m170).'; end if;
  if to_regprocedure('public.av_train_is_staff()') is null then raise exception 'Falta av_train_is_staff (m240).'; end if;
end $$;

create table if not exists public.av_session_records (
  id            uuid primary key default gen_random_uuid(),
  session_id    uuid not null unique references public.av_sessions(id) on delete cascade,
  status        text not null default 'rascunho' check (status in ('rascunho','validado')),
  objectives    jsonb not null default '[]'::jsonb,  -- [{t, s: alcancado|parcial|nao|na}]  (objectivo previsto + resultado)
  taught        jsonb not null default '[]'::jsonb,  -- [{t, d: introduzido|aprofundado}]    (conteúdos efectivamente leccionados)
  demonstrations jsonb not null default '[]'::jsonb, -- listas de textos
  exercises     jsonb not null default '[]'::jsonb,
  deliverables  jsonb not null default '[]'::jsonb,
  difficulties  jsonb not null default '[]'::jsonb,
  misconceptions jsonb not null default '[]'::jsonb,
  questions     jsonb not null default '[]'::jsonb,
  reinforcement_competencies uuid[] not null default '{}',
  reinforcement_notes text not null default '',
  notes         text not null default '',            -- observações INTERNAS do formador: nunca vão para o Pilar
  version       int  not null default 1,
  created_by    uuid references auth.users(id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_by    uuid references auth.users(id) on delete set null,
  updated_at    timestamptz not null default now(),
  validated_by  uuid references auth.users(id) on delete set null,
  validated_at  timestamptz
);
create index if not exists av_session_records_status_ix on public.av_session_records (status);

create table if not exists public.av_session_record_history (
  id         uuid primary key default gen_random_uuid(),
  record_id  uuid not null references public.av_session_records(id) on delete cascade,
  session_id uuid not null,
  version    int  not null,
  action     text not null,
  reason     text not null default '',
  snapshot   jsonb not null,
  changed_by uuid references auth.users(id) on delete set null,
  changed_at timestamptz not null default now()
);
create index if not exists av_session_record_history_ix on public.av_session_record_history (session_id, changed_at desc);

alter table public.av_session_records        enable row level security;
alter table public.av_session_record_history enable row level security;

drop policy if exists av_session_records_sel on public.av_session_records;
create policy av_session_records_sel on public.av_session_records for select to authenticated
  using (public.av_train_is_staff());
drop policy if exists av_session_record_history_sel on public.av_session_record_history;
create policy av_session_record_history_sel on public.av_session_record_history for select to authenticated
  using (public.av_train_is_staff());

revoke all on public.av_session_records, public.av_session_record_history from public, anon;
grant select on public.av_session_records, public.av_session_record_history to authenticated;

-- Protege um registo validado contra alterações directas (p. ex. no SQL Editor): só se reabre pela função.
create or replace function public.av_rec_guard_trg() returns trigger language plpgsql as $$
begin
  if old.status = 'validado' and new.status = 'validado' and
     row(old.objectives, old.taught, old.demonstrations, old.exercises, old.deliverables, old.difficulties,
         old.misconceptions, old.questions, old.reinforcement_competencies, old.reinforcement_notes, old.notes)
     is distinct from
     row(new.objectives, new.taught, new.demonstrations, new.exercises, new.deliverables, new.difficulties,
         new.misconceptions, new.questions, new.reinforcement_competencies, new.reinforcement_notes, new.notes) then
    raise exception 'Registo validado: reabra-o com motivo antes de o alterar.';
  end if;
  return new;
end $$;
drop trigger if exists av_rec_guard on public.av_session_records;
create trigger av_rec_guard before update on public.av_session_records
  for each row execute function public.av_rec_guard_trg();

-- Limpeza dos dados recebidos (tamanhos e tipos limitados)
create or replace function public.av_rec_clean_strings(j jsonb, p_max int default 30, p_len int default 400) returns jsonb
language plpgsql immutable as $$
declare o jsonb := '[]'::jsonb; e jsonb; t text;
begin
  if j is null or jsonb_typeof(j) <> 'array' then return '[]'::jsonb; end if;
  for e in select * from jsonb_array_elements(j) loop
    exit when jsonb_array_length(o) >= p_max;
    if jsonb_typeof(e) = 'string' then
      t := left(btrim(e #>> '{}'), p_len);
      if t <> '' then o := o || to_jsonb(t); end if;
    end if;
  end loop;
  return o;
end $$;

-- Itens {t, <chave>}: t = texto; <chave> tem de estar em p_allowed, senão fica nulo (excepto se houver p_default)
create or replace function public.av_rec_clean_items(j jsonb, p_key text, p_allowed text[], p_default text) returns jsonb
language plpgsql immutable as $$
declare o jsonb := '[]'::jsonb; e jsonb; t text; v text;
begin
  if j is null or jsonb_typeof(j) <> 'array' then return '[]'::jsonb; end if;
  for e in select * from jsonb_array_elements(j) loop
    exit when jsonb_array_length(o) >= 30;
    if jsonb_typeof(e) = 'object' then
      t := left(btrim(coalesce(e ->> 't', '')), 400);
      v := e ->> p_key;
      if v is null or not (v = any(p_allowed)) then v := p_default; end if;
      if t <> '' then o := o || jsonb_build_array(jsonb_build_object('t', t, p_key, v)); end if;
    end if;
  end loop;
  return o;
end $$;

-- Cria ou actualiza o RASCUNHO. p_expected_version evita que dois formadores se sobreponham.
create or replace function public.av_record_save(p_session uuid, p_data jsonb, p_expected_version int default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.av_session_records%rowtype; v_comp uuid[]; v_sess_ok boolean;
begin
  if auth.uid() is null then raise exception 'Sessão inválida.'; end if;
  if not public.av_train_is_staff() then raise exception 'Sem permissão para registar aulas.'; end if;
  select true into v_sess_ok from public.av_sessions where id = p_session;
  if v_sess_ok is null then raise exception 'Sessão não encontrada.'; end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' then raise exception 'Dados inválidos.'; end if;

  v_comp := array(select c.id from public.av_competencies c
                   where c.id::text in (select jsonb_array_elements_text(
                           case when jsonb_typeof(p_data -> 'competencies') = 'array' then p_data -> 'competencies' else '[]'::jsonb end))
                   limit 40);

  select * into r from public.av_session_records where session_id = p_session for update;
  if not found then
    insert into public.av_session_records (session_id, objectives, taught, demonstrations, exercises, deliverables,
           difficulties, misconceptions, questions, reinforcement_competencies, reinforcement_notes, notes, created_by, updated_by)
    values (p_session,
      public.av_rec_clean_items(p_data -> 'objectives', 's', array['alcancado','parcial','nao','na'], null),
      public.av_rec_clean_items(p_data -> 'taught', 'd', array['introduzido','aprofundado'], 'introduzido'),
      public.av_rec_clean_strings(p_data -> 'demonstrations'), public.av_rec_clean_strings(p_data -> 'exercises'),
      public.av_rec_clean_strings(p_data -> 'deliverables'),   public.av_rec_clean_strings(p_data -> 'difficulties'),
      public.av_rec_clean_strings(p_data -> 'misconceptions'), public.av_rec_clean_strings(p_data -> 'questions'),
      v_comp, left(coalesce(p_data ->> 'reinforcement_notes', ''), 2000), left(coalesce(p_data ->> 'notes', ''), 4000),
      auth.uid(), auth.uid())
    returning * into r;
  else
    if r.status = 'validado' then raise exception 'Registo validado: reabra-o com motivo antes de o editar.'; end if;
    if p_expected_version is not null and r.version <> p_expected_version then
      raise exception 'O registo foi alterado entretanto por outra pessoa. Feche e abra de novo.'; end if;
    update public.av_session_records set
      objectives = public.av_rec_clean_items(p_data -> 'objectives', 's', array['alcancado','parcial','nao','na'], null),
      taught = public.av_rec_clean_items(p_data -> 'taught', 'd', array['introduzido','aprofundado'], 'introduzido'),
      demonstrations = public.av_rec_clean_strings(p_data -> 'demonstrations'),
      exercises = public.av_rec_clean_strings(p_data -> 'exercises'),
      deliverables = public.av_rec_clean_strings(p_data -> 'deliverables'),
      difficulties = public.av_rec_clean_strings(p_data -> 'difficulties'),
      misconceptions = public.av_rec_clean_strings(p_data -> 'misconceptions'),
      questions = public.av_rec_clean_strings(p_data -> 'questions'),
      reinforcement_competencies = v_comp,
      reinforcement_notes = left(coalesce(p_data ->> 'reinforcement_notes', ''), 2000),
      notes = left(coalesce(p_data ->> 'notes', ''), 4000),
      version = r.version + 1, updated_by = auth.uid(), updated_at = now()
    where id = r.id returning * into r;
  end if;
  return to_jsonb(r);
end $$;

-- Valida o registo (rascunho -> validado). Exige pelo menos um objectivo com resultado e um conteúdo leccionado.
create or replace function public.av_record_validate(p_session uuid, p_expected_version int default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.av_session_records%rowtype;
begin
  if auth.uid() is null then raise exception 'Sessão inválida.'; end if;
  if not public.av_train_is_staff() then raise exception 'Sem permissão para validar registos.'; end if;
  select * into r from public.av_session_records where session_id = p_session for update;
  if not found then raise exception 'Ainda não existe registo para esta sessão.'; end if;
  if r.status = 'validado' then return to_jsonb(r); end if;
  if p_expected_version is not null and r.version <> p_expected_version then
    raise exception 'O registo foi alterado entretanto por outra pessoa. Feche e abra de novo.'; end if;
  if not exists (select 1 from jsonb_array_elements(r.objectives) o where nullif(o ->> 's', '') is not null) then
    raise exception 'Para validar, indique o resultado (alcançado, parcial…) de pelo menos um objectivo.'; end if;
  if jsonb_array_length(r.taught) = 0 then
    raise exception 'Para validar, registe pelo menos um conteúdo efectivamente leccionado.'; end if;
  update public.av_session_records set status = 'validado', validated_by = auth.uid(), validated_at = now(),
         version = r.version + 1, updated_by = auth.uid(), updated_at = now()
   where id = r.id returning * into r;
  return to_jsonb(r);
end $$;

-- Reabre um registo validado (correcção). Motivo obrigatório; o conteúdo validado fica no histórico.
create or replace function public.av_record_reopen(p_session uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.av_session_records%rowtype; v_reason text := btrim(coalesce(p_reason, ''));
begin
  if auth.uid() is null then raise exception 'Sessão inválida.'; end if;
  if not public.av_train_is_staff() then raise exception 'Sem permissão para reabrir registos.'; end if;
  if length(v_reason) < 5 then raise exception 'Indique o motivo da correcção (mínimo 5 caracteres).'; end if;
  select * into r from public.av_session_records where session_id = p_session for update;
  if not found then raise exception 'Ainda não existe registo para esta sessão.'; end if;
  if r.status <> 'validado' then raise exception 'Este registo já está em rascunho.'; end if;
  insert into public.av_session_record_history (record_id, session_id, version, action, reason, snapshot, changed_by)
  values (r.id, r.session_id, r.version, 'reaberto', left(v_reason, 1000), to_jsonb(r), auth.uid());
  update public.av_session_records set status = 'rascunho', validated_by = null, validated_at = null,
         version = r.version + 1, updated_by = auth.uid(), updated_at = now()
   where id = r.id returning * into r;
  return to_jsonb(r);
end $$;

revoke all on function public.av_rec_clean_strings(jsonb,int,int), public.av_rec_clean_items(jsonb,text,text[],text),
  public.av_record_save(uuid,jsonb,int), public.av_record_validate(uuid,int), public.av_record_reopen(uuid,text)
  from public, anon;
grant execute on function public.av_record_save(uuid,jsonb,int), public.av_record_validate(uuid,int),
  public.av_record_reopen(uuid,text) to authenticated;

notify pgrst, 'reload schema';
commit;
