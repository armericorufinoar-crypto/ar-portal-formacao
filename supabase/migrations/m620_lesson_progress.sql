-- m620_lesson_progress.sql  ·  Fase 3, Etapa 3 (Aprender): progresso e respostas no servidor
-- Repetível. Cria av_lesson_progress e duas funções. Não altera nenhuma tabela existente.
-- Cada formando só escreve a SUA linha, por função: a falha ou o erro de um formando não toca nos outros.
-- Aprender não tem nota: nada aqui é lido pela pauta, pelos testes nem por relatórios de certificação.

begin;

do $$
begin
  if to_regclass('public.av_lessons') is null then raise exception 'Falta public.av_lessons (m600).'; end if;
  if to_regprocedure('public.av_train_staff_id()') is null or to_regprocedure('public.av_train_is_staff()') is null then
    raise exception 'Faltam av_train_staff_id / av_train_is_staff (m240).';
  end if;
end $$;

create table if not exists public.av_lesson_progress (
  staff_id   uuid not null references public.av_staff(id)   on delete cascade,
  lesson_id  uuid not null references public.av_lessons(id) on delete cascade,
  last_card  int  not null default 0,
  done_at    timestamptz,
  answers    jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  primary key (staff_id, lesson_id)
);

alter table public.av_lesson_progress enable row level security;

drop policy if exists av_lesson_progress_sel on public.av_lesson_progress;
create policy av_lesson_progress_sel on public.av_lesson_progress for select to authenticated
  using (public.av_train_is_staff() or staff_id = public.av_train_staff_id());
-- Sem políticas de insert/update/delete: as escritas passam só pelas funções abaixo.

revoke all on public.av_lesson_progress from public, anon;
grant select on public.av_lesson_progress to authenticated;

-- Grava a posição, a resposta a um cartão «Verificar» (a correcção é calculada aqui, a partir da lição)
-- e a conclusão. Quem não tem ficha de formando (admin/formador a pré-visualizar) não grava nada.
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
                 jsonb_build_object('pick', p_pick, 'correct', v_ok, 'n', coalesce(v_n, 1), 'at', now()));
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

-- Importa UMA vez o que o formando já tinha concluído só no aparelho (localStorage).
-- p_done = {"1":true,"3":true} com os números de ordem (ord) das lições. Nunca apaga nem baixa nada.
create or replace function public.av_lesson_progress_import(p_done jsonb) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_staff uuid := public.av_train_staff_id(); v_n int := 0; r record;
begin
  if auth.uid() is null then raise exception 'Sessão inválida.'; end if;
  if v_staff is null or p_done is null or jsonb_typeof(p_done) <> 'object' then return 0; end if;
  for r in select l.id from public.av_lessons l
            where l.active and p_done ? (l.ord::text) and p_done ->> (l.ord::text) = 'true' loop
    insert into public.av_lesson_progress as lp (staff_id, lesson_id, last_card, done_at)
    values (v_staff, r.id, 0, now())
    on conflict (staff_id, lesson_id) do update set done_at = coalesce(lp.done_at, now()), updated_at = now();
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

revoke all on function public.av_lesson_progress_save(uuid, int, int, boolean) from public, anon;
revoke all on function public.av_lesson_progress_import(jsonb) from public, anon;
grant execute on function public.av_lesson_progress_save(uuid, int, int, boolean) to authenticated;
grant execute on function public.av_lesson_progress_import(jsonb) to authenticated;

notify pgrst, 'reload schema';
commit;
