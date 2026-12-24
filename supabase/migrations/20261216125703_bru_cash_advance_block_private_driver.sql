-- Nanang uses a private vehicle: BRU must not issue company cash advances to him.
create or replace function public.enforce_bru_cash_advance_personal_vehicle()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
begin
  if lower(btrim(coalesce(new.driver,'')))='nanang'
    or exists(
      select 1 from public.expedisi_bru_trips t
      where t.id=new.trip_id and lower(btrim(coalesce(t.driver_name,'')))='nanang'
    ) then
    raise exception 'Kas Jalan BRU tidak boleh diberikan kepada Nanang karena menggunakan kendaraan pribadi.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_bru_cash_advance_personal_vehicle on public.expedisi_bru_cash_advances;
create trigger trg_bru_cash_advance_personal_vehicle
before insert or update of trip_id,driver on public.expedisi_bru_cash_advances
for each row execute function public.enforce_bru_cash_advance_personal_vehicle();
revoke all on function public.enforce_bru_cash_advance_personal_vehicle() from public,anon,authenticated;

create or replace function public.finance_save_bru_cash_advance_v1(
  p_id uuid,p_trip_id uuid,p_issued_on date,p_amount numeric,
  p_reference text default null,p_notes text default null
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_id uuid;v_trip record;
begin
  if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then
    raise exception 'Akses ditolak untuk mengelola Kas Jalan BRU.';
  end if;
  if p_trip_id is null or p_issued_on is null or p_amount is null or p_amount<=0 then
    raise exception 'Surat Jalan, tanggal, dan nominal kas jalan wajib diisi dengan benar.';
  end if;
  select t.id,t.sj_number,t.driver_name,t.vehicle_number,t.area_name_snapshot
  into v_trip from public.expedisi_bru_trips t
  where t.id=p_trip_id and coalesce(t.status,'')<>'BATAL' for share;
  if not found then raise exception 'Surat Jalan BRU tidak ditemukan atau berstatus BATAL.'; end if;
  if lower(btrim(coalesce(v_trip.driver_name,'')))='nanang' then
    raise exception 'Kas Jalan BRU tidak boleh diberikan kepada Nanang karena menggunakan kendaraan pribadi.';
  end if;
  if p_id is null then
    insert into public.expedisi_bru_cash_advances(
      trip_id,issued_on,amount,driver,vehicle,route,reference,notes,status,created_by
    ) values(
      p_trip_id,p_issued_on,p_amount,v_trip.driver_name,v_trip.vehicle_number,v_trip.area_name_snapshot,
      nullif(btrim(p_reference),''),nullif(btrim(p_notes),''),'OPEN',auth.uid()
    ) returning id into v_id;
  else
    update public.expedisi_bru_cash_advances set
      trip_id=p_trip_id,issued_on=p_issued_on,amount=p_amount,driver=v_trip.driver_name,
      vehicle=v_trip.vehicle_number,route=v_trip.area_name_snapshot,
      reference=nullif(btrim(p_reference),''),notes=nullif(btrim(p_notes),''),updated_at=now()
    where id=p_id and status='OPEN' returning id into v_id;
    if v_id is null then raise exception 'Kas Jalan tidak ditemukan atau sudah dipertanggungjawabkan.'; end if;
  end if;
  return v_id;
end;
$$;
