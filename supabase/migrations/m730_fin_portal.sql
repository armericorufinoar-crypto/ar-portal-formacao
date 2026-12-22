-- FORMAÇÃO · Fase 3D: quem vê a Facturação ligada às finanças. Depois do m720. Pode repetir-se.
begin;
create table if not exists public.av_fin_portal (staff_id uuid primary key references public.av_staff(id) on delete cascade);
alter table public.av_fin_portal enable row level security;
revoke all on public.av_fin_portal from anon, authenticated;

create or replace function public.av_fin_portal_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.av_fin_portal where staff_id = public.av_my_staff_id()) $$;
revoke all on function public.av_fin_portal_on() from public, anon;
grant execute on function public.av_fin_portal_on() to authenticated;

-- Só o formando de teste
insert into public.av_fin_portal select id from public.av_staff where staff_number = 'Teste' on conflict do nothing;
commit;
select s.staff_number, s.full_name from public.av_fin_portal f join public.av_staff s on s.id = f.staff_id;
