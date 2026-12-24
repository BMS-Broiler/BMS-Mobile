-- Lock the Expedition receipt invariant: one payment per INV and 2% tax.
-- Both Bounty and BRU store one net bank receipt; SJ-level allocation remains proportional.

create or replace function public.finance_validate_expedition_payment_2pct_v1()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_total numeric; v_tax numeric; v_cash numeric; v_count integer;
begin
  select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric into v_total
  from public.finance_expedition_invoices i
  join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
  join public.finance_expedition_trips t on t.id=ii.trip_id
  where i.id=new.invoice_id and i.status<>'VOID' group by i.id;
  if v_total is null or v_total<=0 then raise exception 'Invoice Expedisi tidak ditemukan atau total tidak valid.'; end if;
  select count(*)::integer into v_count from public.finance_expedition_payments p
  where p.invoice_id=new.invoice_id and p.id is distinct from new.id;
  if v_count>0 then raise exception 'Satu INV Bounty hanya boleh memiliki satu penerimaan penuh. Pembayaran bertahap tidak diperbolehkan.'; end if;
  v_tax:=round(v_total*0.02,0); v_cash:=v_total-v_tax;
  if abs(coalesce(new.tax_deduction,0)-v_tax)>0.01 or abs(coalesce(new.amount,0)-v_cash)>0.01 then
    raise exception 'Penerimaan Bounty harus sesuai pajak 2%%. Total INV Rp %, pajak Rp %, uang diterima Rp %.',v_total,v_tax,v_cash;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_expedition_payment_2pct_guard on public.finance_expedition_payments;
create trigger trg_expedition_payment_2pct_guard
before insert or update on public.finance_expedition_payments
for each row execute function public.finance_validate_expedition_payment_2pct_v1();

create or replace function public.finance_save_expedition_payment_atomic(
  p_invoice_id uuid,p_paid_on date,p_amount numeric,p_method text default null,p_reference text default null,p_notes text default null
) returns uuid language plpgsql security definer set search_path='public','private','pg_temp'
as $$
declare v_total numeric; v_tax numeric; v_cash numeric; v_count integer; v_id uuid;
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid() and p.active and p.role in ('ADMIN','KEUANGAN')) then raise exception 'Akses ditolak.'; end if;
  if p_paid_on is null then raise exception 'Tanggal pembayaran wajib.'; end if;
  if coalesce(p_amount,0)<=0 then raise exception 'Nominal diterima harus lebih dari 0.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('EXPEDISI-INVOICE:'||p_invoice_id::text,0));
  select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric into v_total
  from public.finance_expedition_invoices i
  join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
  join public.finance_expedition_trips t on t.id=ii.trip_id
  where i.id=p_invoice_id and i.status<>'VOID' group by i.id;
  if v_total is null or v_total<=0 then raise exception 'Invoice tidak ditemukan, VOID, atau total tidak valid.'; end if;
  select count(*)::integer into v_count from public.finance_expedition_payments p where p.invoice_id=p_invoice_id;
  if v_count>0 then raise exception 'INV Bounty sudah memiliki penerimaan. Pembayaran hanya satu kali dan langsung lunas.'; end if;
  v_tax:=round(v_total*0.02,0); v_cash:=v_total-v_tax;
  if abs(p_amount-v_cash)>0.01 then
    raise exception 'Nominal diterima harus Rp % setelah potongan pajak 2%% sebesar Rp % dari total INV Rp %.',v_cash,v_tax,v_total;
  end if;
  insert into public.finance_expedition_payments(invoice_id,paid_on,amount,tax_deduction,method,reference,notes,created_by)
  values(p_invoice_id,p_paid_on,p_amount,v_tax,nullif(trim(coalesce(p_method,'')),''),nullif(trim(coalesce(p_reference,'')),''),nullif(trim(coalesce(p_notes,'')),''),auth.uid())
  returning id into v_id;
  update public.finance_expedition_invoices set status='PAID' where id=p_invoice_id;
  return v_id;
end;
$$;

create or replace function public.finance_correct_expedition_payment_atomic(
  p_payment_id uuid,p_paid_on date,p_amount numeric,p_method text default null,p_reference text default null,p_notes text default null
) returns void language plpgsql security definer set search_path='public','private','pg_temp'
as $$
declare v_invoice_id uuid; v_total numeric; v_tax numeric; v_cash numeric; v_count integer; v_created_at timestamptz;
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid() and p.active and p.role in ('ADMIN','KEUANGAN')) then raise exception 'Akses ditolak.'; end if;
  if p_paid_on is null then raise exception 'Tanggal pembayaran wajib.'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Nominal diterima harus lebih dari nol.'; end if;
  select invoice_id,created_at into v_invoice_id,v_created_at from public.finance_expedition_payments where id=p_payment_id for update;
  if v_invoice_id is null then raise exception 'Data penerimaan tidak ditemukan.'; end if;
  if v_created_at<(select effective_from from public.finance_expedition_settlement_settings where singleton=true) then raise exception 'Penerimaan historis dikunci dan tidak boleh dikoreksi.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('EXPEDISI-INVOICE:'||v_invoice_id::text,0));
  if exists(select 1 from public.finance_expedition_driver_payouts where invoice_id=v_invoice_id) then raise exception 'Penerimaan tidak dapat dikoreksi setelah hak sopir dibayarkan.'; end if;
  select count(*)::integer into v_count from public.finance_expedition_payments where invoice_id=v_invoice_id;
  if v_count<>1 then raise exception 'Koreksi hanya tersedia untuk INV dengan satu penerimaan penuh.'; end if;
  select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric into v_total
  from public.finance_expedition_invoice_items ii join public.finance_expedition_trips t on t.id=ii.trip_id where ii.invoice_id=v_invoice_id;
  if not exists(select 1 from public.finance_expedition_invoices where id=v_invoice_id and status='PAID') then raise exception 'Invoice tidak berstatus PAID.'; end if;
  v_tax:=round(v_total*0.02,0); v_cash:=v_total-v_tax;
  if abs(p_amount-v_cash)>0.01 then raise exception 'Nominal koreksi harus Rp % setelah pajak 2%% sebesar Rp % dari total INV Rp %.',v_cash,v_tax,v_total; end if;
  update public.finance_expedition_payments set paid_on=p_paid_on,amount=p_amount,tax_deduction=v_tax,
    method=nullif(trim(coalesce(p_method,'')),''),reference=nullif(trim(coalesce(p_reference,'')),''),notes=nullif(trim(coalesce(p_notes,'')),'')
  where id=p_payment_id;
end;
$$;

create or replace function public.expedisi_bru_validate_full_payment()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_total numeric(14,2); v_tax numeric(14,2); v_cash numeric(14,2); v_status text;
begin
  perform pg_advisory_xact_lock(hashtextextended('EXPEDISI-BRU-FULL-PAYMENT:'||new.invoice_id::text,0));
  select total_amount,status into v_total,v_status from public.expedisi_bru_invoices where id=new.invoice_id;
  if not found then raise exception 'INV Expedisi BRU tidak ditemukan.'; end if;
  if v_status='BATAL' then raise exception 'INV BRU yang batal tidak dapat menerima pembayaran.'; end if;
  if new.amount is null or new.amount<=0 or coalesce(new.tax_deduction,0)<0 then raise exception 'Nominal diterima dan potongan pajak tidak valid.'; end if;
  if exists(select 1 from public.expedisi_bru_payments p where p.invoice_id=new.invoice_id and p.id is distinct from new.id) then
    raise exception 'INV BRU hanya boleh memiliki satu transaksi pelunasan. Pembayaran bertahap tidak diperbolehkan.';
  end if;
  v_tax:=round(v_total*0.02,0); v_cash:=v_total-v_tax;
  if abs(coalesce(new.tax_deduction,0)-v_tax)>0.01 or abs(coalesce(new.amount,0)-v_cash)>0.01 then
    raise exception 'Pelunasan BRU harus sesuai pajak 2%%. Total INV Rp %, pajak Rp %, uang diterima Rp %.',v_total,v_tax,v_cash;
  end if;
  return new;
end;
$$;

create or replace function public.finance_correct_expedisi_bru_payment_v1(
  p_payment_id uuid,p_paid_on date,p_amount numeric,p_method text default null,p_reference text default null,p_notes text default null
) returns void language plpgsql security definer set search_path=''
as $$
declare v_invoice_id uuid; v_total numeric; v_tax numeric; v_cash numeric; v_count integer;
begin
  if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then raise exception 'Akses ditolak.'; end if;
  if p_paid_on is null then raise exception 'Tanggal penerimaan wajib.'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Nominal diterima harus lebih dari nol.'; end if;
  select p.invoice_id into v_invoice_id from public.expedisi_bru_payments p where p.id=p_payment_id for update;
  if v_invoice_id is null then raise exception 'Penerimaan BRU tidak ditemukan.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('BRU-INVOICE:'||v_invoice_id::text,0));
  if exists(select 1 from public.expedisi_bru_driver_payouts p where p.invoice_id=v_invoice_id) then raise exception 'Penerimaan BRU tidak dapat dikoreksi setelah hak sopir dibayarkan.'; end if;
  select count(*)::integer into v_count from public.expedisi_bru_payments p where p.invoice_id=v_invoice_id;
  if v_count<>1 then raise exception 'Koreksi hanya tersedia untuk INV BRU dengan satu penerimaan penuh.'; end if;
  select i.total_amount into v_total from public.expedisi_bru_invoices i where i.id=v_invoice_id and i.status='LUNAS';
  if not found or v_total is null or v_total<=0 then raise exception 'INV BRU tidak berstatus LUNAS atau total tidak valid.'; end if;
  v_tax:=round(v_total*0.02,0); v_cash:=v_total-v_tax;
  if abs(p_amount-v_cash)>0.01 then raise exception 'Nominal koreksi BRU harus Rp % setelah pajak 2%% sebesar Rp %.',v_cash,v_tax; end if;
  update public.expedisi_bru_payments set paid_on=p_paid_on,amount=p_amount,tax_deduction=v_tax,
    method=nullif(btrim(coalesce(p_method,'')),''),reference=nullif(btrim(coalesce(p_reference,'')),''),notes=nullif(btrim(coalesce(p_notes,'')),'')
  where id=p_payment_id;
end;
$$;

revoke all on function public.finance_validate_expedition_payment_2pct_v1() from public,anon;
revoke all on function public.finance_save_expedition_payment_atomic(uuid,date,numeric,text,text,text) from public,anon;
grant execute on function public.finance_save_expedition_payment_atomic(uuid,date,numeric,text,text,text) to authenticated;
revoke all on function public.finance_correct_expedition_payment_atomic(uuid,date,numeric,text,text,text) from public,anon;
grant execute on function public.finance_correct_expedition_payment_atomic(uuid,date,numeric,text,text,text) to authenticated;
revoke all on function public.expedisi_bru_validate_full_payment() from public,anon;
revoke all on function public.finance_correct_expedisi_bru_payment_v1(uuid,date,numeric,text,text,text) from public,anon;
grant execute on function public.finance_correct_expedisi_bru_payment_v1(uuid,date,numeric,text,text,text) to authenticated;
