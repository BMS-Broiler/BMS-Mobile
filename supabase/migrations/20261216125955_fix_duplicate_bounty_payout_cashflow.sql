-- v6 already contains Bounty driver payouts. Add only BRU payouts here to avoid double-counting Bounty.
create or replace function public.finance_cashflow_entries_v7()
returns table(txn_date date,txn_type text,source text,amount numeric,barn_id uuid,
  contract_assignment_id uuid,detail text,reference text)
language plpgsql security definer set search_path=''
as $$
begin
  if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role) then
    raise exception 'Akses ditolak.';
  end if;
  return query
  select * from public.finance_cashflow_entries_v6()
  union all
  select p.paid_on,'KELUAR'::text,'BAYAR HAK SOPIR BRU'::text,p.payout_amount,
    null::uuid,null::uuid,concat('INV ',i.invoice_number,' · ',p.driver_name),coalesce(p.reference,'')
  from public.expedisi_bru_driver_payouts p
  join public.expedisi_bru_invoices i on i.id=p.invoice_id;
end;
$$;
revoke all on function public.finance_cashflow_entries_v7() from public,anon;
grant execute on function public.finance_cashflow_entries_v7() to authenticated;
