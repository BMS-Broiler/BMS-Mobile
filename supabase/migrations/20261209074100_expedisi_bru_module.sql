-- Expedisi BRU is isolated from the legacy finance_expedition_* module.
create table if not exists public.expedisi_bru_areas (
 id uuid primary key default gen_random_uuid(), area_name text not null unique,
 tariff_code text, tariff_amount numeric(14,2), active boolean not null default true,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 constraint expedisi_bru_area_amount_nonnegative check (tariff_amount is null or tariff_amount >= 0)
);
create table if not exists public.expedisi_bru_trips (
 id uuid primary key default gen_random_uuid(), trip_date date not null, sj_number text not null,
 driver_name text, vehicle_number text, cargo_name text, quantity numeric(14,3),
 last_area_id uuid not null references public.expedisi_bru_areas(id),
 area_name_snapshot text not null, tariff_code_snapshot text, tariff_amount_snapshot numeric(14,2),
 notes text, status text not null default 'BELUM_INV', created_by uuid default auth.uid(),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 constraint expedisi_bru_trip_quantity_nonnegative check (quantity is null or quantity >= 0),
 constraint expedisi_bru_trip_status_check check (status in ('BELUM_INV','SUDAH_INV'))
);
create unique index if not exists expedisi_bru_trip_sj_unique on public.expedisi_bru_trips(sj_number);
create table if not exists public.expedisi_bru_invoices (
 id uuid primary key default gen_random_uuid(),
 invoice_number text not null unique default ('BRU-'||to_char(now() at time zone 'Asia/Jakarta','YYYYMMDD')||'-'||upper(substr(gen_random_uuid()::text,1,6))),
 invoice_date date not null, due_date date, total_amount numeric(14,2) not null default 0,
 status text not null default 'TERBIT', notes text, created_by uuid default auth.uid(),
 created_at timestamptz not null default now(),
 constraint expedisi_bru_invoice_amount_nonnegative check(total_amount>=0),
 constraint expedisi_bru_invoice_status_check check(status in ('TERBIT','LUNAS','BATAL'))
);
create table if not exists public.expedisi_bru_invoice_items (
 id uuid primary key default gen_random_uuid(), invoice_id uuid not null references public.expedisi_bru_invoices(id) on delete restrict,
 trip_id uuid not null references public.expedisi_bru_trips(id) on delete restrict,
 area_name_snapshot text not null, tariff_code_snapshot text,
 tariff_amount_snapshot numeric(14,2) not null, amount numeric(14,2) not null,
 created_at timestamptz not null default now(),
 constraint expedisi_bru_invoice_item_amount_nonnegative check(tariff_amount_snapshot>=0 and amount>=0),
 constraint expedisi_bru_invoice_trip_unique unique(trip_id)
);
create table if not exists public.expedisi_bru_payments (
 id uuid primary key default gen_random_uuid(), invoice_id uuid not null references public.expedisi_bru_invoices(id) on delete restrict,
 paid_on date not null, amount numeric(14,2) not null, method text, reference text, notes text,
 created_by uuid default auth.uid(), created_at timestamptz not null default now(),
 constraint expedisi_bru_payment_amount_positive check(amount>0)
);
create index if not exists expedisi_bru_trips_date_idx on public.expedisi_bru_trips(trip_date desc);
create index if not exists expedisi_bru_trips_area_idx on public.expedisi_bru_trips(last_area_id);
create index if not exists expedisi_bru_invoice_items_invoice_idx on public.expedisi_bru_invoice_items(invoice_id);
create index if not exists expedisi_bru_payments_invoice_idx on public.expedisi_bru_payments(invoice_id,paid_on);
insert into public.expedisi_bru_areas(area_name,tariff_code) values
 ('Dukupuntang / Rajagaluh','138'),('Cingambul','144'),
 ('Bantarujeg / Malausma / Lemahsugih','150'),('Wado / Ciamis','161')
on conflict(area_name) do nothing;

create or replace function public.expedisi_bru_snapshot_trip_tariff()
returns trigger language plpgsql set search_path=''
as $$
declare a public.expedisi_bru_areas%rowtype;
begin
 select * into a from public.expedisi_bru_areas where id=new.last_area_id and active=true;
 if not found then raise exception 'Area terakhir tidak aktif atau tidak ditemukan.'; end if;
 new.area_name_snapshot:=a.area_name; new.tariff_code_snapshot:=a.tariff_code;
 new.tariff_amount_snapshot:=a.tariff_amount; new.updated_at:=now(); return new;
end; $$;
drop trigger if exists expedisi_bru_trip_tariff_snapshot on public.expedisi_bru_trips;
create trigger expedisi_bru_trip_tariff_snapshot before insert or update of last_area_id on public.expedisi_bru_trips
for each row execute function public.expedisi_bru_snapshot_trip_tariff();

create or replace function public.expedisi_bru_create_invoice_v1(p_invoice_date date,p_due_date date,p_trip_ids uuid[],p_notes text default null)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare v_role text; v_invoice_id uuid; v_count integer; v_total numeric(14,2);
begin
 select p.role::text into v_role from public.profiles p where p.user_id=(select auth.uid()) and p.active=true;
 if v_role not in ('ADMIN','KEUANGAN') then raise exception 'Hanya Admin atau Keuangan yang dapat membuat INV Expedisi BRU.'; end if;
 if p_invoice_date is null or coalesce(cardinality(p_trip_ids),0)=0 then raise exception 'Tanggal INV dan minimal satu pengiriman wajib diisi.'; end if;
 if (select count(distinct x) from unnest(p_trip_ids) x)<>cardinality(p_trip_ids) then raise exception 'Pengiriman yang sama dipilih lebih dari satu kali.'; end if;
 select count(*),coalesce(sum(t.tariff_amount_snapshot),0) into v_count,v_total
 from public.expedisi_bru_trips t where t.id=any(p_trip_ids) and t.status='BELUM_INV'
 and t.tariff_amount_snapshot is not null
 and not exists(select 1 from public.expedisi_bru_invoice_items i where i.trip_id=t.id);
 if v_count<>cardinality(p_trip_ids) then raise exception 'Ada pengiriman yang sudah memiliki INV, tidak ditemukan, atau tarif area belum diisi.'; end if;
 insert into public.expedisi_bru_invoices(invoice_date,due_date,total_amount,status,notes)
 values(p_invoice_date,p_due_date,v_total,'TERBIT',nullif(trim(p_notes),'')) returning id into v_invoice_id;
 insert into public.expedisi_bru_invoice_items(invoice_id,trip_id,area_name_snapshot,tariff_code_snapshot,tariff_amount_snapshot,amount)
 select v_invoice_id,t.id,t.area_name_snapshot,t.tariff_code_snapshot,t.tariff_amount_snapshot,t.tariff_amount_snapshot
 from public.expedisi_bru_trips t where t.id=any(p_trip_ids);
 return v_invoice_id;
end; $$;

create or replace function public.expedisi_bru_refresh_invoice_status(p_invoice_id uuid)
returns void language plpgsql security invoker set search_path=''
as $$
declare v_total numeric(14,2); v_paid numeric(14,2);
begin
 select total_amount into v_total from public.expedisi_bru_invoices where id=p_invoice_id;
 if not found then raise exception 'INV Expedisi BRU tidak ditemukan.'; end if;
 select coalesce(sum(amount),0) into v_paid from public.expedisi_bru_payments where invoice_id=p_invoice_id;
 update public.expedisi_bru_invoices set status=case when v_paid>=v_total then 'LUNAS' else 'TERBIT' end
 where id=p_invoice_id and status<>'BATAL';
end; $$;
create or replace function public.expedisi_bru_after_payment()
returns trigger language plpgsql security invoker set search_path=''
as $$ begin perform public.expedisi_bru_refresh_invoice_status(new.invoice_id); return new; end; $$;
drop trigger if exists expedisi_bru_payment_status on public.expedisi_bru_payments;
create trigger expedisi_bru_payment_status after insert on public.expedisi_bru_payments
for each row execute function public.expedisi_bru_after_payment();

alter table public.expedisi_bru_areas enable row level security;
alter table public.expedisi_bru_trips enable row level security;
alter table public.expedisi_bru_invoices enable row level security;
alter table public.expedisi_bru_invoice_items enable row level security;
alter table public.expedisi_bru_payments enable row level security;
grant select,insert,update,delete on public.expedisi_bru_areas,public.expedisi_bru_trips,public.expedisi_bru_invoices,public.expedisi_bru_invoice_items,public.expedisi_bru_payments to authenticated;

drop policy if exists "expedisi bru area read" on public.expedisi_bru_areas;
create policy "expedisi bru area read" on public.expedisi_bru_areas for select to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','LOGISTIK','KEUANGAN','OWNER')));
drop policy if exists "expedisi bru area admin write" on public.expedisi_bru_areas;
create policy "expedisi bru area admin write" on public.expedisi_bru_areas for all to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role='ADMIN'))
with check(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role='ADMIN'));

drop policy if exists "expedisi bru trip read" on public.expedisi_bru_trips;
create policy "expedisi bru trip read" on public.expedisi_bru_trips for select to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','LOGISTIK','KEUANGAN','OWNER')));
drop policy if exists "expedisi bru trip operational write" on public.expedisi_bru_trips;
create policy "expedisi bru trip operational write" on public.expedisi_bru_trips for all to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','LOGISTIK')))
with check(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','LOGISTIK')));

drop policy if exists "expedisi bru invoice read" on public.expedisi_bru_invoices;
create policy "expedisi bru invoice read" on public.expedisi_bru_invoices for select to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','LOGISTIK','KEUANGAN','OWNER')));
drop policy if exists "expedisi bru invoice finance write" on public.expedisi_bru_invoices;
create policy "expedisi bru invoice finance write" on public.expedisi_bru_invoices for all to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN')))
with check(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN')));

drop policy if exists "expedisi bru invoice items read" on public.expedisi_bru_invoice_items;
create policy "expedisi bru invoice items read" on public.expedisi_bru_invoice_items for select to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','LOGISTIK','KEUANGAN','OWNER')));
drop policy if exists "expedisi bru invoice items finance write" on public.expedisi_bru_invoice_items;
create policy "expedisi bru invoice items finance write" on public.expedisi_bru_invoice_items for all to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN')))
with check(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN')));

drop policy if exists "expedisi bru payment read" on public.expedisi_bru_payments;
create policy "expedisi bru payment read" on public.expedisi_bru_payments for select to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','LOGISTIK','KEUANGAN','OWNER')));
drop policy if exists "expedisi bru payment finance write" on public.expedisi_bru_payments;
create policy "expedisi bru payment finance write" on public.expedisi_bru_payments for all to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN')))
with check(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN')));

revoke all on function public.expedisi_bru_create_invoice_v1(date,date,uuid[],text) from public,anon;
grant execute on function public.expedisi_bru_create_invoice_v1(date,date,uuid[],text) to authenticated;
revoke all on function public.expedisi_bru_refresh_invoice_status(uuid) from public,anon;
grant execute on function public.expedisi_bru_refresh_invoice_status(uuid) to authenticated;
revoke all on function public.expedisi_bru_after_payment() from public,anon,authenticated;

-- Hardened version: reject missing role and prevent overpayment.
create or replace function public.expedisi_bru_create_invoice_v1(p_invoice_date date,p_due_date date,p_trip_ids uuid[],p_notes text default null)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare v_role text; v_invoice_id uuid; v_count integer; v_total numeric(14,2);
begin
 select p.role::text into v_role from public.profiles p where p.user_id=(select auth.uid()) and p.active=true;
 if coalesce(v_role,'') not in ('ADMIN','KEUANGAN') then raise exception 'Hanya Admin atau Keuangan yang dapat membuat INV Expedisi BRU.'; end if;
 if p_invoice_date is null or coalesce(cardinality(p_trip_ids),0)=0 then raise exception 'Tanggal INV dan minimal satu pengiriman wajib diisi.'; end if;
 if (select count(distinct x) from unnest(p_trip_ids) x)<>cardinality(p_trip_ids) then raise exception 'Pengiriman yang sama dipilih lebih dari satu kali.'; end if;
 select count(*),coalesce(sum(t.tariff_amount_snapshot),0) into v_count,v_total
 from public.expedisi_bru_trips t where t.id=any(p_trip_ids) and t.status='BELUM_INV'
 and t.tariff_amount_snapshot is not null
 and not exists(select 1 from public.expedisi_bru_invoice_items i where i.trip_id=t.id);
 if v_count<>cardinality(p_trip_ids) then raise exception 'Ada pengiriman yang sudah memiliki INV, tidak ditemukan, atau tarif area belum diisi.'; end if;
 insert into public.expedisi_bru_invoices(invoice_date,due_date,total_amount,status,notes)
 values(p_invoice_date,p_due_date,v_total,'TERBIT',nullif(trim(p_notes),'')) returning id into v_invoice_id;
 insert into public.expedisi_bru_invoice_items(invoice_id,trip_id,area_name_snapshot,tariff_code_snapshot,tariff_amount_snapshot,amount)
 select v_invoice_id,t.id,t.area_name_snapshot,t.tariff_code_snapshot,t.tariff_amount_snapshot,t.tariff_amount_snapshot
 from public.expedisi_bru_trips t where t.id=any(p_trip_ids);
 return v_invoice_id;
end; $$;

create or replace function public.expedisi_bru_validate_payment()
returns trigger language plpgsql security invoker set search_path=''
as $$
declare v_total numeric(14,2); v_paid numeric(14,2); v_status text;
begin
 select total_amount,status into v_total,v_status from public.expedisi_bru_invoices where id=new.invoice_id;
 if not found then raise exception 'INV Expedisi BRU tidak ditemukan.'; end if;
 if v_status='BATAL' then raise exception 'INV yang dibatalkan tidak dapat menerima pembayaran.'; end if;
 select coalesce(sum(amount),0) into v_paid from public.expedisi_bru_payments where invoice_id=new.invoice_id;
 if new.amount>greatest(0,v_total-v_paid) then raise exception 'Nominal pembayaran melebihi sisa tagihan INV.'; end if;
 return new;
end; $$;
drop trigger if exists expedisi_bru_payment_validate on public.expedisi_bru_payments;
create trigger expedisi_bru_payment_validate before insert on public.expedisi_bru_payments
for each row execute function public.expedisi_bru_validate_payment();
revoke all on function public.expedisi_bru_validate_payment() from public,anon,authenticated;

-- Finance documents are not visible to the Logistics role.
drop policy if exists "expedisi bru invoice read" on public.expedisi_bru_invoices;
create policy "expedisi bru invoice read" on public.expedisi_bru_invoices for select to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN','OWNER')));
drop policy if exists "expedisi bru invoice items read" on public.expedisi_bru_invoice_items;
create policy "expedisi bru invoice items read" on public.expedisi_bru_invoice_items for select to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN','OWNER')));
drop policy if exists "expedisi bru payment read" on public.expedisi_bru_payments;
create policy "expedisi bru payment read" on public.expedisi_bru_payments for select to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN','OWNER')));
revoke update on public.expedisi_bru_trips from authenticated;
grant update(status) on public.expedisi_bru_trips to authenticated;
drop policy if exists "expedisi bru trip finance status update" on public.expedisi_bru_trips;
create policy "expedisi bru trip finance status update" on public.expedisi_bru_trips for update to authenticated
using(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN')))
with check(exists(select 1 from public.profiles p where p.user_id=(select auth.uid()) and p.active=true and p.role in ('ADMIN','KEUANGAN')));
create or replace function public.expedisi_bru_create_invoice_v1(p_invoice_date date,p_due_date date,p_trip_ids uuid[],p_notes text default null)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare v_role text; v_invoice_id uuid; v_count integer; v_total numeric(14,2);
begin
 select p.role::text into v_role from public.profiles p where p.user_id=(select auth.uid()) and p.active=true;
 if coalesce(v_role,'') not in ('ADMIN','KEUANGAN') then raise exception 'Hanya Admin atau Keuangan yang dapat membuat INV Expedisi BRU.'; end if;
 if p_invoice_date is null or coalesce(cardinality(p_trip_ids),0)=0 then raise exception 'Tanggal INV dan minimal satu pengiriman wajib diisi.'; end if;
 if (select count(distinct x) from unnest(p_trip_ids) x)<>cardinality(p_trip_ids) then raise exception 'Pengiriman yang sama dipilih lebih dari satu kali.'; end if;
 select count(*),coalesce(sum(t.tariff_amount_snapshot),0) into v_count,v_total from public.expedisi_bru_trips t
 where t.id=any(p_trip_ids) and t.status='BELUM_INV' and t.tariff_amount_snapshot is not null
 and not exists(select 1 from public.expedisi_bru_invoice_items i where i.trip_id=t.id);
 if v_count<>cardinality(p_trip_ids) then raise exception 'Ada pengiriman yang sudah memiliki INV, tidak ditemukan, atau tarif area belum diisi.'; end if;
 insert into public.expedisi_bru_invoices(invoice_date,due_date,total_amount,status,notes)
 values(p_invoice_date,p_due_date,v_total,'TERBIT',nullif(trim(p_notes),'')) returning id into v_invoice_id;
 insert into public.expedisi_bru_invoice_items(invoice_id,trip_id,area_name_snapshot,tariff_code_snapshot,tariff_amount_snapshot,amount)
 select v_invoice_id,t.id,t.area_name_snapshot,t.tariff_code_snapshot,t.tariff_amount_snapshot,t.tariff_amount_snapshot
 from public.expedisi_bru_trips t where t.id=any(p_trip_ids);
 update public.expedisi_bru_trips set status='SUDAH_INV' where id=any(p_trip_ids);
 return v_invoice_id;
end; $$;
