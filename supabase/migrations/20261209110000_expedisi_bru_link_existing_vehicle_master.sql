alter table public.expedisi_bru_trips
  add column if not exists vehicle_id uuid null
  references public.expedition_vehicles(id) on delete set null;

create index if not exists expedisi_bru_trips_vehicle_id_idx
  on public.expedisi_bru_trips(vehicle_id);

comment on column public.expedisi_bru_trips.vehicle_id is
  'Relasi ke master kendaraan Expedisi yang sudah ada; vehicle_number tetap disimpan sebagai snapshot nomor polisi saat pengiriman.';
