create or replace function public.finance_expedition_summary_v1()
returns table(invoice_id uuid, invoice_number text, invoice_date date, due_date date, customer_name text, status text, invoice_total numeric, paid_total numeric, receivable numeric)
language sql
security definer
set search_path to ''
as $function$
  select
    i.id,
    i.invoice_number,
    i.invoice_date,
    i.due_date,
    i.customer_name,
    i.status,
    coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric as invoice_total,
    coalesce(p.received_total,0)::numeric as paid_total,
    greatest(0,coalesce(sum(t.trip_price+t.additional-t.deduction),0)-coalesce(p.settled_total,0))::numeric as receivable
  from public.finance_expedition_invoices i
  left join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
  left join public.finance_expedition_trips t on t.id=ii.trip_id
  left join (
    select invoice_id,sum(amount) received_total,sum(amount+coalesce(tax_deduction,0)) settled_total
    from public.finance_expedition_payments
    group by invoice_id
  ) p on p.invoice_id=i.id
  where private.my_bms_role() in ('ADMIN'::public.bms_role,'LOGISTIK'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role)
  group by i.id,i.invoice_number,i.invoice_date,i.due_date,i.customer_name,i.status,p.received_total,p.settled_total
  order by i.invoice_date desc,i.created_at desc;
$function$;
