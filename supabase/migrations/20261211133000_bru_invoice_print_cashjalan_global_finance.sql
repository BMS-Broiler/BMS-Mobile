-- BRU invoice print snapshots, BRU road cash expenses, and global finance consistency.
alter table public.expedisi_bru_trips
  add column if not exists base_tariff_per_kg_snapshot numeric;

alter table public.expedisi_bru_invoice_items
  add column if not exists base_tariff_per_kg_snapshot numeric;

update public.expedisi_bru_trips t
set base_tariff_per_kg_snapshot = a.tariff_amount
from public.expedisi_bru_areas a
where a.id = t.last_area_id
  and t.base_tariff_per_kg_snapshot is null;

update public.expedisi_bru_invoice_items i
set base_tariff_per_kg_snapshot = t.base_tariff_per_kg_snapshot
from public.expedisi_bru_trips t
where t.id = i.trip_id
  and i.base_tariff_per_kg_snapshot is null;

create or replace function public.finance_save_bru_invoice_v1(
  p_invoice_id uuid,
  p_invoice_number text,
  p_invoice_date date,
  p_due_date date,
  p_trip_ids uuid[],
  p_notes text
) returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_invoice_id uuid;
  v_old_trip_ids uuid[];
  v_count integer;
  v_total numeric;
begin
  if private.my_bms_role() not in ('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then
    raise exception 'Akses ditolak untuk mengelola INV BRU.';
  end if;
  if nullif(btrim(p_invoice_number),'') is null or p_invoice_date is null then
    raise exception 'Nomor dan tanggal INV wajib diisi.';
  end if;
  if coalesce(cardinality(p_trip_ids),0)=0 then
    raise exception 'Pilih minimal satu Surat Jalan BRU.';
  end if;
  if cardinality(p_trip_ids) <> (select count(distinct x) from unnest(p_trip_ids) x) then
    raise exception 'Ada Surat Jalan yang dipilih lebih dari satu kali.';
  end if;

  if p_invoice_id is not null then
    select i.id into v_invoice_id
    from public.expedisi_bru_invoices i
    where i.id=p_invoice_id
    for update;
    if v_invoice_id is null then raise exception 'INV BRU tidak ditemukan.'; end if;
    if exists(select 1 from public.expedisi_bru_payments p where p.invoice_id=v_invoice_id) then
      raise exception 'INV yang sudah memiliki pembayaran tidak dapat diedit. Koreksi pembayaran terlebih dahulu.';
    end if;
    select coalesce(array_agg(ii.trip_id),array[]::uuid[]) into v_old_trip_ids
    from public.expedisi_bru_invoice_items ii where ii.invoice_id=v_invoice_id;
    update public.expedisi_bru_trips set status='BELUM_INV',updated_at=now()
    where id=any(v_old_trip_ids);
    delete from public.expedisi_bru_invoice_items where invoice_id=v_invoice_id;
    update public.expedisi_bru_invoices
      set invoice_number=btrim(p_invoice_number),invoice_date=p_invoice_date,
          due_date=p_due_date,notes=nullif(btrim(p_notes),''),status='TERBIT'
    where id=v_invoice_id;
  else
    insert into public.expedisi_bru_invoices(invoice_number,invoice_date,due_date,total_amount,status,notes)
    values(btrim(p_invoice_number),p_invoice_date,p_due_date,0,'TERBIT',nullif(btrim(p_notes),''))
    returning id into v_invoice_id;
    v_old_trip_ids:=array[]::uuid[];
  end if;

  select count(distinct t.id),coalesce(sum(t.tariff_amount_snapshot),0)
    into v_count,v_total
  from public.expedisi_bru_trips t
  where t.id=any(p_trip_ids) and coalesce(t.status,'')<>'BATAL';
  if v_count <> cardinality(p_trip_ids) then
    raise exception 'Ada SJ tidak ditemukan atau berstatus BATAL.';
  end if;
  if exists(
    select 1 from public.expedisi_bru_invoice_items ii
    where ii.trip_id=any(p_trip_ids) and ii.invoice_id<>v_invoice_id
  ) then
    raise exception 'Ada SJ yang sudah masuk INV lain.';
  end if;

  insert into public.expedisi_bru_invoice_items(
    invoice_id,trip_id,area_name_snapshot,tariff_code_snapshot,
    tariff_amount_snapshot,amount,tariff_per_kg_snapshot,
    billable_weight_kg_snapshot,base_tariff_per_kg_snapshot
  )
  select v_invoice_id,t.id,t.area_name_snapshot,t.tariff_code_snapshot,
         t.tariff_amount_snapshot,t.tariff_amount_snapshot,
         t.tariff_per_kg_snapshot,t.billable_weight_kg_snapshot,
         t.base_tariff_per_kg_snapshot
  from public.expedisi_bru_trips t
  where t.id=any(p_trip_ids);

  update public.expedisi_bru_trips set status='SUDAH_INV',updated_at=now()
  where id=any(p_trip_ids);
  update public.expedisi_bru_invoices set total_amount=v_total where id=v_invoice_id;
  return v_invoice_id;
end
$function$;

create or replace function public.finance_save_bru_kas_jalan_v1(
  p_id uuid,
  p_incurred_on date,
  p_category text,
  p_amount numeric,
  p_driver text default null,
  p_vehicle text default null,
  p_route text default null,
  p_reference text default null,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_id uuid;
  v_reference text;
begin
  if private.my_bms_role() not in ('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then
    raise exception 'Akses ditolak untuk mencatat Kas Jalan BRU.';
  end if;
  if p_incurred_on is null or nullif(btrim(p_category),'') is null or p_amount is null or p_amount <= 0 then
    raise exception 'Tanggal, jenis biaya, dan nominal Kas Jalan wajib diisi dengan benar.';
  end if;

  if p_id is null then
    v_reference := 'BRU-KAS-JALAN:' || coalesce(nullif(btrim(p_reference),''),gen_random_uuid()::text);
    insert into public.finance_expedition_bop(
      incurred_on,category,amount,driver,vehicle,route,reference,notes
    ) values (
      p_incurred_on,'BRU · ' || btrim(p_category),p_amount,
      nullif(btrim(p_driver),''),nullif(btrim(p_vehicle),''),nullif(btrim(p_route),''),
      v_reference,nullif(btrim(p_notes),'')
    ) returning id into v_id;
  else
    update public.finance_expedition_bop
    set incurred_on=p_incurred_on,
        category='BRU · ' || btrim(p_category),
        amount=p_amount,
        driver=nullif(btrim(p_driver),''),
        vehicle=nullif(btrim(p_vehicle),''),
        route=nullif(btrim(p_route),''),
        reference='BRU-KAS-JALAN:' || coalesce(nullif(btrim(p_reference),''),split_part(reference,':',2)),
        notes=nullif(btrim(p_notes),'')
    where id=p_id and reference like 'BRU-KAS-JALAN:%'
    returning id into v_id;
    if v_id is null then raise exception 'Data Kas Jalan BRU tidak ditemukan atau bukan milik BRU.'; end if;
  end if;
  return v_id;
end
$function$;

create or replace function public.finance_delete_bru_kas_jalan_v1(p_id uuid)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_id uuid;
begin
  if private.my_bms_role() not in ('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then
    raise exception 'Akses ditolak untuk menghapus Kas Jalan BRU.';
  end if;
  delete from public.finance_expedition_bop
  where id=p_id and reference like 'BRU-KAS-JALAN:%'
  returning id into v_id;
  if v_id is null then raise exception 'Data Kas Jalan BRU tidak ditemukan.'; end if;
  return true;
end
$function$;

-- Keep the company-level finance RPC aligned with the BRU-aware expedition P&L.
create or replace function public.finance_company_profit_loss_v2()
returns table(
  kandang_operational_profit numeric,
  maintenance_long_term numeric,
  kandang_net_profit numeric,
  expedition_revenue numeric,
  expedition_bop numeric,
  expedition_profit_loss numeric,
  bop_umum numeric,
  company_profit_loss numeric
)
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not exists (
    select 1 from public.profiles p
    where p.user_id=auth.uid() and p.active
      and p.role in ('ADMIN','KEUANGAN','OWNER')
  ) then
    raise exception 'Akses ditolak.';
  end if;

  return query
  with eligible as (
    select c.*
    from public.finance_cycle_profit_loss_v2() c
    join public.logistics_contract_assignments a
      on a.id=c.contract_assignment_id
    where not c.active
      and (
        (
          a.cycle_type='MANDIRI'
          and exists (
            select 1 from public.production_mandiri_final mf
            where mf.contract_assignment_id=c.contract_assignment_id
              and mf.harvest_value is not null
              and mf.sapronak_cost is not null
          )
        )
        or
        (
          a.cycle_type<>'MANDIRI'
          and exists (
            select 1 from public.rhpp_real rr
            where rr.contract_assignment_id=c.contract_assignment_id
          )
        )
      )
  ),
  k as (
    select
      coalesce(sum(laba_operasional_produksi),0)::numeric operational,
      coalesce(sum(perawatan_jangka_panjang),0)::numeric maintenance,
      coalesce(sum(laba_bersih_akhir),0)::numeric net
    from eligible
  ),
  e as (
    select
      expedition_revenue,
      (operational_bop+maintenance_bop)::numeric expedition_bop,
      net_profit::numeric expedition_profit_loss
    from public.finance_expedition_profit_loss_v2()
  ),
  u as (
    select coalesce(sum(amount),0)::numeric amount
    from public.bop_outside
  )
  select
    k.operational,k.maintenance,k.net,
    e.expedition_revenue,e.expedition_bop,e.expedition_profit_loss,
    u.amount,
    k.net+e.expedition_profit_loss-u.amount
  from k,e,u;
end
$function$;
