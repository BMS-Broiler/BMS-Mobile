-- Master muatan Expedisi BRU, dikelola terpusat dari menu Master Data.
create table if not exists public.expedisi_bru_cargos (
 id uuid primary key default gen_random_uuid(),
 cargo_name text not null unique,
 active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
insert into public.expedisi_bru_cargos(cargo_name) values
 ('CP Cirebon'),('NH Cirebon'),('COMFEED Cirebon')
on conflict(cargo_name) do nothing;
alter table public.expedisi_bru_cargos enable row level security;
grant select,insert,update,delete on public.expedisi_bru_cargos to authenticated;
drop policy if exists "expedisi bru cargo read" on public.expedisi_bru_cargos;
create policy "expedisi bru cargo read" on public.expedisi_bru_cargos for select to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','LOGISTIK','KEUANGAN','OWNER')));
drop policy if exists "expedisi bru cargo admin write" on public.expedisi_bru_cargos;
create policy "expedisi bru cargo admin write" on public.expedisi_bru_cargos for all to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role='ADMIN'))
with check(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role='ADMIN'));
