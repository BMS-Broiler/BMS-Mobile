-- Owner-approved Bounty kg tariff, effective 21 December 2026.
-- Stored trip fares remain unchanged except the two explicitly approved unbilled trips.
ALTER TABLE public.expedition_routes
 ADD COLUMN tariff_per_kg numeric,
 ADD COLUMN tariff_per_kg_from date,
 ADD CONSTRAINT expedition_route_kg_tariff_valid CHECK ((tariff_per_kg IS NULL AND tariff_per_kg_from IS NULL) OR (tariff_per_kg IS NOT NULL AND tariff_per_kg > 0 AND tariff_per_kg_from IS NOT NULL));
ALTER TABLE public.finance_expedition_trips
 ADD COLUMN tariff_per_kg_snapshot numeric,
 ADD COLUMN billable_weight_kg_snapshot numeric,
 ADD CONSTRAINT expedition_trip_kg_snapshot_valid CHECK ((tariff_per_kg_snapshot IS NULL AND billable_weight_kg_snapshot IS NULL) OR (tariff_per_kg_snapshot IS NOT NULL AND tariff_per_kg_snapshot > 0 AND billable_weight_kg_snapshot IS NOT NULL AND billable_weight_kg_snapshot > 0 AND trip_price=round(tariff_per_kg_snapshot*billable_weight_kg_snapshot)));

CREATE FUNCTION private.bounty_billable_weight_kg(p_lines jsonb)
RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE v_line jsonb; v_qty numeric; v_unit text; v_total numeric:=0;
BEGIN
 IF p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' OR jsonb_array_length(p_lines)=0 THEN RAISE EXCEPTION 'Minimal satu muatan wajib.'; END IF;
 FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
   v_qty:=nullif(v_line->>'qty','')::numeric;
   v_unit:=lower(trim(coalesce(v_line->>'unit','')));
   IF v_qty IS NULL OR v_qty<=0 OR v_qty::text IN ('NaN','Infinity','-Infinity') OR v_unit NOT IN ('kg','zak') THEN RAISE EXCEPTION 'Tarif per kg memerlukan Qty positif dalam kg atau zak (50 kg).'; END IF;
   v_total:=v_total+v_qty*CASE WHEN v_unit='zak' THEN 50 ELSE 1 END;
 END LOOP;
 RETURN v_total;
END $$;
REVOKE ALL ON FUNCTION private.bounty_billable_weight_kg(jsonb) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.finance_correct_expedition_trip_v1(p_trip_id uuid, p_trip_date date, p_mts_sj text, p_rr text, p_driver text, p_vehicle text, p_zone text, p_trip_price numeric, p_additional numeric DEFAULT 0, p_deduction numeric DEFAULT 0, p_notes text DEFAULT NULL::text, p_destinations jsonb DEFAULT '[]'::jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_line jsonb;
  v_no integer:=0;
  v_destination_id uuid;
  v_destination_name text;
  v_cargo text;
  v_qty numeric;
  v_unit text;
  v_total_qty numeric:=0;
  v_first_destination text;
  v_legacy_cargo text;
  v_invoice_id uuid;
  v_other_total numeric;
  v_paid numeric;
  v_new_total numeric;
  v_rate numeric;
  v_weight numeric;
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid() and p.active and p.role in ('ADMIN','LOGISTIK'))
  then raise exception 'Akses ditolak.'; end if;
  select tariff_per_kg_snapshot into v_rate from public.finance_expedition_trips where id=p_trip_id for update;
  if not found then raise exception 'Trip tidak ditemukan.'; end if;
  if p_trip_date is null then raise exception 'Tanggal trip wajib.'; end if;
  if nullif(trim(p_driver),'') is null or nullif(trim(p_vehicle),'') is null or nullif(trim(p_zone),'') is null then raise exception 'Sopir, kendaraan, dan rute wajib.'; end if;
  if p_trip_price is null or p_trip_price<0 or coalesce(p_additional,0)<0 or coalesce(p_deduction,0)<0 then raise exception 'Nilai trip tidak valid.'; end if;
  if p_destinations is null or jsonb_typeof(p_destinations)<>'array' or jsonb_array_length(p_destinations)=0 then raise exception 'Minimal satu tujuan wajib.'; end if;

  for v_line in select value from jsonb_array_elements(p_destinations) loop
    v_no:=v_no+1;
    v_destination_id:=nullif(v_line->>'destination_id','')::uuid;
    v_destination_name:=nullif(trim(v_line->>'destination_name'),'');
    v_cargo:=nullif(trim(v_line->>'cargo'),'');
    v_qty:=nullif(v_line->>'qty','')::numeric;
    v_unit:=nullif(trim(v_line->>'unit'),'');
    if v_destination_name is null then raise exception 'Tujuan baris % wajib.',v_no; end if;
    if v_qty is not null and v_qty<0 then raise exception 'Qty baris % tidak valid.',v_no; end if;
    if v_no=1 then v_first_destination:=v_destination_name; end if;
    v_total_qty:=v_total_qty+coalesce(v_qty,0);
    v_legacy_cargo:=concat_ws(' • ',v_legacy_cargo,
      trim(concat(coalesce(v_destination_name,''),' - ',coalesce(v_cargo,''),
        case when v_qty is not null then ' '||trim(to_char(v_qty,'FM999999990.##')) else '' end,
        case when v_unit is not null then ' '||v_unit else '' end)));
  end loop;

  if v_rate is not null then
    v_weight:=private.bounty_billable_weight_kg(p_destinations);
    p_trip_price:=round(v_rate*v_weight);
  end if;
  v_new_total:=p_trip_price+coalesce(p_additional,0)-coalesce(p_deduction,0);
  select ii.invoice_id into v_invoice_id from public.finance_expedition_invoice_items ii where ii.trip_id=p_trip_id limit 1;
  if v_invoice_id is not null then
    select coalesce(sum(t.trip_price+t.additional-t.deduction),0)
      into v_other_total
    from public.finance_expedition_invoice_items ii
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where ii.invoice_id=v_invoice_id and ii.trip_id<>p_trip_id;
    select coalesce(sum(p.amount),0) into v_paid from public.finance_expedition_payments p where p.invoice_id=v_invoice_id;
    if v_other_total+v_new_total < v_paid-0.0001 then
      raise exception 'Koreksi trip membuat total invoice lebih kecil dari pembayaran yang sudah diterima Rp %.',v_paid;
    end if;
  end if;

  update public.finance_expedition_trips
  set trip_date=p_trip_date,mts_sj=nullif(trim(p_mts_sj),''),rr=nullif(trim(p_rr),''),
      driver=trim(p_driver),vehicle=trim(p_vehicle),zone=trim(p_zone),
      destination=v_first_destination,cargo=v_legacy_cargo,total_qty=v_total_qty,
      trip_price=p_trip_price,billable_weight_kg_snapshot=v_weight,additional=coalesce(p_additional,0),deduction=coalesce(p_deduction,0),
      notes=nullif(trim(coalesce(p_notes,'')),'')
  where id=p_trip_id;

  delete from public.finance_expedition_trip_destinations where trip_id=p_trip_id;
  v_no:=0;
  for v_line in select value from jsonb_array_elements(p_destinations) loop
    v_no:=v_no+1;
    insert into public.finance_expedition_trip_destinations(
      trip_id,line_no,destination_id,destination_name,cargo,qty,unit,notes,mts_sj,rr,created_by
    ) values(
      p_trip_id,v_no,nullif(v_line->>'destination_id','')::uuid,trim(v_line->>'destination_name'),
      nullif(trim(v_line->>'cargo'),''),nullif(v_line->>'qty','')::numeric,
      nullif(trim(v_line->>'unit'),''),nullif(trim(v_line->>'notes'),''),nullif(trim(v_line->>'mts_sj'),''),nullif(trim(v_line->>'rr'),''),auth.uid()
    );
  end loop;
  return true;
end $function$
;

CREATE OR REPLACE FUNCTION public.finance_save_expedition_trip_atomic(p_trip_date date, p_mts_sj text, p_rr text, p_driver text, p_vehicle text, p_zone text, p_trip_price numeric, p_additional numeric DEFAULT 0, p_deduction numeric DEFAULT 0, p_notes text DEFAULT NULL::text, p_destinations jsonb DEFAULT '[]'::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_trip_id uuid;
  v_line jsonb;
  v_no integer := 0;
  v_destination_id uuid;
  v_destination_name text;
  v_cargo text;
  v_qty numeric;
  v_unit text;
  v_total_qty numeric := 0;
  v_first_destination text;
  v_legacy_cargo text;
  v_rate numeric;
  v_weight numeric;
begin
  if not exists (
    select 1
    from public.profiles p
    where p.user_id=auth.uid()
      and p.active
      and p.role in ('ADMIN','LOGISTIK')
  ) then
    raise exception 'Akses ditolak.';
  end if;

  if p_trip_date is null then raise exception 'Tanggal trip wajib diisi.'; end if;
  if nullif(trim(p_driver),'') is null then raise exception 'Sopir wajib diisi.'; end if;
  if nullif(trim(p_vehicle),'') is null then raise exception 'Kendaraan wajib diisi.'; end if;
  if nullif(trim(p_zone),'') is null then raise exception 'Zona / rute wajib diisi.'; end if;
  if p_trip_price is null or p_trip_price < 0 then raise exception 'Harga trip tidak valid.'; end if;
  if coalesce(p_additional,0) < 0 or coalesce(p_deduction,0) < 0 then
    raise exception 'Tambahan / potongan tidak valid.';
  end if;
  if p_destinations is null or jsonb_typeof(p_destinations) <> 'array' or jsonb_array_length(p_destinations)=0 then
    raise exception 'Minimal satu tujuan wajib diisi.';
  end if;

  for v_line in select value from jsonb_array_elements(p_destinations)
  loop
    v_no := v_no + 1;
    v_destination_id := nullif(v_line->>'destination_id','')::uuid;
    v_destination_name := nullif(trim(v_line->>'destination_name'),'');
    v_cargo := nullif(trim(v_line->>'cargo'),'');
    v_qty := nullif(v_line->>'qty','')::numeric;
    v_unit := nullif(trim(v_line->>'unit'),'');

    if v_destination_name is null then
      raise exception 'Tujuan pada baris % wajib diisi.', v_no;
    end if;
    if v_qty is not null and v_qty < 0 then
      raise exception 'Qty pada baris % tidak valid.', v_no;
    end if;

    if v_no=1 then v_first_destination:=v_destination_name; end if;
    v_total_qty:=v_total_qty+coalesce(v_qty,0);
    v_legacy_cargo:=concat_ws(' • ',v_legacy_cargo,
      trim(concat(coalesce(v_destination_name,''),' - ',coalesce(v_cargo,''),
        case when v_qty is not null then ' '||trim(to_char(v_qty,'FM999999990.##')) else '' end,
        case when v_unit is not null then ' '||v_unit else '' end
      ))
    );
  end loop;

  select tariff_per_kg into v_rate from public.expedition_routes where route_name=trim(p_zone) and active and p_trip_date>=tariff_per_kg_from;
  if v_rate is not null then
    v_weight:=private.bounty_billable_weight_kg(p_destinations);
    p_trip_price:=round(v_rate*v_weight);
  end if;
  insert into public.finance_expedition_trips(
    trip_date,mts_sj,rr,driver,vehicle,zone,destination,cargo,total_qty,
    trip_price,additional,deduction,reference,notes,created_by,tariff_per_kg_snapshot,billable_weight_kg_snapshot
  )
  values(
    p_trip_date,nullif(trim(p_mts_sj),''),nullif(trim(p_rr),''),trim(p_driver),
    trim(p_vehicle),trim(p_zone),v_first_destination,v_legacy_cargo,v_total_qty,
    p_trip_price,coalesce(p_additional,0),coalesce(p_deduction,0),null,
    nullif(trim(p_notes),''),auth.uid(),v_rate,v_weight
  )
  returning id into v_trip_id;

  v_no:=0;
  for v_line in select value from jsonb_array_elements(p_destinations)
  loop
    v_no:=v_no+1;
    insert into public.finance_expedition_trip_destinations(
      trip_id,line_no,destination_id,destination_name,cargo,qty,unit,notes,mts_sj,rr,created_by
    )
    values(
      v_trip_id,v_no,
      nullif(v_line->>'destination_id','')::uuid,
      trim(v_line->>'destination_name'),
      nullif(trim(v_line->>'cargo'),''),
      nullif(v_line->>'qty','')::numeric,
      nullif(trim(v_line->>'unit'),''),
      nullif(trim(v_line->>'notes'),''),nullif(trim(v_line->>'mts_sj'),''),nullif(trim(v_line->>'rr'),''),auth.uid()
    );
  end loop;

  return v_trip_id;
end
$function$
;

CREATE OR REPLACE FUNCTION public.logistics_complete_expedition_sj_v1(p_trip_id uuid, p_mts_sj text, p_rr text DEFAULT NULL::text, p_trip_price numeric DEFAULT 0, p_additional numeric DEFAULT 0, p_deduction numeric DEFAULT 0, p_notes text DEFAULT NULL::text, p_destinations jsonb DEFAULT '[]'::jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare v_trip public.finance_expedition_trips%rowtype; v_line jsonb; v_no int:=0;
 v_dest text; v_cargo text; v_qty numeric; v_unit text; v_total numeric:=0; v_first text; v_legacy text; v_rate numeric; v_weight numeric;
begin
 if not exists(select 1 from public.profiles where user_id=auth.uid() and active and role in ('ADMIN','LOGISTIK'))
 then raise exception 'Akses ditolak.'; end if;
 select * into v_trip from public.finance_expedition_trips where id=p_trip_id for update;
 if not found then raise exception 'Trip tidak ditemukan.'; end if;
 if v_trip.reference<>'KAS_JALAN_PENDING_SJ' then raise exception 'Trip ini bukan antrean Surat Jalan dari Keuangan.'; end if;
 if nullif(trim(p_mts_sj),'') is null then raise exception 'Nomor Surat Jalan/MTS wajib.'; end if;
 if p_trip_price is null or p_trip_price<0 or coalesce(p_additional,0)<0 or coalesce(p_deduction,0)<0 then raise exception 'Nilai trip tidak valid.'; end if;
 if p_destinations is null or jsonb_typeof(p_destinations)<>'array' or jsonb_array_length(p_destinations)=0 then raise exception 'Minimal satu tujuan wajib.'; end if;
 for v_line in select value from jsonb_array_elements(p_destinations) loop
  v_no:=v_no+1; v_dest:=nullif(trim(v_line->>'destination_name'),''); v_cargo:=nullif(trim(v_line->>'cargo'),'');
  v_qty:=nullif(v_line->>'qty','')::numeric; v_unit:=nullif(trim(v_line->>'unit'),'');
  if v_dest is null then raise exception 'Tujuan baris % wajib.',v_no; end if;
  if v_cargo is null then raise exception 'Muatan baris % wajib.',v_no; end if;
  if v_qty is not null and v_qty<0 then raise exception 'Qty baris % tidak valid.',v_no; end if;
  if v_no=1 then v_first:=v_dest; end if; v_total:=v_total+coalesce(v_qty,0);
  v_legacy:=concat_ws(' • ',v_legacy,trim(concat(v_dest,' - ',v_cargo,case when v_qty is not null then ' '||trim(to_char(v_qty,'FM999999990.##')) else '' end,case when v_unit is not null then ' '||v_unit else '' end)));
 end loop;
 select tariff_per_kg into v_rate from public.expedition_routes where route_name=v_trip.zone and v_trip.trip_date>=tariff_per_kg_from;
 if v_rate is not null then
  v_weight:=private.bounty_billable_weight_kg(p_destinations);
  p_trip_price:=round(v_rate*v_weight);
 end if;
 update public.finance_expedition_trips set mts_sj=trim(p_mts_sj),rr=nullif(trim(coalesce(p_rr,'')),''),
  destination=v_first,cargo=v_legacy,total_qty=v_total,trip_price=p_trip_price,tariff_per_kg_snapshot=v_rate,billable_weight_kg_snapshot=v_weight,
  additional=coalesce(p_additional,0),deduction=coalesce(p_deduction,0),
  reference='KAS_JALAN_SJ_COMPLETE',notes=nullif(trim(coalesce(p_notes,v_trip.notes,'')),'')
 where id=p_trip_id;
 delete from public.finance_expedition_trip_destinations where trip_id=p_trip_id;
 v_no:=0;
 for v_line in select value from jsonb_array_elements(p_destinations) loop
  v_no:=v_no+1;
  insert into public.finance_expedition_trip_destinations(trip_id,line_no,destination_id,destination_name,cargo,qty,unit,notes,mts_sj,rr,created_by)
  values(p_trip_id,v_no,nullif(v_line->>'destination_id','')::uuid,trim(v_line->>'destination_name'),
   nullif(trim(v_line->>'cargo'),''),nullif(v_line->>'qty','')::numeric,nullif(trim(v_line->>'unit'),''),
   nullif(trim(v_line->>'notes'),''),nullif(trim(v_line->>'mts_sj'),''),nullif(trim(v_line->>'rr'),''),auth.uid());
 end loop;
 insert into public.audit_events(actor,action,table_name,record_id,old_data,new_data)
 values(auth.uid(),'COMPLETE_SURAT_JALAN','finance_expedition_trips',p_trip_id::text,
  jsonb_build_object('reference',v_trip.reference,'mts_sj',v_trip.mts_sj),
  jsonb_build_object('reference','KAS_JALAN_SJ_COMPLETE','mts_sj',trim(p_mts_sj)));
 return true;
end $function$
;

DO $$
DECLARE v_count integer; v_trip record; v_weight numeric;
BEGIN
 UPDATE public.expedition_routes SET tariff_per_kg=158,tariff_per_kg_from=DATE '2026-12-21'
 WHERE code IN ('RTE-001','RTE-002');
 GET DIAGNOSTICS v_count=ROW_COUNT;
 IF v_count<>2 THEN RAISE EXCEPTION 'Expected two Bounty routes'; END IF;
 v_count:=0;
 FOR v_trip IN SELECT t.id,t.mts_sj,t.trip_price FROM public.finance_expedition_trips t
 WHERE t.trip_date=DATE '2026-12-19' AND t.zone='Indramayu-Majalengka'
 AND ((t.mts_sj='121133' AND t.driver='Arip Indirwan') OR (t.mts_sj='121134' AND t.driver='Nanang'))
 AND t.trip_price=1300000 AND t.tariff_per_kg_snapshot IS NULL
 AND NOT EXISTS (SELECT 1 FROM public.finance_expedition_invoice_items i WHERE i.trip_id=t.id)
 FOR UPDATE LOOP
   SELECT private.bounty_billable_weight_kg(jsonb_agg(jsonb_build_object('qty',d.qty,'unit',d.unit))) INTO v_weight
   FROM public.finance_expedition_trip_destinations d WHERE d.trip_id=v_trip.id;
   IF v_weight<>8000 THEN RAISE EXCEPTION 'Unexpected weight for %',v_trip.mts_sj; END IF;
   UPDATE public.finance_expedition_trips SET trip_price=round(158*v_weight),tariff_per_kg_snapshot=158,billable_weight_kg_snapshot=v_weight WHERE id=v_trip.id;
   v_count:=v_count+1;
 END LOOP;
 IF v_count<>2 THEN RAISE EXCEPTION 'Expected exactly two approved unbilled trips'; END IF;
END $$;

