-- FORMAÇÃO · Fase 4: todos os formandos passam para as finanças. Pode repetir-se.
begin;
create or replace function public.av_fin_portal_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select public.av_my_staff_id() is not null $$;

-- Fecha a escrita de pagamentos antigos (também em separadores ainda abertos)
do $$ declare f record; begin
  for f in select p.oid::regprocedure as fn from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.proname in ('av_generate_proformas','av_void_proforma','av_create_payment_request','av_issue_reference','av_attach_proof','av_confirm_payment','av_admin_register_payment','av_reject_payment','av_cancel_payment_request','av_void_invoice')
  loop execute format('revoke execute on function %s from public, anon, authenticated', f.fn); end loop;
end $$;
commit;
