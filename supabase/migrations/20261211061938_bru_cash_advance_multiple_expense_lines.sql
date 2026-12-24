-- Support multiple actual-expense lines per BRU cash-advance settlement.
create table public.expedisi_bru_cash_advance_expenses(
 id uuid primary key default gen_random_uuid(),
 advance_id uuid not null references public.expedisi_bru_cash_advances(id) on delete restrict,
 category text not null,
 amount numeric(18,2) not null check(amount>0),
 notes text,
 created_at timestamptz not null default now()
);
create index expedisi_bru_cash_advance_expenses_advance_idx on public.expedisi_bru_cash_advance_expenses(advance_id,created_at);
alter table public.expedisi_bru_cash_advance_expenses enable row level security;
create policy bru_cash_advance_expenses_finance_read on public.expedisi_bru_cash_advance_expenses for select to authenticated
using(private.my_bms_role() in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role));
grant select on public.expedisi_bru_cash_advance_expenses to authenticated;
revoke insert,update,delete on public.expedisi_bru_cash_advance_expenses from anon,authenticated;
CREATE OR REPLACE FUNCTION public.finance_settle_bru_cash_advance_v2(p_id uuid, p_settled_on date, p_expenses jsonb, p_cash_returned numeric, p_additional_paid numeric, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_advance record;
 v_line jsonb;
 v_category text;
 v_amount numeric;
 v_total numeric:=0;
 v_index integer:=0;
 v_expense_id uuid;
begin
 if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then
  raise exception 'Akses ditolak untuk menyelesaikan Kas Jalan BRU.';
 end if;
 if p_settled_on is null or p_cash_returned is null or p_additional_paid is null
    or p_cash_returned<0 or p_additional_paid<0 or jsonb_typeof(p_expenses)<>'array' then
  raise exception 'Tanggal atau rincian pertanggungjawaban tidak valid.';
 end if;
 for v_line in select value from jsonb_array_elements(p_expenses) loop
  v_category:=nullif(btrim(v_line->>'category'),'');
  v_amount:=nullif(v_line->>'amount','')::numeric;
  if v_category is null or v_amount is null or v_amount<=0 then
   raise exception 'Setiap rincian biaya harus memiliki kategori dan nominal lebih dari nol.';
  end if;
  v_total:=v_total+v_amount;
 end loop;
 select a.*,t.sj_number,t.driver_name as trip_driver,t.vehicle_number as trip_vehicle,t.area_name_snapshot
 into v_advance
 from public.expedisi_bru_cash_advances a
 join public.expedisi_bru_trips t on t.id=a.trip_id
 where a.id=p_id for update of a;
 if not found or v_advance.status<>'OPEN' then
  raise exception 'Kas Jalan tidak ditemukan atau sudah diselesaikan.';
 end if;
 if v_advance.amount+p_additional_paid<>v_total+p_cash_returned then
  raise exception 'Tidak seimbang. Kas jalan + tambahan harus sama dengan total biaya aktual + uang kembali.';
 end if;
 update public.expedisi_bru_cash_advances
 set status='SETTLED',settled_on=p_settled_on,expense_category=case when v_total>0 then 'RINCIAN' else null end,
     expense_total=v_total,cash_returned=p_cash_returned,additional_paid=p_additional_paid,
     settlement_notes=nullif(btrim(p_notes),''),updated_at=now()
 where id=p_id;
 for v_line in select value from jsonb_array_elements(p_expenses) loop
  v_index:=v_index+1;
  v_category:=btrim(v_line->>'category');
  v_amount:=(v_line->>'amount')::numeric;
  insert into public.expedisi_bru_cash_advance_expenses(advance_id,category,amount,notes)
  values(p_id,v_category,v_amount,nullif(btrim(v_line->>'notes'),''))
  returning id into v_expense_id;
  insert into public.finance_expedition_bop(
   incurred_on,category,amount,driver,vehicle,route,reference,notes,created_by,bru_trip_id
  ) values(
   p_settled_on,'BRU · '||v_category,v_amount,v_advance.trip_driver,v_advance.trip_vehicle,
   v_advance.area_name_snapshot,'BRU-KAS-JALAN-REALISASI:'||p_id::text||':'||v_index::text,
   concat('Pertanggungjawaban kas jalan SJ ',v_advance.sj_number,
     case when nullif(btrim(coalesce(v_line->>'notes','')),'') is null then '' else ' · '||btrim(v_line->>'notes') end,
     case when nullif(btrim(coalesce(p_notes,'')),'') is null then '' else ' · '||btrim(p_notes) end),
   auth.uid(),v_advance.trip_id
  );
 end loop;
 return p_id;
end
$function$

revoke all on function public.finance_settle_bru_cash_advance_v2(uuid,date,jsonb,numeric,numeric,text) from public,anon;
grant execute on function public.finance_settle_bru_cash_advance_v2(uuid,date,jsonb,numeric,numeric,text) to authenticated;
