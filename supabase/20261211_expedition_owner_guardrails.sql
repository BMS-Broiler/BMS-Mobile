-- Enforce the agreed vehicle and no-company-expense rules on direct writes too.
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
    if new.reference='KAS_JALAN_PENDING_SJ' then
      raise exception 'Nanang tidak dapat dibuatkan Kas Jalan perusahaan.';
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

create or replace function public.enforce_expedition_bop_driver_rules()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_driver text;
begin
  v_driver:=new.driver;
  if new.trip_id is not null then
    select driver into v_driver from public.finance_expedition_trips where id=new.trip_id;
  end if;
  if lower(btrim(coalesce(v_driver,'')))='nanang' then
    raise exception 'Nanang menggunakan kendaraan pribadi dan tidak menerima BOP/Kas Jalan perusahaan.';
  end if;
  return new;
end $$;
drop trigger if exists trg_expedition_bop_driver_rules on public.finance_expedition_bop;
create trigger trg_expedition_bop_driver_rules
before insert or update of trip_id,driver on public.finance_expedition_bop
for each row execute function public.enforce_expedition_bop_driver_rules();

create or replace function public.enforce_expedition_vehicle_assignment_rules()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_name text; v_settlement text;
begin
  if new.assigned_driver_id is null then return new; end if;
  select name,settlement_type into v_name,v_settlement
  from public.expedition_drivers where id=new.assigned_driver_id;
  if lower(btrim(coalesce(v_name,'')))='nanang' and new.ownership_type<>'PERSONAL' then
    raise exception 'Kendaraan yang ditugaskan kepada Nanang harus berstatus milik pribadi.';
  end if;
  if lower(btrim(coalesce(v_name,'')))='arip indirwan' and new.ownership_type<>'COMPANY' then
    raise exception 'Kendaraan yang ditugaskan kepada Arip Indirwan harus berstatus milik perusahaan.';
  end if;
  if v_settlement='PERSONAL_VEHICLE' and new.ownership_type<>'PERSONAL' then
    raise exception 'Sopir dengan skema kendaraan pribadi harus dipasangkan ke kendaraan pribadi.';
  end if;
  if v_settlement='COMPANY_VEHICLE' and new.ownership_type<>'COMPANY' then
    raise exception 'Sopir dengan skema kendaraan perusahaan harus dipasangkan ke kendaraan perusahaan.';
  end if;
  return new;
end $$;
drop trigger if exists trg_expedition_vehicle_assignment_rules on public.expedition_vehicles;
create trigger trg_expedition_vehicle_assignment_rules
before insert or update of ownership_type,assigned_driver_id on public.expedition_vehicles
for each row execute function public.enforce_expedition_vehicle_assignment_rules();
