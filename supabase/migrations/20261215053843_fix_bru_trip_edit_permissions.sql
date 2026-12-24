-- Restore operational edit permissions for unbilled BRU Surat Jalan.
-- The existing RLS policy "expedisi bru trip operational write" continues to
-- restrict writes to active ADMIN and LOGISTIK users. Finance keeps its
-- separate status-only permission.
grant update (
  trip_date,
  sj_number,
  driver_name,
  vehicle_number,
  cargo_name,
  quantity,
  last_area_id,
  area_name_snapshot,
  tariff_code_snapshot,
  tariff_amount_snapshot,
  notes,
  updated_at,
  vehicle_id,
  tariff_per_kg_snapshot,
  billable_weight_kg_snapshot,
  destination_names_snapshot,
  base_tariff_per_kg_snapshot
) on table public.expedisi_bru_trips to authenticated;
