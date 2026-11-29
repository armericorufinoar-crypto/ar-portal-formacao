-- m634: pasta de ficheiros (Storage) para os áudios do Pilar nas lições.
-- Corra UMA vez no SQL Editor do Supabase. Não apaga nada.
-- Leitura pública (os formandos ouvem sem login extra); escrita só para administradores e formadores.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('av-lesson-audio', 'av-lesson-audio', true, 3145728,
        array['audio/mpeg','audio/mp3','audio/mp4','audio/x-m4a','audio/aac','audio/wav','audio/x-wav','audio/webm','audio/ogg'])
on conflict (id) do update
  set public = true,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists av_audio_insert on storage.objects;
create policy av_audio_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'av-lesson-audio'
    and exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')));

drop policy if exists av_audio_update on storage.objects;
create policy av_audio_update on storage.objects for update to authenticated
  using (bucket_id = 'av-lesson-audio'
    and exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')));

drop policy if exists av_audio_delete on storage.objects;
create policy av_audio_delete on storage.objects for delete to authenticated
  using (bucket_id = 'av-lesson-audio'
    and exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role in ('admin','trainer')));

-- Confirmar:
-- select id, public, file_size_limit from storage.buckets where id = 'av-lesson-audio';
