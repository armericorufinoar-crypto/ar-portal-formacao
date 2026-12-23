-- FORMAÇÃO · Eliminar um formando sem pagamentos, de forma automática. Depois do m750. Pode repetir-se.
begin;
create or replace function public.av_antes_eliminar_formando() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Com pagamentos (feitos ou por confirmar) nada é apagado e a eliminação é recusada
  if not exists (select 1 from public.av_payment_requests r
                 where r.staff_id = old.id and r.status not in ('Rejeitado','Cancelado')) then
    delete from public.av_payment_requests where staff_id = old.id;
    delete from public.av_proformas where staff_id = old.id;
  end if;
  -- O lead deixa de estar "Ganho", para não voltar a criar o cliente nas finanças
  update public.av_crm_deals set stage = 'PERDIDO'
   where formando_id::text = old.id::text and stage = 'GANHO';
  return old;
end $$;
revoke all on function public.av_antes_eliminar_formando() from public, anon, authenticated;
drop trigger if exists av_antes_eliminar on public.av_staff;
create trigger av_antes_eliminar before delete on public.av_staff
  for each row execute function public.av_antes_eliminar_formando();
commit;
