create or replace function public.expedisi_bru_snapshot_trip_tariff()
returns trigger
language plpgsql
set search_path to ''
as $function$
declare
  a public.expedisi_bru_areas%rowtype;
  v_actual_weight numeric(14,3);
  v_effective_rate numeric(14,3);
begin
  select * into a
  from public.expedisi_bru_areas
  where id = new.last_area_id and active = true;
  if not found then raise exception 'Area terakhir tidak aktif atau tidak ditemukan.'; end if;
  if new.quantity is null or new.quantity <= 0 then raise exception 'Tonase wajib diisi dalam satuan ton.'; end if;
  if a.tariff_amount is null or a.tariff_amount <= 0 then raise exception 'Tarif per kg area ini belum diisi di Master Data.'; end if;

  v_actual_weight := round(new.quantity * 1000);
  v_effective_rate := case
    when v_actual_weight < 8000 then floor(a.tariff_amount * 8000 / v_actual_weight)
    else a.tariff_amount
  end;

  new.area_name_snapshot := a.area_name;
  new.tariff_code_snapshot := a.tariff_code;
  new.tariff_per_kg_snapshot := v_effective_rate;
  new.billable_weight_kg_snapshot := v_actual_weight;
  new.tariff_amount_snapshot := round(v_actual_weight * v_effective_rate, 2);
  new.updated_at := now();
  return new;
end;
$function$;

comment on column public.expedisi_bru_trips.billable_weight_kg_snapshot is
'Berat muatan aktual (kg), mengikuti tampilan BMS Express; tarif efektif disesuaikan untuk minimum PKS 8.000 kg.';
