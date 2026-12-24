-- Expedisi BRU: PKS tariffs are rupiah per kilogram, not per trip.
alter table public.expedisi_bru_trips
  add column if not exists tariff_per_kg_snapshot numeric(14,2),
  add column if not exists billable_weight_kg_snapshot numeric(14,3);
alter table public.expedisi_bru_invoice_items
  add column if not exists tariff_per_kg_snapshot numeric(14,2),
  add column if not exists billable_weight_kg_snapshot numeric(14,3);

create or replace function public.expedisi_bru_snapshot_trip_tariff()
returns trigger language plpgsql set search_path=''
as $$
declare a public.expedisi_bru_areas%rowtype; v_weight numeric(14,3);
begin
 select * into a from public.expedisi_bru_areas where id=new.last_area_id and active=true;
 if not found then raise exception 'Area terakhir tidak aktif atau tidak ditemukan.'; end if;
 if new.quantity is null or new.quantity<=0 then
   raise exception 'Tonase wajib diisi dalam satuan ton.';
 end if;
 if a.tariff_amount is null or a.tariff_amount<=0 then
   raise exception 'Tarif per kg area ini belum diisi di Master Data.';
 end if;
 v_weight:=greatest(new.quantity*1000,8000);
 new.area_name_snapshot:=a.area_name;
 new.tariff_code_snapshot:=a.tariff_code;
 new.tariff_per_kg_snapshot:=a.tariff_amount;
 new.billable_weight_kg_snapshot:=v_weight;
 new.tariff_amount_snapshot:=round(a.tariff_amount*v_weight,2);
 new.updated_at:=now();
 return new;
end; $$;

drop trigger if exists expedisi_bru_trip_tariff_snapshot on public.expedisi_bru_trips;
create trigger expedisi_bru_trip_tariff_snapshot
before insert or update of last_area_id,quantity on public.expedisi_bru_trips
for each row execute function public.expedisi_bru_snapshot_trip_tariff();

create or replace function public.expedisi_bru_create_invoice_v1(
 p_invoice_date date,p_due_date date,p_trip_ids uuid[],p_notes text default null
)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare v_role text; v_invoice_id uuid; v_count integer; v_total numeric(14,2);
begin
 select p.role::text into v_role from public.profiles p
 where p.user_id=(select auth.uid()) and p.active=true;
 if coalesce(v_role,'') not in ('ADMIN','KEUANGAN') then
   raise exception 'Hanya Admin atau Keuangan yang dapat membuat INV Expedisi BRU.';
 end if;
 if p_invoice_date is null or coalesce(cardinality(p_trip_ids),0)=0 then
   raise exception 'Tanggal INV dan minimal satu pengiriman wajib diisi.';
 end if;
 if (select count(distinct x) from unnest(p_trip_ids) x)<>cardinality(p_trip_ids) then
   raise exception 'Pengiriman yang sama dipilih lebih dari satu kali.';
 end if;
 select count(*),coalesce(sum(t.tariff_amount_snapshot),0)
 into v_count,v_total
 from public.expedisi_bru_trips t
 where t.id=any(p_trip_ids) and t.status='BELUM_INV'
   and t.tariff_amount_snapshot is not null
   and t.tariff_per_kg_snapshot is not null
   and t.billable_weight_kg_snapshot is not null
   and not exists(select 1 from public.expedisi_bru_invoice_items i where i.trip_id=t.id);
 if v_count<>cardinality(p_trip_ids) then
   raise exception 'Ada pengiriman yang sudah memiliki INV atau data tarif/tonase belum lengkap.';
 end if;
 insert into public.expedisi_bru_invoices(invoice_date,due_date,total_amount,status,notes)
 values(p_invoice_date,p_due_date,v_total,'TERBIT',null) returning id into v_invoice_id;
 insert into public.expedisi_bru_invoice_items(
   invoice_id,trip_id,area_name_snapshot,tariff_code_snapshot,
   tariff_per_kg_snapshot,billable_weight_kg_snapshot,tariff_amount_snapshot,amount
 )
 select v_invoice_id,t.id,t.area_name_snapshot,t.tariff_code_snapshot,
   t.tariff_per_kg_snapshot,t.billable_weight_kg_snapshot,t.tariff_amount_snapshot,t.tariff_amount_snapshot
 from public.expedisi_bru_trips t where t.id=any(p_trip_ids);
 update public.expedisi_bru_trips set status='SUDAH_INV' where id=any(p_trip_ids);
 return v_invoice_id;
end; $$;

comment on column public.expedisi_bru_areas.tariff_amount is 'Tarif PKS dalam rupiah per kilogram (Rp/kg).';
comment on column public.expedisi_bru_trips.quantity is 'Tonase aktual pengiriman dalam ton.';
comment on column public.expedisi_bru_trips.tariff_amount_snapshot is 'Total tagihan pengiriman: tarif Rp/kg x berat tagih kg.';
comment on column public.expedisi_bru_trips.billable_weight_kg_snapshot is 'Berat tagih kg; minimum 8.000 kg sesuai PKS.';
