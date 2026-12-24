-- Combine Bounty and BRU in Expedition profit/loss without double-counting BRU cash advances.
-- Cash flow continues to record BRU advance issuance, cash returned and additional cash separately.
-- Actual BRU expense lines are included in BOP/P&L, but excluded from cashflow because the advance movements already represent the cash movement.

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
language sql
security definer
set search_path=''
as $$
  with bounty_revenue as (
    select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric amount
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status in ('ISSUED','PAID')
  ),
  bru_revenue as (
    select coalesce(sum(i.total_amount),0)::numeric amount
    from public.expedisi_bru_invoices i
    where i.status in ('TERBIT','LUNAS')
  ),
  operational as (
    select coalesce(sum(b.amount),0)::numeric amount
    from public.finance_expedition_bop b
    where b.category not in ('SERVIS','BAN','PAJAK_KENDARAAN','PERBAIKAN')
  ),
  maintenance as (
    select coalesce(sum(m.amount),0)::numeric amount
    from public.finance_expedition_maintenance m
  ),
  paid as (
    select (
      coalesce((select sum(p.amount) from public.finance_expedition_payments p),0)
      +coalesce((select sum(p.amount) from public.expedisi_bru_payments p),0)
    )::numeric amount
  ),
  tax as (
    select (
      coalesce((select sum(p.tax_deduction) from public.finance_expedition_payments p),0)
      +coalesce((select sum(p.tax_deduction) from public.expedisi_bru_payments p),0)
    )::numeric amount
  ),
  driver_payout as (
    select coalesce(sum(p.payout_amount),0)::numeric amount
    from public.finance_expedition_driver_payouts p
  ),
  bounty_receivable as (
    select coalesce(sum(greatest(0,gross.total-coalesce(pay.settled,0))),0)::numeric amount
    from (
      select i.id,coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric total
      from public.finance_expedition_invoices i
      join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
      join public.finance_expedition_trips t on t.id=ii.trip_id
      where i.status in ('ISSUED','PAID')
      group by i.id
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
    where i.status in ('TERBIT','LUNAS')
  )
  select
    (bounty_revenue.amount+bru_revenue.amount)::numeric,
    operational.amount,
    (bounty_revenue.amount+bru_revenue.amount-tax.amount-operational.amount)::numeric,
    maintenance.amount,
    (bounty_revenue.amount+bru_revenue.amount-tax.amount-operational.amount-maintenance.amount-driver_payout.amount)::numeric,
    paid.amount,
    (greatest(0,bounty_receivable.amount)+bru_receivable.amount)::numeric
  from bounty_revenue,bru_revenue,operational,maintenance,paid,tax,driver_payout,bounty_receivable,bru_receivable
  where private.my_bms_role() in ('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role);
$$;

revoke execute on function public.finance_expedition_profit_loss_v2() from public,anon;
grant execute on function public.finance_expedition_profit_loss_v2() to authenticated;
