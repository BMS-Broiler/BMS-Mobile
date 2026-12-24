-- BRU invoice receipts are one full settlement, not installments.
-- Received cash plus withheld tax must equal the invoice total.

create or replace function public.expedisi_bru_refresh_invoice_status(p_invoice_id uuid)
returns void
language plpgsql
security invoker
set search_path=''
as $$
declare v_total numeric(14,2); v_settled numeric(14,2);
begin
  select total_amount into v_total
  from public.expedisi_bru_invoices where id=p_invoice_id;
  if not found then raise exception 'INV Expedisi BRU tidak ditemukan.'; end if;

  select coalesce(sum(amount+coalesce(tax_deduction,0)),0)
  into v_settled
  from public.expedisi_bru_payments where invoice_id=p_invoice_id;

  update public.expedisi_bru_invoices
  set status=case when v_settled>=v_total then 'LUNAS' else 'TERBIT' end
  where id=p_invoice_id and status<>'BATAL';
end;
$$;

create or replace function public.expedisi_bru_validate_full_payment()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare v_total numeric(14,2); v_status text;
begin
  perform pg_advisory_xact_lock(hashtextextended('EXPEDISI-BRU-FULL-PAYMENT:'||new.invoice_id::text,0));

  select total_amount,status into v_total,v_status
  from public.expedisi_bru_invoices where id=new.invoice_id;
  if not found then raise exception 'INV Expedisi BRU tidak ditemukan.'; end if;
  if v_status='BATAL' then raise exception 'INV BRU yang batal tidak dapat menerima pembayaran.'; end if;
  if new.amount is null or new.amount<=0 or coalesce(new.tax_deduction,0)<0 then
    raise exception 'Nominal diterima dan potongan pajak tidak valid.';
  end if;

  if exists(
    select 1 from public.expedisi_bru_payments p
    where p.invoice_id=new.invoice_id and p.id is distinct from new.id
  ) then
    raise exception 'INV BRU hanya boleh memiliki satu transaksi pelunasan. Pembayaran bertahap tidak diperbolehkan.';
  end if;

  if abs((new.amount+coalesce(new.tax_deduction,0))-v_total)>0.01 then
    raise exception 'Pelunasan BRU harus sekaligus. Nominal diterima ditambah potongan pajak harus sama dengan total INV Rp %.',v_total;
  end if;
  return new;
end;
$$;

drop trigger if exists expedisi_bru_full_payment_guard on public.expedisi_bru_payments;
create trigger expedisi_bru_full_payment_guard
before insert or update on public.expedisi_bru_payments
for each row execute function public.expedisi_bru_validate_full_payment();
