-- m610_licoes_sessao.sql  ·  Fase 3, Etapa 3 (Aprender): lição ligada à sessão presencial + validação
-- Repetível: pode ser executada mais do que uma vez sem erro. Só ACRESCENTA colunas; não apaga nem altera dados.
-- NÃO altera as políticas RLS de av_lessons (m600): continuam a valer (formando lê activas; admin/formador tudo).
--
-- O QUE FAZ
--  1. av_lessons.session_id (opcional): sessão presencial para que a lição prepara. «on delete set null»:
--     se a sessão for apagada, a lição fica sem sessão (não se perde).
--  2. av_lessons.validated_at / validated_by: preenchidos por trigger quando um formador/admin ACTIVA a lição
--     (activar = validar) ou edita uma lição activa; limpos quando passa a rascunho.
--     As lições que já estavam activas antes desta migração ficam com validated_at nulo (continuam visíveis).
-- O QUE NÃO FAZ: não liga lições existentes a sessões (ver passo opcional no fim, só com pré-visualização).

begin;

do $$
begin
  if to_regclass('public.av_lessons') is null then
    raise exception 'Falta public.av_lessons: execute primeiro a m600_licoes_pilar.sql';
  end if;
  if to_regclass('public.av_sessions') is null then
    raise exception 'Falta public.av_sessions.';
  end if;
end $$;

alter table public.av_lessons
  add column if not exists session_id   uuid references public.av_sessions(id) on delete set null,
  add column if not exists validated_at timestamptz,
  add column if not exists validated_by uuid references auth.users(id) on delete set null;

create index if not exists av_lessons_session_ix on public.av_lessons (session_id) where session_id is not null;

create or replace function public.av_lessons_validate_trg() returns trigger
language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    if new.active then new.validated_at := now(); new.validated_by := auth.uid(); end if;
  else
    if not new.active then
      new.validated_at := null; new.validated_by := null;
    elsif (not old.active)
       or new.cards is distinct from old.cards
       or new.title is distinct from old.title then
      new.validated_at := now(); new.validated_by := auth.uid();
    end if;
  end if;
  return new;
end $$;

drop trigger if exists av_lessons_validate on public.av_lessons;
create trigger av_lessons_validate before insert or update on public.av_lessons
  for each row execute function public.av_lessons_validate_trg();

notify pgrst, 'reload schema';
commit;

-- ===== PASSO OPCIONAL (não corre sozinho): ligar lições existentes a sessões =====
-- Exige que o TEMA da lição seja igual ao TÍTULO de UMA só sessão (ignora maiúsculas e espaços).
-- 1) Pré-visualização (só leitura):
--    select l.ord, l.title, l.theme, s.title as sessao, s.session_date
--      from public.av_lessons l
--      join public.av_sessions s on lower(btrim(s.title)) = lower(btrim(l.theme))
--     where l.session_id is null
--       and (select count(*) from public.av_sessions s2 where lower(btrim(s2.title)) = lower(btrim(l.theme))) = 1
--     order by l.ord;
-- 2) Lições com tema que NÃO ficam ligadas (título repetido ou sem sessão):
--    select l.ord, l.title, l.theme from public.av_lessons l
--     where l.session_id is null and nullif(btrim(l.theme),'') is not null
--       and (select count(*) from public.av_sessions s2 where lower(btrim(s2.title)) = lower(btrim(l.theme))) <> 1;
-- 3) Só depois de rever, para ligar:
--    update public.av_lessons l set session_id = s.id
--      from public.av_sessions s
--     where l.session_id is null and lower(btrim(s.title)) = lower(btrim(l.theme))
--       and (select count(*) from public.av_sessions s2 where lower(btrim(s2.title)) = lower(btrim(l.theme))) = 1;
