alter table public.expedisi_bru_trips
  add column if not exists destination_names_snapshot text not null default '';
