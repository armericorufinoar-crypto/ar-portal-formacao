-- m631: REINICIA o progresso de TODAS as lições do Aprender (todos os utilizadores).
-- Destrutivo e sem volta. Só toca em av_lesson_progress. Corra UMA vez.
-- Cópia de segurança (opcional, antes do delete):
--   create table public.av_lesson_progress_bak_20261124 as select * from public.av_lesson_progress;
delete from public.av_lesson_progress;
