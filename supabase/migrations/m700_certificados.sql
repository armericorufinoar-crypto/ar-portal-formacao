-- m700 · Registo de certificados de participação (marca Excelsa)
-- Executar no Supabase (SQL Editor). A administração emite; o formando vê só os seus.
create table if not exists public.av_certificates (
  id uuid primary key default gen_random_uuid(),
  staff_id text not null,
  student_name text not null,
  number text not null,
  course text not null,
  hours text,
  place text not null default 'Luanda',
  issued_on date not null default current_date,
  signer1 text,
  signer2 text,
  show_att boolean not null default true,
  att_pct int,
  att_done int,
  att_total int,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists av_certificates_staff_idx on public.av_certificates(staff_id);
alter table public.av_certificates enable row level security;

drop policy if exists av_cert_select on public.av_certificates;
create policy av_cert_select on public.av_certificates for select to authenticated using (
  exists (select 1 from public.av_profiles p where p.user_id = auth.uid()
    and (p.role in ('admin','trainer') or p.staff_id::text = av_certificates.staff_id)));

drop policy if exists av_cert_insert on public.av_certificates;
create policy av_cert_insert on public.av_certificates for insert to authenticated with check (
  exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role = 'admin'));

drop policy if exists av_cert_delete on public.av_certificates;
create policy av_cert_delete on public.av_certificates for delete to authenticated using (
  exists (select 1 from public.av_profiles p where p.user_id = auth.uid() and p.role = 'admin'));
