-- BRU cash advances are cash movements, not operating expenses until settled.
create table public.expedisi_bru_cash_advances (
 id uuid primary key default gen_random_uuid(),
 trip_id uuid not null references public.expedisi_bru_trips(id) on delete restrict,
 issued_on date not null, amount numeric(18,2) not null check(amount>0),
 driver text,vehicle text,route text,reference text,notes text,
 status text not null default 'OPEN' check(status in('OPEN','SETTLED','VOID')),
 settled_on date,expense_category text,
 expense_total numeric(18,2) not null default 0 check(expense_total>=0),
 cash_returned numeric(18,2) not null default 0 check(cash_returned>=0),
 additional_paid numeric(18,2) not null default 0 check(additional_paid>=0),
 settlement_notes text,created_by uuid default auth.uid(),
 created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 constraint bru_cash_advance_settlement_balance check(status<>'SETTLED' or amount+additional_paid=expense_total+cash_returned),
 constraint bru_cash_advance_settlement_date check(status<>'SETTLED' or settled_on is not null)
);
alter table public.finance_expedition_bop add column if not exists bru_trip_id uuid references public.expedisi_bru_trips(id) on delete set null;
create index expedisi_bru_cash_advances_trip_idx on public.expedisi_bru_cash_advances(trip_id,issued_on desc);
create index expedisi_bru_cash_advances_status_idx on public.expedisi_bru_cash_advances(status,issued_on desc);
create index finance_expedition_bop_bru_trip_idx on public.finance_expedition_bop(bru_trip_id);
alter table public.expedisi_bru_cash_advances enable row level security;
create policy bru_cash_advance_finance_read on public.expedisi_bru_cash_advances for select to authenticated
using(private.my_bms_role() in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role));
grant select on public.expedisi_bru_cash_advances to authenticated;
revoke insert,update,delete on public.expedisi_bru_cash_advances from anon,authenticated;
CREATE OR REPLACE FUNCTION public.finance_save_bru_cash_advance_v1(p_id uuid, p_trip_id uuid, p_issued_on date, p_amount numeric, p_reference text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;v_trip record;
begin
 if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then raise exception 'Akses ditolak untuk mengelola Kas Jalan BRU.';end if;
 if p_trip_id is null or p_issued_on is null or p_amount is null or p_amount<=0 then raise exception 'Surat Jalan, tanggal, dan nominal kas jalan wajib diisi dengan benar.';end if;
 select t.id,t.sj_number,t.driver_name,t.vehicle_number,t.area_name_snapshot into v_trip from public.expedisi_bru_trips t where t.id=p_trip_id and coalesce(t.status,'')<>'BATAL' for share;
 if not found then raise exception 'Surat Jalan BRU tidak ditemukan atau berstatus BATAL.';end if;
 if p_id is null then
  insert into public.expedisi_bru_cash_advances(trip_id,issued_on,amount,driver,vehicle,route,reference,notes,status,created_by)
  values(p_trip_id,p_issued_on,p_amount,v_trip.driver_name,v_trip.vehicle_number,v_trip.area_name_snapshot,nullif(btrim(p_reference),''),nullif(btrim(p_notes),''),'OPEN',auth.uid()) returning id into v_id;
 else
  update public.expedisi_bru_cash_advances set trip_id=p_trip_id,issued_on=p_issued_on,amount=p_amount,driver=v_trip.driver_name,vehicle=v_trip.vehicle_number,route=v_trip.area_name_snapshot,reference=nullif(btrim(p_reference),''),notes=nullif(btrim(p_notes),''),updated_at=now()
  where id=p_id and status='OPEN' returning id into v_id;
  if v_id is null then raise exception 'Kas Jalan tidak ditemukan atau sudah dipertanggungjawabkan.';end if;
 end if;return v_id;
end $function$

CREATE OR REPLACE FUNCTION public.finance_settle_bru_cash_advance_v1(p_id uuid, p_settled_on date, p_expense_category text, p_expense_total numeric, p_cash_returned numeric, p_additional_paid numeric, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_advance record;v_bop_id uuid;
begin
 if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then raise exception 'Akses ditolak untuk menyelesaikan Kas Jalan BRU.';end if;
 if p_settled_on is null or p_expense_total is null or p_cash_returned is null or p_additional_paid is null or p_expense_total<0 or p_cash_returned<0 or p_additional_paid<0 then raise exception 'Tanggal dan nilai pertanggungjawaban tidak valid.';end if;
 if p_expense_total>0 and nullif(btrim(p_expense_category),'') is null then raise exception 'Pilih kategori biaya aktual.';end if;
 select a.*,t.sj_number,t.driver_name as trip_driver,t.vehicle_number as trip_vehicle,t.area_name_snapshot into v_advance
 from public.expedisi_bru_cash_advances a join public.expedisi_bru_trips t on t.id=a.trip_id where a.id=p_id for update of a;
 if not found or v_advance.status<>'OPEN' then raise exception 'Kas Jalan tidak ditemukan atau sudah diselesaikan.';end if;
 if v_advance.amount+p_additional_paid<>p_expense_total+p_cash_returned then raise exception 'Tidak seimbang. Kas diterima + tambahan harus sama dengan biaya aktual + uang kembali.';end if;
 update public.expedisi_bru_cash_advances set status='SETTLED',settled_on=p_settled_on,expense_category=nullif(btrim(p_expense_category),''),expense_total=p_expense_total,cash_returned=p_cash_returned,additional_paid=p_additional_paid,settlement_notes=nullif(btrim(p_notes),''),updated_at=now() where id=p_id;
 if p_expense_total>0 then
  insert into public.finance_expedition_bop(incurred_on,category,amount,driver,vehicle,route,reference,notes,created_by,bru_trip_id)
  values(p_settled_on,'BRU · '||btrim(p_expense_category),p_expense_total,v_advance.trip_driver,v_advance.trip_vehicle,v_advance.area_name_snapshot,'BRU-KAS-JALAN-REALISASI:'||p_id::text,
   concat('Pertanggungjawaban kas jalan SJ ',v_advance.sj_number,case when nullif(btrim(coalesce(p_notes,'')),'') is null then '' else ' · '||btrim(p_notes) end),auth.uid(),v_advance.trip_id) returning id into v_bop_id;
 end if;return p_id;
end $function$

CREATE OR REPLACE FUNCTION public.finance_void_bru_cash_advance_v1(p_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
 if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then raise exception 'Akses ditolak untuk membatalkan Kas Jalan BRU.';end if;
 update public.expedisi_bru_cash_advances set status='VOID',updated_at=now() where id=p_id and status='OPEN' returning id into v_id;
 if v_id is null then raise exception 'Kas Jalan tidak ditemukan atau sudah dipertanggungjawabkan.';end if;return true;
end $function$

revoke all on function public.finance_save_bru_cash_advance_v1(uuid,uuid,date,numeric,text,text) from public,anon;
revoke all on function public.finance_settle_bru_cash_advance_v1(uuid,date,text,numeric,numeric,numeric,text) from public,anon;
revoke all on function public.finance_void_bru_cash_advance_v1(uuid) from public,anon;
grant execute on function public.finance_save_bru_cash_advance_v1(uuid,uuid,date,numeric,text,text) to authenticated;
grant execute on function public.finance_settle_bru_cash_advance_v1(uuid,date,text,numeric,numeric,numeric,text) to authenticated;
grant execute on function public.finance_void_bru_cash_advance_v1(uuid) to authenticated;
CREATE OR REPLACE FUNCTION public.finance_cashflow_entries_v6()
 RETURNS TABLE(txn_date date, txn_type text, source text, amount numeric, barn_id uuid, contract_assignment_id uuid, detail text, reference text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  select m.incurred_on,'KELUAR','PERAWATAN KANDANG',
         m.amount,m.barn_id,m.contract_assignment_id,
         public.finance_original_note_v1(m.notes),coalesce(m.reference,'')
  from public.barn_maintenance_costs m
  union all
  select m.incurred_on,'KELUAR','PERAWATAN EXPEDISI',
         m.amount,null::uuid,null::uuid,
         public.finance_original_note_v1(m.notes),coalesce(m.reference,'')
  from public.finance_expedition_maintenance m
  union all
  select b.incurred_on,'KELUAR','GAJI ABK',
         b.amount,b.barn_id,b.contract_assignment_id,
         public.finance_original_note_v1(b.notes),coalesce(b.reference,'')
  from public.bop b
  where b.source_type='ABK_SALARY' and b.source_id is null
  union all
  select h.purchase_date,'KELUAR','BELI ASET',
         h.total_amount,h.barn_id,null::uuid,
         public.finance_original_note_v1(h.notes),coalesce(h.reference,'')
  from public.finance_asset_purchase_invoices h
  union all
  select d.purchase_date,'KELUAR','BELI ASET',
         d.total_amount,d.barn_id,null::uuid,
         coalesce(public.finance_original_note_v1(d.notes),nullif(btrim(d.description),''),nullif(btrim(d.standard_name),'')),
         coalesce(d.reference,'')
  from public.finance_direct_purchases d
  where d.purchase_type='ASSET' and d.invoice_id is null
  union all
  select h.purchase_date,'KELUAR','BELI UNTUK STOK',
         h.total_amount,null::uuid,null::uuid,
         public.finance_original_note_v1(h.notes),coalesce(h.reference,'')
  from public.finance_stock_purchase_invoices h;
end
$function$

