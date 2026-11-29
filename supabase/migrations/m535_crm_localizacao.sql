-- m535_crm_localizacao.sql
-- Localização dos interessados no CRM real (apenas av_crm_deals; o CRM de treino não tem localização).
-- Idempotente: pode ser executado mais de uma vez.
-- As políticas de acesso existentes de av_crm_deals aplicam-se às novas colunas.

alter table public.av_crm_deals
  add column if not exists location_text text,
  add column if not exists lat numeric(9,6),
  add column if not exists lng numeric(9,6);

do $m$
begin
  if not exists (select 1 from pg_constraint where conname = 'av_crm_deals_location_chk') then
    alter table public.av_crm_deals
      add constraint av_crm_deals_location_chk check (
        (location_text is null or length(location_text) <= 500)
        and (lat is null or lat between -90 and 90)
        and (lng is null or lng between -180 and 180)
        and ((lat is null) = (lng is null))
      );
  end if;
end
$m$;
