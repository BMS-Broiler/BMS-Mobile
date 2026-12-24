-- Owner-approved expedition closing through 2026-04-30. Historical transactions and original all-time RPC remain untouched.
CREATE OR REPLACE FUNCTION public.finance_expedition_profit_loss_period_v1(p_from date)
 RETURNS TABLE(expedition_revenue numeric, operational_bop numeric, operational_profit numeric, maintenance_bop numeric, net_profit numeric, cash_received numeric, receivable numeric)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with bounty_revenue as (
    select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric amount
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status in ('ISSUED','PAID') and (p_from is null or i.invoice_date>=p_from)
  ),
  bru_revenue as (
    select coalesce(sum(i.total_amount),0)::numeric amount
    from public.expedisi_bru_invoices i where i.status in ('TERBIT','LUNAS') and (p_from is null or i.invoice_date>=p_from)
  ),
  operational as (
    select coalesce(sum(b.amount),0)::numeric amount
    from public.finance_expedition_bop b
    where b.category not in ('SERVIS','BAN','PAJAK_KENDARAAN','PERBAIKAN') and (p_from is null or b.incurred_on>=p_from)
  ),
  maintenance as (
    select coalesce(sum(m.amount),0)::numeric amount from public.finance_expedition_maintenance m where p_from is null or m.incurred_on>=p_from
  ),
  paid as (
    select (coalesce((select sum(p.amount) from public.finance_expedition_payments p where p_from is null or p.paid_on>=p_from),0)
      +coalesce((select sum(p.amount) from public.expedisi_bru_payments p where p_from is null or p.paid_on>=p_from),0))::numeric amount
  ),
  tax as (
    select (coalesce((select sum(p.tax_deduction) from public.finance_expedition_payments p where p_from is null or p.paid_on>=p_from),0)
      +coalesce((select sum(p.tax_deduction) from public.expedisi_bru_payments p where p_from is null or p.paid_on>=p_from),0))::numeric amount
  ),
  driver_payout as (
    -- Akrual hak sopir timbul ketika INV lunas; jangan menunggu transfer payout.
    -- Preview menghitung seluruh hak per INV/sopir dan tidak menggandakan pembayaran aktual.
    select (coalesce((select sum(p.payout_due) from public.finance_expedition_driver_payout_preview_v2() p where p_from is null or p.invoice_date>=p_from),0)
      +coalesce((select sum(p.payout_due) from public.finance_expedisi_bru_driver_payout_preview_v1() p where p_from is null or p.invoice_date>=p_from),0))::numeric amount
  ),
  bounty_receivable as (
    select coalesce(sum(greatest(0,gross.total-coalesce(pay.settled,0))),0)::numeric amount
    from (
      select i.id,coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric total
      from public.finance_expedition_invoices i
      join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
      join public.finance_expedition_trips t on t.id=ii.trip_id
      where i.status in ('ISSUED','PAID') and (p_from is null or i.invoice_date>=p_from) group by i.id
    ) gross
    left join (
      select p.invoice_id,sum(p.amount+coalesce(p.tax_deduction,0))::numeric settled
      from public.finance_expedition_payments p group by p.invoice_id
    ) pay on pay.invoice_id=gross.id
  ),
  bru_receivable as (
    select coalesce(sum(greatest(0,i.total_amount-coalesce(p.settled,0))),0)::numeric amount
    from public.expedisi_bru_invoices i
    left join (
      select p.invoice_id,sum(p.amount+coalesce(p.tax_deduction,0))::numeric settled
      from public.expedisi_bru_payments p group by p.invoice_id
    ) p on p.invoice_id=i.id
    where i.status in ('TERBIT','LUNAS') and (p_from is null or i.invoice_date>=p_from)
  )
  select (bounty_revenue.amount+bru_revenue.amount)::numeric,
    operational.amount,
    (bounty_revenue.amount+bru_revenue.amount-tax.amount-operational.amount)::numeric,
    maintenance.amount,
    (bounty_revenue.amount+bru_revenue.amount-tax.amount-operational.amount-maintenance.amount-driver_payout.amount)::numeric,
    paid.amount,(greatest(0,bounty_receivable.amount)+bru_receivable.amount)::numeric
  from bounty_revenue,bru_revenue,operational,maintenance,paid,tax,driver_payout,bounty_receivable,bru_receivable
  where private.my_bms_role() in ('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role);
$function$;
revoke all on function public.finance_expedition_profit_loss_period_v1(date) from public,anon;
grant execute on function public.finance_expedition_profit_loss_period_v1(date) to authenticated;
