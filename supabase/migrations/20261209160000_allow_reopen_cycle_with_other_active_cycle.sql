-- Allow reopening a closed production cycle even when another cycle in the same barn is active.
-- BOP entry remains explicitly scoped to a selected cycle in Finance.
drop index if exists public.ux_logistics_contract_assignments_active_barn;

create or replace function public.admin_reopen_cycle_v1(p_contract_assignment_id uuid)
returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
  v public.logistics_contract_assignments%rowtype;
begin
  if not exists (
    select 1 from public.profiles p
    where p.user_id=auth.uid() and p.active and p.role='ADMIN'
  ) then
    raise exception 'Akses ditolak. Hanya Administrator yang dapat membuka siklus.';
  end if;

  select * into v
  from public.logistics_contract_assignments
  where id=p_contract_assignment_id
  for update;

  if v.id is null then raise exception 'Siklus tidak ditemukan.'; end if;
  if v.active then raise exception 'Siklus sudah terbuka/aktif.'; end if;

  if coalesce(v.cycle_type,'MITRA')='MANDIRI' then
    delete from public.production_mandiri_final
    where contract_assignment_id=v.id;
  else
    delete from public.rhpp_system_final
    where contract_assignment_id=v.id;
  end if;

  perform set_config('bms.allow_production_reopen','1',true);

  update public.logistics_contract_assignments
  set active=true
  where id=v.id;

  return v.id;
end
$$;
