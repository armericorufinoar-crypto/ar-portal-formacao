-- m661_crm_events_google.sql  ·  Agenda do CRM -> Google Calendar (via webhook + n8n)
-- Repetível sem erro. Não mexe em RLS nem em av_crm_deals.
-- Junta o nome e o telefone do contacto a cada agendamento, para o n8n
-- receber tudo no webhook sem precisar de ler a base de dados.
-- Só afecta av_crm_events (CRM real). O CRM de treino (av_sim_events) não é tocado.

alter table public.av_crm_events add column if not exists contact_name  text;
alter table public.av_crm_events add column if not exists contact_phone text;

create or replace function public.av_crm_events_fill_contact() returns trigger
language plpgsql set search_path = public as $$
declare n text; p text;
begin
  if new.contact_name is null or new.contact_phone is null then
    select d.name, d.phone into n, p from public.av_crm_deals d where d.id = new.deal_id;
    new.contact_name  := coalesce(new.contact_name,  n);
    new.contact_phone := coalesce(new.contact_phone, p);
  end if;
  return new;
end $$;

drop trigger if exists av_crm_events_fill_contact on public.av_crm_events;
create trigger av_crm_events_fill_contact before insert or update on public.av_crm_events
  for each row execute function public.av_crm_events_fill_contact();

-- Verificação (correr depois):
--   select column_name, data_type from information_schema.columns
--    where table_name = 'av_crm_events' and column_name in ('id','contact_name','contact_phone');
--   Esperado: id = uuid; contact_name e contact_phone = text.
--   Agenda um item no portal e corre: select title, contact_name, contact_phone from av_crm_events order by created_at desc limit 1;
