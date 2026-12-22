-- Só se for preciso voltar atrás: repõe o acesso apenas ao formando de teste e reabre os pagamentos antigos.
-- Depois, repor também o index.html anterior no GitHub.
begin;
create or replace function public.av_fin_portal_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.av_fin_portal where staff_id = public.av_my_staff_id()) $$;
do $$ declare f record; begin
  for f in select p.oid::regprocedure as fn from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.proname in ('av_generate_proformas','av_void_proforma','av_create_payment_request','av_issue_reference','av_attach_proof','av_confirm_payment','av_admin_register_payment','av_reject_payment','av_cancel_payment_request','av_void_invoice')
  loop execute format('grant execute on function %s to authenticated', f.fn); end loop;
end $$;
commit;
