-- Safe correction for a one-shot, fully settled BRU invoice receipt.
-- Never alter a receipt after a driver payout has been recorded.
create or replace function public.finance_correct_expedisi_bru_payment_v1(
  p_payment_id uuid,p_paid_on date,p_amount numeric,p_method text default null,
  p_reference text default null,p_notes text default null
) returns void
language plpgsql security definer set search_path=''
as $$
declare
  v_invoice_id uuid;
  v_total numeric;
  v_count integer;
  v_tax numeric;
begin
  if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then
    raise exception 'Akses ditolak.';
  end if;
  if p_paid_on is null then raise exception 'Tanggal penerimaan wajib.'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Nominal diterima harus lebih dari nol.'; end if;

  select p.invoice_id into v_invoice_id
  from public.expedisi_bru_payments p where p.id=p_payment_id for update;
  if v_invoice_id is null then raise exception 'Penerimaan BRU tidak ditemukan.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('BRU-INVOICE:'||v_invoice_id::text,0));

  if exists(select 1 from public.expedisi_bru_driver_payouts p where p.invoice_id=v_invoice_id) then
    raise exception 'Penerimaan BRU tidak dapat dikoreksi setelah hak sopir dibayarkan.';
  end if;
  select count(*)::integer into v_count
  from public.expedisi_bru_payments p where p.invoice_id=v_invoice_id;
  if v_count<>1 then raise exception 'Koreksi hanya tersedia untuk INV BRU dengan satu penerimaan penuh.'; end if;

  select i.total_amount into v_total
  from public.expedisi_bru_invoices i where i.id=v_invoice_id and i.status='LUNAS';
  if not found or v_total is null or v_total<=0 then
    raise exception 'INV BRU tidak berstatus LUNAS atau total tidak valid.';
  end if;
  if p_amount>v_total+0.01 then raise exception 'Nominal diterima melebihi total INV Rp %.',v_total; end if;

  v_tax:=greatest(0,v_total-p_amount);
  if abs(p_amount+v_tax-v_total)>0.01 then
    raise exception 'Nominal diterima dan pajak tidak sama dengan total INV.';
  end if;

  update public.expedisi_bru_payments set
    paid_on=p_paid_on,
    amount=p_amount,
    tax_deduction=v_tax,
    method=nullif(btrim(coalesce(p_method,'')),''),
    reference=nullif(btrim(coalesce(p_reference,'')),''),
    notes=nullif(btrim(coalesce(p_notes,'')),'')
  where id=p_payment_id;
end;
$$;
revoke all on function public.finance_correct_expedisi_bru_payment_v1(uuid,date,numeric,text,text,text) from public,anon;
grant execute on function public.finance_correct_expedisi_bru_payment_v1(uuid,date,numeric,text,text,text) to authenticated;
