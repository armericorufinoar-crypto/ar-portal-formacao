-- FORMAÇÃO · Eliminações no CRM e nos formandos chegam às finanças. Publicar antes a receber-clientes. Pode repetir-se.
begin;
create or replace function public.av_fin_eliminado() returns trigger
language plpgsql security definer set search_path = '' as $$
declare item jsonb;
begin
  begin
    if tg_table_name = 'av_staff' then
      item := jsonb_build_object('eliminar', true, 'source_id', old.id::text, 'formando_id', old.id::text);
    elsif exists (select 1 from public.av_staff s where s.id::text = old.formando_id::text) then
      return old; -- o formando continua a existir: o cliente fica
    else
      item := jsonb_build_object('eliminar', true, 'source_id', old.id::text, 'formando_id', old.formando_id::text);
    end if;
    perform public.av_fin_enviar(jsonb_build_array(item));
  exception when others then raise warning 'envio para finanças falhou: %', sqlerrm; -- nunca bloqueia a eliminação
  end;
  return old;
end $$;
revoke all on function public.av_fin_eliminado() from public, anon, authenticated;

drop trigger if exists av_fin_apagado on public.av_crm_deals;
create trigger av_fin_apagado after delete on public.av_crm_deals
  for each row execute function public.av_fin_eliminado();
drop trigger if exists av_fin_apagado on public.av_staff;
create trigger av_fin_apagado after delete on public.av_staff
  for each row execute function public.av_fin_eliminado();
commit;
