-- Expedisi driver ownership, Nanang settlement and finance integration.
-- Historical SJ/invoices/payments are retained; the new driver settlement rule applies
-- only to invoice payments recorded from the deployment date onward.

alter table public.expedition_drivers
  add column if not exists settlement_type text not null default 'COMPANY_VEHICLE'
  check (settlement_type in ('PERSONAL_VEHICLE','COMPANY_VEHICLE'));

alter table public.expedition_vehicles
  add column if not exists ownership_type text not null default 'COMPANY'
  check (ownership_type in ('PERSONAL','COMPANY')),
  add column if not exists assigned_driver_id uuid
  references public.expedition_drivers(id) on delete set null;

update public.expedition_drivers
set settlement_type = case when lower(btrim(name))='nanang'
  then 'PERSONAL_VEHICLE' else 'COMPANY_VEHICLE' end,
  updated_at = now()
where lower(btrim(name)) in ('nanang','arip indirwan');

update public.expedition_vehicles v
set ownership_type = case
  when upper(regexp_replace(btrim(v.plate_number),'[[:space:]]+','','g')) in ('B9267TJ','G8394ZM') then 'PERSONAL'
  else 'COMPANY' end,
  assigned_driver_id = d.id,
  updated_at = now()
from public.expedition_drivers d
where (upper(regexp_replace(btrim(v.plate_number),'[[:space:]]+','','g')) in ('B9267TJ','G8394ZM')
       and lower(btrim(d.name))='nanang')
   or (upper(regexp_replace(btrim(v.plate_number),'[[:space:]]+','','g'))='D9399UA'
       and lower(btrim(d.name))='arip indirwan');

create index if not exists expedition_vehicles_assigned_driver_idx
  on public.expedition_vehicles(assigned_driver_id);

create table if not exists public.finance_expedition_driver_payouts (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.finance_expedition_invoices(id) on delete restrict,
  driver_name text not null,
  trip_count integer not null check (trip_count > 0),
  invoice_total numeric not null check (invoice_total >= 0),
  gross_share numeric not null check (gross_share >= 0),
  tax_share numeric not null check (tax_share >= 0),
  net_cash_share numeric not null check (net_cash_share >= 0),
  company_fee numeric not null check (company_fee >= 0),
  payout_amount numeric not null check (payout_amount >= 0),
  paid_on date not null,
  method text,
  reference text,
  notes text,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  constraint finance_expedition_driver_payouts_invoice_driver_key unique(invoice_id,driver_name)
);

alter table public.finance_expedition_driver_payouts enable row level security;
drop policy if exists finance_expedition_driver_payouts_read on public.finance_expedition_driver_payouts;
create policy finance_expedition_driver_payouts_read
on public.finance_expedition_driver_payouts for select to authenticated
using (private.my_bms_role() in ('ADMIN','KEUANGAN','OWNER'));
revoke all on public.finance_expedition_driver_payouts from anon;
grant select on public.finance_expedition_driver_payouts to authenticated;

create or replace function public.enforce_expedition_driver_vehicle_rules()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_owner text;
begin
  if lower(btrim(coalesce(new.driver,'')))='nanang' then
    select ownership_type into v_owner from public.expedition_vehicles
    where upper(regexp_replace(btrim(plate_number),'[[:space:]]+','','g')) =
          upper(regexp_replace(btrim(coalesce(new.vehicle,'')),'[[:space:]]+','','g'))
      and active limit 1;
    if v_owner is distinct from 'PERSONAL' then
      raise exception 'Nanang wajib menggunakan kendaraan pribadi. Kas Jalan dan BOP perusahaan tidak berlaku.';
    end if;
  elsif lower(btrim(coalesce(new.driver,'')))='arip indirwan' then
    select ownership_type into v_owner from public.expedition_vehicles
    where upper(regexp_replace(btrim(plate_number),'[[:space:]]+','','g')) =
          upper(regexp_replace(btrim(coalesce(new.vehicle,'')),'[[:space:]]+','','g'))
      and active limit 1;
    if v_owner is distinct from 'COMPANY' then
      raise exception 'Arip Indirwan wajib menggunakan kendaraan perusahaan.';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_expedition_driver_vehicle_rules on public.finance_expedition_trips;
create trigger trg_expedition_driver_vehicle_rules
before insert or update of driver,vehicle on public.finance_expedition_trips
for each row execute function public.enforce_expedition_driver_vehicle_rules();

create or replace function public.finance_expedition_driver_payout_preview_v1()
returns table(
  invoice_id uuid, invoice_number text, invoice_date date, customer_name text,
  invoice_total numeric, cash_received numeric, tax_deduction numeric,
  nanang_sj_count integer, nanang_gross_share numeric, nanang_tax_share numeric,
  nanang_net_cash_share numeric, company_fee numeric, payout_due numeric,
  payout_id uuid, payout_paid_on date
)
language plpgsql security definer set search_path=''
as $$
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid()
    and p.active and p.role in ('ADMIN','KEUANGAN','OWNER')) then
    raise exception 'Akses ditolak.';
  end if;
  return query
  with totals as (
    select i.id invoice_id,i.invoice_number,i.invoice_date,i.customer_name,
      coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric invoice_total
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status='PAID'
    group by i.id
  ), paid as (
    select p.invoice_id,sum(p.amount)::numeric cash_received,
      sum(p.tax_deduction)::numeric tax_deduction,
      max(p.paid_on) paid_on
    from public.finance_expedition_payments p
    group by p.invoice_id
  ), nanang as (
    select ii.invoice_id,count(*)::integer sj_count,
      sum(t.trip_price+t.additional-t.deduction)::numeric gross_share
    from public.finance_expedition_invoice_items ii
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where lower(btrim(coalesce(t.driver,'')))='nanang'
    group by ii.invoice_id
  )
  select t.invoice_id,t.invoice_number,t.invoice_date,t.customer_name,t.invoice_total,
    p.cash_received,p.tax_deduction,n.sj_count,n.gross_share,
    case when t.invoice_total>0 then p.tax_deduction*n.gross_share/t.invoice_total else 0 end,
    case when t.invoice_total>0 then p.cash_received*n.gross_share/t.invoice_total else 0 end,
    (n.sj_count*100000)::numeric,
    greatest(0,case when t.invoice_total>0 then p.cash_received*n.gross_share/t.invoice_total else 0 end-(n.sj_count*100000)::numeric),
    x.id,x.paid_on
  from totals t join paid p on p.invoice_id=t.invoice_id
  join nanang n on n.invoice_id=t.invoice_id
  left join public.finance_expedition_driver_payouts x
    on x.invoice_id=t.invoice_id and lower(x.driver_name)='nanang'
  where p.paid_on >= current_date
  order by t.invoice_date desc,t.invoice_number;
end $$;
revoke all on function public.finance_expedition_driver_payout_preview_v1() from public,anon;
grant execute on function public.finance_expedition_driver_payout_preview_v1() to authenticated;

create or replace function public.finance_pay_expedition_driver_payout_v1(
  p_invoice_id uuid,p_paid_on date,p_method text default 'TRANSFER',
  p_reference text default null,p_notes text default null
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_invoice_total numeric; v_cash numeric; v_tax numeric; v_count integer;
  v_gross numeric; v_tax_share numeric; v_net_share numeric; v_fee numeric;
  v_payout numeric; v_id uuid; v_paid_on date;
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid()
    and p.active and p.role in ('ADMIN','KEUANGAN')) then
    raise exception 'Akses ditolak.';
  end if;
  if p_paid_on is null then raise exception 'Tanggal pembayaran hak sopir wajib.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('EXPEDITION-DRIVER-PAYOUT:'||p_invoice_id::text,0));
  select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric
    into v_invoice_total
  from public.finance_expedition_invoice_items ii
  join public.finance_expedition_trips t on t.id=ii.trip_id
  where ii.invoice_id=p_invoice_id;
  if not exists(select 1 from public.finance_expedition_invoices i
    where i.id=p_invoice_id and i.status='PAID') then
    raise exception 'Invoice belum berstatus PAID.';
  end if;
  select coalesce(sum(amount),0),coalesce(sum(tax_deduction),0),max(paid_on)
    into v_cash,v_tax,v_paid_on
  from public.finance_expedition_payments where invoice_id=p_invoice_id;
  if v_paid_on is null or v_paid_on<current_date then
    raise exception 'Pembagian ini hanya berlaku untuk penerimaan sejak aturan baru diberlakukan.';
  end if;
  select count(*)::integer,coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric
    into v_count,v_gross
  from public.finance_expedition_invoice_items ii
  join public.finance_expedition_trips t on t.id=ii.trip_id
  where ii.invoice_id=p_invoice_id and lower(btrim(coalesce(t.driver,'')))='nanang';
  if v_count=0 then raise exception 'Invoice ini tidak memiliki SJ Nanang.';
  end if;
  if v_invoice_total<=0 then raise exception 'Total invoice tidak valid.';
  end if;
  v_tax_share:=v_tax*v_gross/v_invoice_total;
  v_net_share:=v_cash*v_gross/v_invoice_total;
  v_fee:=v_count*100000;
  if v_net_share+0.0001<v_fee then
    raise exception 'Bagian bersih Nanang lebih kecil dari potongan perusahaan Rp %.',v_fee;
  end if;
  v_payout:=v_net_share-v_fee;
  insert into public.finance_expedition_driver_payouts(
    invoice_id,driver_name,trip_count,invoice_total,gross_share,tax_share,
    net_cash_share,company_fee,payout_amount,paid_on,method,reference,notes,created_by
  ) values (
    p_invoice_id,'Nanang',v_count,v_invoice_total,v_gross,v_tax_share,
    v_net_share,v_fee,v_payout,p_paid_on,nullif(trim(coalesce(p_method,'')),''),
    nullif(trim(coalesce(p_reference,'')),''),nullif(trim(coalesce(p_notes,'')),''),auth.uid()
  ) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.finance_pay_expedition_driver_payout_v1(uuid,date,text,text,text) from public,anon;
grant execute on function public.finance_pay_expedition_driver_payout_v1(uuid,date,text,text,text) to authenticated;

create or replace function public.prevent_paid_expedition_payment_edit_after_driver_payout()
returns trigger language plpgsql set search_path=''
as $$
begin
  if exists(select 1 from public.finance_expedition_driver_payouts p where p.invoice_id=old.invoice_id) then
    raise exception 'Penerimaan tidak dapat diubah/dihapus setelah hak sopir dibayarkan. Koreksi hak sopir terlebih dahulu.';
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end $$;
drop trigger if exists trg_prevent_paid_expedition_payment_edit on public.finance_expedition_payments;
create trigger trg_prevent_paid_expedition_payment_edit
before update or delete on public.finance_expedition_payments
for each row execute function public.prevent_paid_expedition_payment_edit_after_driver_payout();

create or replace function public.finance_create_expedition_kas_jalan_v1(
 p_trip_date date,p_driver text,p_vehicle text,p_zone text,p_amount numeric,p_notes text default null
) returns uuid language plpgsql security definer
set search_path='public','private','pg_temp'
as $$
declare v_id uuid;
begin
 if not exists(select 1 from public.profiles where user_id=auth.uid() and active and role in ('ADMIN','KEUANGAN'))
 then raise exception 'Akses ditolak.'; end if;
 if lower(btrim(coalesce(p_driver,'')))='nanang' then
   raise exception 'Nanang menggunakan kendaraan pribadi dan tidak menerima Kas Jalan perusahaan.';
 end if;
 if p_trip_date is null then raise exception 'Tanggal Kas Jalan wajib.'; end if;
 if nullif(trim(p_driver),'') is null or nullif(trim(p_vehicle),'') is null or nullif(trim(p_zone),'') is null
 then raise exception 'Sopir, kendaraan, dan rute wajib.'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'Nominal Kas Jalan harus lebih dari nol.'; end if;
 insert into public.finance_expedition_trips(
  trip_date,mts_sj,rr,driver,vehicle,zone,destination,cargo,total_qty,
  trip_price,additional,deduction,reference,notes,created_by
 ) values(
  p_trip_date,null,null,trim(p_driver),trim(p_vehicle),trim(p_zone),
  'MENUNGGU SURAT JALAN',null,null,0,0,0,'KAS_JALAN_PENDING_SJ',
  nullif(trim(coalesce(p_notes,'')),''),auth.uid()
 ) returning id into v_id;
 insert into public.finance_expedition_bop(
  incurred_on,category,amount,trip_id,driver,vehicle,route,reference,notes,created_by
 ) values(
  p_trip_date,'OPERASIONAL',p_amount,v_id,trim(p_driver),trim(p_vehicle),trim(p_zone),
  'AUTO_TRIP','Kas Jalan diajukan sopir - menunggu Surat Jalan/MTS dari Logistik',auth.uid()
 );
 insert into public.audit_events(actor,action,table_name,record_id,new_data)
 values(auth.uid(),'CREATE_KAS_JALAN','finance_expedition_trips',v_id::text,
  jsonb_build_object('status','MENUNGGU_SURAT_JALAN','amount',p_amount,'driver',trim(p_driver),'vehicle',trim(p_vehicle),'route',trim(p_zone)));
 return v_id;
end $$;

create or replace function public.finance_post_expedition_bop_for_trip(p_trip_id uuid)
returns numeric language plpgsql security definer set search_path=''
as $$
declare v_trip public.finance_expedition_trips%rowtype; v_route public.expedition_routes%rowtype; v_total numeric:=0;
begin
 if not exists(select 1 from public.profiles p where p.user_id=auth.uid() and p.active and p.role in ('ADMIN','KEUANGAN')) then raise exception 'Akses ditolak.'; end if;
 select * into v_trip from public.finance_expedition_trips where id=p_trip_id;
 if not found then raise exception 'Trip tidak ditemukan.'; end if;
 if lower(btrim(coalesce(v_trip.driver,'')))='nanang' then raise exception 'Nanang tidak menerima BOP/Kas Jalan perusahaan.'; end if;
 perform pg_advisory_xact_lock(hashtext('EXP_BOP:'||p_trip_id::text));
 if exists(select 1 from public.finance_expedition_bop where trip_id=p_trip_id and reference='AUTO_TRIP') then
  select coalesce(sum(amount),0) into v_total from public.finance_expedition_bop where trip_id=p_trip_id and reference='AUTO_TRIP'; return v_total;
 end if;
 select * into v_route from public.expedition_routes where route_name=v_trip.zone and active limit 1;
 if not found then raise exception 'Master Rute untuk trip ini tidak ditemukan.'; end if;
 v_total:=coalesce(v_route.bop_operasional,0)+coalesce(v_route.bop_bbm,0)+coalesce(v_route.bop_tol,0)+coalesce(v_route.bop_uang_jalan,0)+coalesce(v_route.bop_makan_sopir,0)+coalesce(v_route.bop_bongkar_muat,0);
 if v_total<=0 then raise exception 'Biaya standar BOP untuk rute % belum diisi di Master Rute.',v_trip.zone; end if;
 if coalesce(v_route.bop_operasional,0)>0 then insert into public.finance_expedition_bop(incurred_on,category,amount,trip_id,driver,vehicle,route,reference,notes,created_by) values(v_trip.trip_date,'OPERASIONAL',v_route.bop_operasional,v_trip.id,v_trip.driver,v_trip.vehicle,v_trip.zone,'AUTO_TRIP','Total OP dari Master Rute',auth.uid()); end if;
 if coalesce(v_route.bop_bbm,0)>0 then insert into public.finance_expedition_bop(incurred_on,category,amount,trip_id,driver,vehicle,route,reference,notes,created_by) values(v_trip.trip_date,'BBM',v_route.bop_bbm,v_trip.id,v_trip.driver,v_trip.vehicle,v_trip.zone,'AUTO_TRIP','Otomatis dari Master Rute',auth.uid()); end if;
 if coalesce(v_route.bop_tol,0)>0 then insert into public.finance_expedition_bop(incurred_on,category,amount,trip_id,driver,vehicle,route,reference,notes,created_by) values(v_trip.trip_date,'TOL',v_route.bop_tol,v_trip.id,v_trip.driver,v_trip.vehicle,v_trip.zone,'AUTO_TRIP','Otomatis dari Master Rute',auth.uid()); end if;
 if coalesce(v_route.bop_uang_jalan,0)>0 then insert into public.finance_expedition_bop(incurred_on,category,amount,trip_id,driver,vehicle,route,reference,notes,created_by) values(v_trip.trip_date,'UANG_JALAN',v_route.bop_uang_jalan,v_trip.id,v_trip.driver,v_trip.vehicle,v_trip.zone,'AUTO_TRIP','Otomatis dari Master Rute',auth.uid()); end if;
 if coalesce(v_route.bop_makan_sopir,0)>0 then insert into public.finance_expedition_bop(incurred_on,category,amount,trip_id,driver,vehicle,route,reference,notes,created_by) values(v_trip.trip_date,'MAKAN_SOPIR',v_route.bop_makan_sopir,v_trip.id,v_trip.driver,v_trip.vehicle,v_trip.zone,'AUTO_TRIP','Otomatis dari Master Rute',auth.uid()); end if;
 if coalesce(v_route.bop_bongkar_muat,0)>0 then insert into public.finance_expedition_bop(incurred_on,category,amount,trip_id,driver,vehicle,route,reference,notes,created_by) values(v_trip.trip_date,'BONGKAR_MUAT',v_route.bop_bongkar_muat,v_trip.id,v_trip.driver,v_trip.vehicle,v_trip.zone,'AUTO_TRIP','Otomatis dari Master Rute',auth.uid()); end if;
 return v_total;
end $$;

create or replace function public.finance_post_expedition_bop_for_trip(p_trip_id uuid,p_operational_override numeric)
returns numeric language plpgsql security definer set search_path=''
as $$
declare v_trip public.finance_expedition_trips%rowtype; v_total numeric;
begin
 if not exists(select 1 from public.profiles p where p.user_id=auth.uid() and p.active and p.role in ('ADMIN','KEUANGAN')) then raise exception 'Akses ditolak.'; end if;
 if p_operational_override is null then return public.finance_post_expedition_bop_for_trip(p_trip_id); end if;
 if p_operational_override<=0 then raise exception 'Total OP khusus harus lebih dari nol.'; end if;
 select * into v_trip from public.finance_expedition_trips where id=p_trip_id;
 if not found then raise exception 'Trip tidak ditemukan.'; end if;
 if lower(btrim(coalesce(v_trip.driver,'')))='nanang' then raise exception 'Nanang tidak menerima BOP/Kas Jalan perusahaan.'; end if;
 perform pg_advisory_xact_lock(hashtext('EXP_BOP:'||p_trip_id::text));
 if exists(select 1 from public.finance_expedition_bop where trip_id=p_trip_id and reference='AUTO_TRIP') then
  select coalesce(sum(amount),0) into v_total from public.finance_expedition_bop where trip_id=p_trip_id and reference='AUTO_TRIP'; return v_total;
 end if;
 insert into public.finance_expedition_bop(incurred_on,category,amount,trip_id,driver,vehicle,route,reference,notes,created_by)
 values(v_trip.trip_date,'OPERASIONAL',p_operational_override,v_trip.id,v_trip.driver,v_trip.vehicle,v_trip.zone,'AUTO_TRIP','Total OP khusus sesuai buku besar',auth.uid());
 return p_operational_override;
end $$;

create or replace function public.finance_correct_expedition_trip_op(p_trip_id uuid,p_amount numeric)
returns numeric language plpgsql security definer set search_path=''
as $$
declare v_row public.finance_expedition_bop%rowtype; v_count integer; v_driver text;
begin
 if not exists(select 1 from public.profiles p where p.user_id=auth.uid() and p.active and p.role in ('ADMIN','KEUANGAN')) then raise exception 'Akses ditolak.'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'Nominal OP harus lebih dari nol.'; end if;
 select driver into v_driver from public.finance_expedition_trips where id=p_trip_id;
 if lower(btrim(coalesce(v_driver,'')))='nanang' then raise exception 'Nanang tidak menerima BOP/Kas Jalan perusahaan.'; end if;
 perform pg_advisory_xact_lock(hashtext('EXP_BOP:'||p_trip_id::text));
 select count(*) into v_count from public.finance_expedition_bop where trip_id=p_trip_id and reference='AUTO_TRIP';
 if v_count<>1 then raise exception 'Koreksi otomatis hanya tersedia untuk satu catatan OP pada trip ini.'; end if;
 select * into v_row from public.finance_expedition_bop where trip_id=p_trip_id and reference='AUTO_TRIP' and category='OPERASIONAL' for update;
 if not found then raise exception 'Catatan OP trip tidak ditemukan.'; end if;
 if v_row.amount=p_amount then return p_amount; end if;
 update public.finance_expedition_bop set amount=p_amount where id=v_row.id;
 insert into public.audit_events(actor,action,table_name,record_id,old_data,new_data)
 values(auth.uid(),'UPDATE','finance_expedition_bop',v_row.id::text,
 jsonb_build_object('trip_id',p_trip_id,'amount',v_row.amount,'category',v_row.category),
 jsonb_build_object('trip_id',p_trip_id,'amount',p_amount,'category',v_row.category));
 return p_amount;
end $$;

create or replace function public.finance_expedition_profit_loss_v2()
returns table(
  expedition_revenue numeric,operational_bop numeric,operational_profit numeric,
  maintenance_bop numeric,net_profit numeric,cash_received numeric,receivable numeric
)
language sql security definer set search_path=''
as $$
  with revenue as (
    select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric amount
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status in ('ISSUED','PAID')
  ), operational as (
    select coalesce(sum(amount),0)::numeric amount from public.finance_expedition_bop
    where category not in ('SERVIS','BAN','PAJAK_KENDARAAN','PERBAIKAN')
  ), maintenance as (
    select coalesce(sum(amount),0)::numeric amount from public.finance_expedition_maintenance
  ), paid as (
    select coalesce(sum(amount),0)::numeric amount from public.finance_expedition_payments
  ), tax as (
    select coalesce(sum(tax_deduction),0)::numeric amount from public.finance_expedition_payments
  ), driver_payout as (
    select coalesce(sum(payout_amount),0)::numeric amount from public.finance_expedition_driver_payouts
  ), receivable as (
    select greatest(coalesce(sum(t.trip_price+t.additional-t.deduction),0)
      -coalesce((select sum(amount+tax_deduction) from public.finance_expedition_payments),0),0)::numeric amount
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status in ('ISSUED','PAID')
  )
  select revenue.amount,operational.amount,revenue.amount-tax.amount-operational.amount,
    maintenance.amount,revenue.amount-tax.amount-operational.amount-maintenance.amount-driver_payout.amount,
    paid.amount,receivable.amount
  from revenue,operational,maintenance,paid,tax,driver_payout,receivable
  where private.my_bms_role() in ('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role);
$$;
revoke execute on function public.finance_expedition_profit_loss_v2() from public,anon;
grant execute on function public.finance_expedition_profit_loss_v2() to authenticated;

-- Keep every existing company cashflow source intact and add driver payout once.
create or replace function public.finance_cashflow_entries_v6()
returns table(txn_date date,txn_type text,source text,amount numeric,barn_id uuid,contract_assignment_id uuid,detail text,reference text)
language plpgsql security definer set search_path=''
as $$
begin
  if not exists (
    select 1 from public.profiles p
    where p.user_id=auth.uid() and p.active
      and p.role in ('ADMIN','KEUANGAN','OWNER')
  ) then raise exception 'Akses ditolak.'; end if;

  return query
  select r.received_on,'MASUK'::text,'RHPP REAL'::text,r.amount,r.barn_id,r.contract_assignment_id,
         public.finance_original_note_v1(r.notes),coalesce(r.reference,'')
  from public.rhpp_real r
  union all
  select b.incurred_on,'KELUAR','BOP PRODUKSI',b.amount,b.barn_id,b.contract_assignment_id,
         public.finance_original_note_v1(b.notes),coalesce(b.reference,'')
  from public.bop b where coalesce(b.source_type,'')<>'ABK_SALARY'
  union all
  select b.incurred_on,'KELUAR','BOP UMUM',b.amount,null::uuid,null::uuid,
         public.finance_original_note_v1(b.notes),coalesce(b.reference,'')
  from public.bop_outside b
  union all
  select a.advanced_on,'KELUAR','KASBON',a.amount,a.barn_id,a.contract_assignment_id,
         public.finance_original_note_v1(a.description),coalesce(a.reference,'')
  from public.advances a where not a.is_historical_balance
  union all
  select p.paid_on,'MASUK','CICILAN KASBON',p.amount,a.barn_id,a.contract_assignment_id,
         public.finance_original_note_v1(p.notes),coalesce(p.reference,'')
  from public.advance_payments p join public.advances a on a.id=p.advance_id
  where p.method<>'POTONG_GAJI'
  union all
  select s.paid_on,'KELUAR','GAJI ABK',s.net_paid,s.barn_id,s.contract_assignment_id,
         public.finance_original_note_v1(s.notes),coalesce(s.reference,'')
  from public.abk_cycle_salaries s where s.net_paid>0
  union all
  select p.paid_on,'KELUAR','BAYAR HUTANG SUPPLIER',p.amount,p.barn_id,p.contract_assignment_id,
         public.finance_original_note_v1(p.notes),coalesce(p.reference,'')
  from public.supplier_payments p
  union all
  select r.received_on,'MASUK','PENJUALAN MANDIRI',r.amount,h.barn_id,h.contract_assignment_id,
         public.finance_original_note_v1(r.notes),coalesce(r.reference,'')
  from public.finance_mandiri_sales_receipts r
  join public.marketing_contract_harvests h on h.id=r.harvest_id
  join public.logistics_contract_assignments a on a.id=h.contract_assignment_id
  where a.cycle_type='MANDIRI'
  union all
  select p.paid_on,'KELUAR','BAYAR SUPPLIER MANDIRI',p.amount,
         case when alloc.cnt=1 then alloc.barn_id else null::uuid end,
         case when alloc.cnt=1 then alloc.contract_assignment_id else null::uuid end,
         public.finance_original_note_v1(p.notes),coalesce(p.reference,'')
  from public.finance_mandiri_supplier_payments p
  join public.logistics_mandiri_purchases mp on mp.id=p.purchase_id
  left join lateral (
    select count(*) cnt,
           max(a.contract_assignment_id::text)::uuid contract_assignment_id,
           max(ca.barn_id::text)::uuid barn_id
    from public.logistics_mandiri_purchase_allocations a
    join public.logistics_contract_assignments ca on ca.id=a.contract_assignment_id
    where a.purchase_id=mp.id
  ) alloc on true
  union all
  select p.paid_on,'MASUK','PENDAPATAN EXPEDISI',p.amount,null::uuid,null::uuid,
         public.finance_original_note_v1(p.notes),coalesce(p.reference,'')
  from public.finance_expedition_payments p
  union all
  select p.paid_on,'MASUK','PENDAPATAN EXPEDISI',p.amount,null::uuid,null::uuid,
         public.finance_original_note_v1(
           concat('INV BRU ',i.invoice_number,case when nullif(btrim(p.notes),'') is null then '' else ' · '||p.notes end)
         ),coalesce(p.reference,i.invoice_number,'')
  from public.expedisi_bru_payments p
  join public.expedisi_bru_invoices i on i.id=p.invoice_id
  union all
  select b.incurred_on,'KELUAR','BOP EXPEDISI',b.amount,null::uuid,null::uuid,
         public.finance_original_note_v1(b.notes),coalesce(b.reference,'')
  from public.finance_expedition_bop b
  where coalesce(b.reference,'') not like 'BRU-KAS-JALAN-REALISASI:%'
  union all
  select p.paid_on,'KELUAR','BAGI HASIL SOPIR EXPEDISI',p.payout_amount,null::uuid,null::uuid,
         public.finance_original_note_v1(concat('Pembayaran hak ',p.driver_name,' · INV ',i.invoice_number,' · ',p.trip_count,' SJ · bagian perusahaan Rp ',p.company_fee)),
         coalesce(p.reference,i.invoice_number,'')
  from public.finance_expedition_driver_payouts p
  join public.finance_expedition_invoices i on i.id=p.invoice_id
  union all
  select a.issued_on,'KELUAR','KAS JALAN BRU',a.amount,null::uuid,null::uuid,
         public.finance_original_note_v1(concat('SJ ',t.sj_number,' · ',coalesce(a.driver,''),' · ',coalesce(a.notes,''))),coalesce(a.reference,'')
  from public.expedisi_bru_cash_advances a join public.expedisi_bru_trips t on t.id=a.trip_id
  where a.status<>'VOID'
  union all
  select a.settled_on,'MASUK','PENGEMBALIAN KAS JALAN BRU',a.cash_returned,null::uuid,null::uuid,
         public.finance_original_note_v1(concat('Pengembalian kas jalan SJ ',t.sj_number,' · ',coalesce(a.settlement_notes,''))),coalesce(a.reference,'')
  from public.expedisi_bru_cash_advances a join public.expedisi_bru_trips t on t.id=a.trip_id
  where a.status='SETTLED' and a.cash_returned>0
  union all
  select a.settled_on,'KELUAR','TAMBAHAN KAS JALAN BRU',a.additional_paid,null::uuid,null::uuid,
         public.finance_original_note_v1(concat('Tambahan kas jalan SJ ',t.sj_number,' · ',coalesce(a.settlement_notes,''))),coalesce(a.reference,'')
  from public.expedisi_bru_cash_advances a join public.expedisi_bru_trips t on t.id=a.trip_id
  where a.status='SETTLED' and a.additional_paid>0
  union all
  select m.incurred_on,'KELUAR','PERAWATAN KANDANG',m.amount,m.barn_id,m.contract_assignment_id,
         public.finance_original_note_v1(m.notes),coalesce(m.reference,'')
  from public.barn_maintenance_costs m
  union all
  select m.incurred_on,'KELUAR','PERAWATAN EXPEDISI',m.amount,null::uuid,null::uuid,
         public.finance_original_note_v1(m.notes),coalesce(m.reference,'')
  from public.finance_expedition_maintenance m
  union all
  select b.incurred_on,'KELUAR','GAJI ABK',b.amount,b.barn_id,b.contract_assignment_id,
         public.finance_original_note_v1(b.notes),coalesce(b.reference,'')
  from public.bop b where b.source_type='ABK_SALARY' and b.source_id is null
  union all
  select h.purchase_date,'KELUAR','BELI ASET',h.total_amount,h.barn_id,null::uuid,
         public.finance_original_note_v1(h.notes),coalesce(h.reference,'')
  from public.finance_asset_purchase_invoices h
  union all
  select d.purchase_date,'KELUAR','BELI ASET',d.total_amount,d.barn_id,null::uuid,
         coalesce(public.finance_original_note_v1(d.notes),nullif(btrim(d.description),''),nullif(btrim(d.standard_name),'')),
         coalesce(d.reference,'')
  from public.finance_direct_purchases d
  where d.purchase_type='ASSET' and d.invoice_id is null
  union all
  select h.purchase_date,'KELUAR','BELI UNTUK STOK',h.total_amount,null::uuid,null::uuid,
         public.finance_original_note_v1(h.notes),coalesce(h.reference,'')
  from public.finance_stock_purchase_invoices h;
end $$;
revoke execute on function public.finance_cashflow_entries_v6() from public,anon;
grant execute on function public.finance_cashflow_entries_v6() to authenticated;
