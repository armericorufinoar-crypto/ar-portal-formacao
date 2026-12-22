-- FORMAÇÃO · Fase 3A: envia o ID e o N.º interno do formando às finanças. Depois do m690. Pode repetir-se.
-- Executar só depois de publicar a nova função receber-clientes nas finanças.
begin;

create or replace function public.av_fin_cliente(p_deal text, p_formando text, p_name text, p_phone text, p_email text, p_cohort text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('source_id', coalesce(s.id::text, p_deal), 'deal_id', p_deal,
    'formando_id', s.id::text, 'formando_number', s.staff_number,
    'name', p_name, 'phone', p_phone, 'email', p_email, 'cohort', p_cohort)
  from (select 1) x left join public.av_staff s on s.id::text = p_formando $$;

create or replace function public.av_fin_lead_ganho() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    perform public.av_fin_enviar(jsonb_build_array(public.av_fin_cliente(
      new.id::text, new.formando_id::text, new.name, new.phone, new.email, new.cohort)));
  exception when others then raise warning 'envio para finanças falhou: %', sqlerrm; -- nunca bloqueia o CRM
  end;
  return new;
end $$;

drop trigger if exists av_fin_ganho on public.av_crm_deals;
create trigger av_fin_ganho after insert or update of stage, name, phone, email, cohort, formando_id on public.av_crm_deals
  for each row when (new.stage = 'GANHO') execute function public.av_fin_lead_ganho();

create or replace function public.av_fin_enviar_todos() returns integer
language plpgsql security definer set search_path = '' as $$
declare l jsonb;
begin
  select jsonb_agg(x) into l from (
    select public.av_fin_cliente(d.id::text, d.formando_id::text, d.name, d.phone, d.email, d.cohort) x
    from public.av_crm_deals d where d.stage = 'GANHO'
    union all
    select public.av_fin_cliente(null, s.id::text, s.full_name, s.phone, s.email, null)
    from public.av_staff s where exists (select 1 from public.av_proformas p where p.staff_id = s.id)
  ) t;
  perform public.av_fin_enviar(l);
  return coalesce(jsonb_array_length(l), 0);
end $$;

revoke all on function public.av_fin_cliente(text, text, text, text, text, text), public.av_fin_lead_ganho(), public.av_fin_enviar_todos() from public, anon, authenticated;
commit;
