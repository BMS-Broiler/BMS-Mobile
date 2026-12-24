create or replace function public.finance_pay_expedition_driver_payout_v1(
  p_invoice_id uuid,p_paid_on date,p_method text default 'TRANSFER',
  p_reference text default null,p_notes text default null
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_invoice_total numeric; v_cash numeric; v_tax numeric; v_count integer;
  v_gross numeric; v_tax_share numeric; v_net_share numeric; v_fee numeric;
  v_payout numeric; v_id uuid; v_paid_on date; v_created_at timestamptz;
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid()
    and p.active and p.role in ('ADMIN','KEUANGAN')) then
    raise exception 'Akses ditolak.';
  end if;
  if p_paid_on is null then raise exception 'Tanggal pembayaran hak sopir wajib.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('EXPEDITION-DRIVER-PAYOUT:'||p_invoice_id::text,0));
  select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric
    into v_invoice_total
  from public.finance_expedition_invoice_items ii
  join public.finance_expedition_trips t on t.id=ii.trip_id
  where ii.invoice_id=p_invoice_id;
  if not exists(select 1 from public.finance_expedition_invoices i
    where i.id=p_invoice_id and i.status='PAID') then
    raise exception 'Invoice belum berstatus PAID.';
  end if;
  select coalesce(sum(amount),0),coalesce(sum(tax_deduction),0),max(paid_on),max(created_at)
    into v_cash,v_tax,v_paid_on,v_created_at
  from public.finance_expedition_payments where invoice_id=p_invoice_id;
  if v_paid_on is null or v_created_at < (select effective_from from public.finance_expedition_settlement_settings where singleton=true) then
    raise exception 'Pembagian ini hanya berlaku untuk penerimaan sejak aturan baru diberlakukan.';
  end if;
  if p_paid_on < v_paid_on then
    raise exception 'Tanggal pembayaran hak sopir tidak boleh sebelum tanggal penerimaan INV.';
  end if;
  select count(*)::integer,coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric
    into v_count,v_gross
  from public.finance_expedition_invoice_items ii
  join public.finance_expedition_trips t on t.id=ii.trip_id
  where ii.invoice_id=p_invoice_id and lower(btrim(coalesce(t.driver,'')))='nanang';
  if v_count=0 then raise exception 'Invoice ini tidak memiliki SJ Nanang.';
  end if;
  if v_invoice_total<=0 then raise exception 'Total invoice tidak valid.';
  end if;
  v_tax_share:=v_tax*v_gross/v_invoice_total;
  v_net_share:=v_cash*v_gross/v_invoice_total;
  v_fee:=v_count*100000;
  if v_net_share+0.0001<v_fee then
    raise exception 'Bagian bersih Nanang lebih kecil dari potongan perusahaan Rp %.',v_fee;
  end if;
  v_payout:=v_net_share-v_fee;
  if exists(select 1 from public.finance_expedition_driver_payouts where invoice_id=p_invoice_id and lower(driver_name)='nanang') then raise exception 'Hak Nanang untuk INV ini sudah dibayarkan.'; end if;
  insert into public.finance_expedition_driver_payouts(
    invoice_id,driver_name,trip_count,invoice_total,gross_share,tax_share,
    net_cash_share,company_fee,payout_amount,paid_on,method,reference,notes,created_by
  ) values (
    p_invoice_id,'Nanang',v_count,v_invoice_total,v_gross,v_tax_share,
    v_net_share,v_fee,v_payout,p_paid_on,nullif(trim(coalesce(p_method,'')),''),
    nullif(trim(coalesce(p_reference,'')),''),nullif(trim(coalesce(p_notes,'')),''),auth.uid()
  ) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.finance_pay_expedition_driver_payout_v1(uuid,date,text,text,text) from public,anon;
grant execute on function public.finance_pay_expedition_driver_payout_v1(uuid,date,text,text,text) to authenticated;
