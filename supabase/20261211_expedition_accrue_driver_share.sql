-- Accrue Nanang's entitlement when the invoice is paid; cashflow still records
-- the actual payout only when finance records the transfer/cash payment.
create or replace function public.finance_expedition_profit_loss_v2()
returns table(
  expedition_revenue numeric,operational_bop numeric,operational_profit numeric,
  maintenance_bop numeric,net_profit numeric,cash_received numeric,receivable numeric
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
    select coalesce(sum(amount),0)::numeric amount from public.finance_expedition_bop
    where category not in ('SERVIS','BAN','PAJAK_KENDARAAN','PERBAIKAN')
  ), maintenance as (
    select coalesce(sum(amount),0)::numeric amount from public.finance_expedition_maintenance
  ), paid as (
    select coalesce(sum(amount),0)::numeric amount from public.finance_expedition_payments
  ), tax as (
    select coalesce(sum(tax_deduction),0)::numeric amount from public.finance_expedition_payments
  ), invoice_totals as (
    select i.id invoice_id,
      coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric invoice_total
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status='PAID' group by i.id
  ), payment_totals as (
    select p.invoice_id,sum(p.amount)::numeric cash_received,max(p.created_at) created_at
    from public.finance_expedition_payments p group by p.invoice_id
  ), nanang_totals as (
    select ii.invoice_id,count(*)::integer sj_count,
      sum(t.trip_price+t.additional-t.deduction)::numeric gross_share
    from public.finance_expedition_invoice_items ii
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where lower(btrim(coalesce(t.driver,'')))='nanang'
    group by ii.invoice_id
  ), driver_payout_due as (
    select coalesce(sum(greatest(
      case when it.invoice_total>0 then pt.cash_received*nt.gross_share/it.invoice_total else 0 end
      -nt.sj_count*100000,0)),0)::numeric amount
    from invoice_totals it
    join payment_totals pt on pt.invoice_id=it.invoice_id
    join nanang_totals nt on nt.invoice_id=it.invoice_id
    where pt.created_at >= (select effective_from from public.finance_expedition_settlement_settings where singleton=true)
  ), receivable as (
    select greatest(coalesce(sum(t.trip_price+t.additional-t.deduction),0)
      -coalesce((select sum(amount+tax_deduction) from public.finance_expedition_payments),0),0)::numeric amount
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status in ('ISSUED','PAID')
  )
  select revenue.amount,operational.amount,revenue.amount-tax.amount-operational.amount,
    maintenance.amount,
    revenue.amount-tax.amount-operational.amount-maintenance.amount-driver_payout_due.amount,
    paid.amount,receivable.amount
  from revenue,operational,maintenance,paid,tax,driver_payout_due,receivable
  where private.my_bms_role() in ('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role);
$$;
revoke execute on function public.finance_expedition_profit_loss_v2() from public,anon;
grant execute on function public.finance_expedition_profit_loss_v2() to authenticated;
