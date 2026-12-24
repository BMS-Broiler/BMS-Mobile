-- Safe correction of a one-shot Bounty Expedisi payment.
create or replace function public.finance_correct_expedition_payment_atomic(
  p_payment_id uuid,p_paid_on date,p_amount numeric,p_method text default null,
  p_reference text default null,p_notes text default null
) returns void
language plpgsql security definer set search_path=''
as $$
declare v_invoice_id uuid; v_total numeric; v_count integer; v_tax numeric;
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid()
    and p.active and p.role in ('ADMIN','KEUANGAN')) then raise exception 'Akses ditolak.'; end if;
  if p_paid_on is null then raise exception 'Tanggal pembayaran wajib.'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Nominal diterima harus lebih dari nol.'; end if;
  select invoice_id into v_invoice_id from public.finance_expedition_payments where id=p_payment_id for update;
  if v_invoice_id is null then raise exception 'Data penerimaan tidak ditemukan.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('EXPEDISI-INVOICE:'||v_invoice_id::text,0));
  if exists(select 1 from public.finance_expedition_driver_payouts where invoice_id=v_invoice_id) then
    raise exception 'Penerimaan tidak dapat dikoreksi setelah hak sopir dibayarkan.';
  end if;
  select count(*) into v_count from public.finance_expedition_payments where invoice_id=v_invoice_id;
  if v_count<>1 then raise exception 'Koreksi hanya tersedia untuk INV dengan satu penerimaan penuh.';
  end if;
  select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric into v_total
  from public.finance_expedition_invoice_items ii
  join public.finance_expedition_trips t on t.id=ii.trip_id
  where ii.invoice_id=v_invoice_id;
  if not exists(select 1 from public.finance_expedition_invoices where id=v_invoice_id and status='PAID') then
    raise exception 'Invoice tidak berstatus PAID.';
  end if;
  if p_amount>v_total+0.0001 then raise exception 'Nominal diterima melebihi total invoice Rp %.',v_total; end if;
  v_tax:=greatest(0,v_total-p_amount);
  update public.finance_expedition_payments set
    paid_on=p_paid_on,amount=p_amount,tax_deduction=v_tax,
    method=nullif(trim(coalesce(p_method,'')),''),
    reference=nullif(trim(coalesce(p_reference,'')),''),
    notes=nullif(trim(coalesce(p_notes,'')),'')
  where id=p_payment_id;
end $$;
revoke all on function public.finance_correct_expedition_payment_atomic(uuid,date,numeric,text,text,text) from public,anon;
grant execute on function public.finance_correct_expedition_payment_atomic(uuid,date,numeric,text,text,text) to authenticated;
