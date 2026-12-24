alter table public.finance_expedition_payments
  add column if not exists tax_deduction numeric not null default 0;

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
    coalesce(p.paid_total,0)::numeric as paid_total,
    greatest(0,coalesce(sum(t.trip_price+t.additional-t.deduction),0)-coalesce(p.paid_total,0))::numeric as receivable
  from public.finance_expedition_invoices i
  left join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
  left join public.finance_expedition_trips t on t.id=ii.trip_id
  left join (
    select invoice_id,sum(amount+coalesce(tax_deduction,0)) paid_total
    from public.finance_expedition_payments
    group by invoice_id
  ) p on p.invoice_id=i.id
  where private.my_bms_role() in (
    'ADMIN'::public.bms_role,
    'LOGISTIK'::public.bms_role,
    'KEUANGAN'::public.bms_role,
    'OWNER'::public.bms_role
  )
  group by i.id,i.invoice_number,i.invoice_date,i.due_date,i.customer_name,i.status,p.paid_total
  order by i.invoice_date desc,i.created_at desc;
$function$;

create or replace function public.finance_save_expedition_payment_atomic(
  p_invoice_id uuid,
  p_paid_on date,
  p_amount numeric,
  p_method text default null,
  p_reference text default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_total numeric;
  v_paid numeric;
  v_balance numeric;
  v_tax numeric;
  v_id uuid;
begin
  if not exists (
    select 1 from public.profiles p
    where p.user_id=auth.uid() and p.active
      and p.role in ('ADMIN','KEUANGAN')
  ) then
    raise exception 'Akses ditolak.';
  end if;
  if p_paid_on is null then raise exception 'Tanggal pembayaran wajib.'; end if;
  if coalesce(p_amount,0)<=0 then raise exception 'Nominal diterima harus lebih dari 0.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('EXPEDISI-INVOICE:'||p_invoice_id::text,0));
  select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric into v_total
  from public.finance_expedition_invoices i
  left join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
  left join public.finance_expedition_trips t on t.id=ii.trip_id
  where i.id=p_invoice_id and i.status<>'VOID'
  group by i.id;
  if v_total is null then raise exception 'Invoice tidak ditemukan atau sudah VOID.'; end if;
  select coalesce(sum(p.amount+p.tax_deduction),0)::numeric into v_paid
  from public.finance_expedition_payments p where p.invoice_id=p_invoice_id;
  v_balance:=greatest(0,v_total-v_paid);
  if p_amount>v_balance+0.0001 then
    raise exception 'Nominal diterima melebihi sisa nilai invoice Rp %.',v_balance;
  end if;
  v_tax:=greatest(0,v_balance-p_amount);
  insert into public.finance_expedition_payments(invoice_id,paid_on,amount,tax_deduction,method,reference,notes,created_by)
  values(p_invoice_id,p_paid_on,p_amount,v_tax,nullif(trim(coalesce(p_method,'')),''),nullif(trim(coalesce(p_reference,'')),''),nullif(trim(coalesce(p_notes,'')),''),auth.uid())
  returning id into v_id;
  update public.finance_expedition_invoices set status='PAID' where id=p_invoice_id;
  return v_id;
end
$function$;
