-- Driver-level net cash allocation for every driver on a newly paid Bounty invoice.
create or replace function public.finance_expedition_driver_invoice_shares_v1()
returns table(
  invoice_id uuid,invoice_number text,invoice_date date,driver_name text,sj_count integer,
  invoice_total numeric,cash_received numeric,tax_deduction numeric,gross_share numeric,
  tax_share numeric,net_cash_share numeric,company_fee numeric,driver_payout numeric,
  company_retained numeric,payout_paid boolean,payout_paid_on date
)
language plpgsql security definer set search_path=''
as $$
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid()
    and p.active and p.role in ('ADMIN','KEUANGAN','OWNER')) then raise exception 'Akses ditolak.'; end if;
  return query
  with totals as (
    select i.id invoice_id,i.invoice_number,i.invoice_date,
      coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric invoice_total
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status='PAID'
    group by i.id
  ), paid as (
    select p.invoice_id,sum(p.amount)::numeric cash_received,
      sum(p.tax_deduction)::numeric tax_deduction,max(p.created_at) created_at
    from public.finance_expedition_payments p group by p.invoice_id
  ), drivers as (
    select ii.invoice_id,t.driver,count(*)::integer sj_count,
      sum(t.trip_price+t.additional-t.deduction)::numeric gross_share
    from public.finance_expedition_invoice_items ii
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where nullif(btrim(t.driver),'') is not null
    group by ii.invoice_id,t.driver
  )
  select t.invoice_id,t.invoice_number,t.invoice_date,d.driver,d.sj_count,t.invoice_total,
    p.cash_received,p.tax_deduction,d.gross_share,
    case when t.invoice_total>0 then p.tax_deduction*d.gross_share/t.invoice_total else 0 end,
    case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end,
    case when lower(btrim(d.driver))='nanang' then d.sj_count*100000 else 0 end::numeric,
    case when lower(btrim(d.driver))='nanang' then
      greatest(0,case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end-d.sj_count*100000)
      else 0 end::numeric,
    case when lower(btrim(d.driver))='nanang' then d.sj_count*100000
      else case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end end::numeric,
    (x.id is not null),x.paid_on
  from totals t join paid p on p.invoice_id=t.invoice_id
  join drivers d on d.invoice_id=t.invoice_id
  left join public.finance_expedition_driver_payouts x
    on x.invoice_id=t.invoice_id and lower(x.driver_name)=lower(d.driver)
  where p.created_at >= (select effective_from from public.finance_expedition_settlement_settings where singleton=true)
  order by t.invoice_date desc,t.invoice_number,d.driver;
end $$;
revoke all on function public.finance_expedition_driver_invoice_shares_v1() from public,anon;
grant execute on function public.finance_expedition_driver_invoice_shares_v1() to authenticated;
