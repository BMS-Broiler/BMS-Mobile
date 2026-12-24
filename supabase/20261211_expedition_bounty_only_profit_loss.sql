-- Keep the agreed driver-share accounting limited to Bounty invoices.
-- BRU remains on its own invoice, payment and settlement flow.
create or replace function public.finance_expedition_profit_loss_v2()
returns table(
  expedition_revenue numeric,
  operational_bop numeric,
  operational_profit numeric,
  maintenance_bop numeric,
  net_profit numeric,
  cash_received numeric,
  receivable numeric
)
language sql security definer set search_path=''
as $$
  with revenue as (
    select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric amount
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status in ('ISSUED','PAID')
  ), operational as (
    select coalesce(sum(amount),0)::numeric amount
    from public.finance_expedition_bop
    where category not in ('SERVIS','BAN','PAJAK_KENDARAAN','PERBAIKAN')
  ), maintenance as (
    select coalesce(sum(amount),0)::numeric amount
    from public.finance_expedition_maintenance
  ), paid as (
    select coalesce(sum(amount),0)::numeric amount
    from public.finance_expedition_payments
  ), tax as (
    select coalesce(sum(tax_deduction),0)::numeric amount
    from public.finance_expedition_payments
  ), driver_payout as (
    select coalesce(sum(payout_amount),0)::numeric amount
    from public.finance_expedition_driver_payouts
  ), receivable as (
    select greatest(
      coalesce(sum(t.trip_price+t.additional-t.deduction),0)
      -coalesce((select sum(amount+tax_deduction) from public.finance_expedition_payments),0),
      0
    )::numeric amount
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status in ('ISSUED','PAID')
  )
  select revenue.amount,operational.amount,
    revenue.amount-tax.amount-operational.amount,
    maintenance.amount,
    revenue.amount-tax.amount-operational.amount-maintenance.amount-driver_payout.amount,
    paid.amount,receivable.amount
  from revenue,operational,maintenance,paid,tax,driver_payout,receivable
  where private.my_bms_role() in ('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role);
$$;
revoke execute on function public.finance_expedition_profit_loss_v2() from public,anon;
grant execute on function public.finance_expedition_profit_loss_v2() to authenticated;
