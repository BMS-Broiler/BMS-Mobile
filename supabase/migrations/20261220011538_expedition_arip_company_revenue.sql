-- Owner approval 2026-12-20: all old and future Arip Indirwan invoices retain the allocated net cash as company revenue. Nanang and other drivers unchanged.
-- Guard against any direct or legacy payout; historical records are never deleted.
CREATE OR REPLACE FUNCTION public.finance_expedisi_bru_driver_payout_preview_v1()
 RETURNS TABLE(invoice_id uuid, invoice_number text, invoice_date date, driver_name text, settlement_type text, invoice_total numeric, cash_received numeric, tax_deduction numeric, sj_count integer, gross_share numeric, tax_share numeric, net_cash_share numeric, company_fee numeric, payout_due numeric, payout_id uuid, payout_paid_on date)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role) then
    raise exception 'Akses ditolak.';
  end if;
  return query
  with totals as (
    select i.id,i.invoice_number,i.invoice_date,i.total_amount::numeric invoice_total
    from public.expedisi_bru_invoices i where i.status='LUNAS'
  ), paid as (
    select p.invoice_id,sum(p.amount)::numeric cash_received,
      sum(coalesce(p.tax_deduction,0))::numeric tax_deduction,max(p.paid_on) paid_on
    from public.expedisi_bru_payments p group by p.invoice_id
  ), drivers as (
    select ii.invoice_id,btrim(t.driver_name) driver_name,count(*)::integer sj_count,
      sum(coalesce(ii.amount,t.tariff_amount_snapshot,0))::numeric gross_share,
      case when lower(btrim(t.driver_name))='nanang' then 'PERSONAL_VEHICLE'
        else coalesce(d.settlement_type,'UNCONFIGURED') end settlement_type
    from public.expedisi_bru_invoice_items ii
    join public.expedisi_bru_trips t on t.id=ii.trip_id
    left join public.expedition_drivers d on lower(btrim(d.name))=lower(btrim(t.driver_name))
    where nullif(btrim(t.driver_name),'') is not null
    group by ii.invoice_id,btrim(t.driver_name),
      case when lower(btrim(t.driver_name))='nanang' then 'PERSONAL_VEHICLE'
        else coalesce(d.settlement_type,'UNCONFIGURED') end
  )
  select t.id,t.invoice_number,t.invoice_date,d.driver_name,d.settlement_type,
    t.invoice_total,p.cash_received,p.tax_deduction,d.sj_count,d.gross_share,
    case when t.invoice_total>0 then p.tax_deduction*d.gross_share/t.invoice_total else 0 end,
    case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end,
    case when lower(btrim(d.driver_name))='arip indirwan' then (case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end) when d.settlement_type='PERSONAL_VEHICLE' then d.sj_count*100000::numeric else 0::numeric end,
    case when lower(btrim(d.driver_name))='arip indirwan' then 0::numeric
      when d.settlement_type='PERSONAL_VEHICLE'
      then greatest(0,(case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end)-d.sj_count*100000::numeric)
      when d.settlement_type='COMPANY_VEHICLE'
      then case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end
      else 0::numeric end,
    x.id,x.paid_on
  from totals t join paid p on p.invoice_id=t.id
  join drivers d on d.invoice_id=t.id
  left join public.expedisi_bru_driver_payouts x
    on x.invoice_id=t.id and lower(btrim(x.driver_name))=lower(btrim(d.driver_name))
  order by t.invoice_date desc,t.invoice_number,d.driver_name;
end;
$function$;

CREATE OR REPLACE FUNCTION public.finance_expedition_driver_invoice_shares_v1()
 RETURNS TABLE(invoice_id uuid, invoice_number text, invoice_date date, driver_name text, sj_count integer, invoice_total numeric, cash_received numeric, tax_deduction numeric, gross_share numeric, tax_share numeric, net_cash_share numeric, company_fee numeric, driver_payout numeric, company_retained numeric, payout_paid boolean, payout_paid_on date)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    select ii.invoice_id,btrim(t.driver) driver,count(*)::integer sj_count,
      sum(t.trip_price+t.additional-t.deduction)::numeric gross_share,
      coalesce(d.settlement_type,'UNCONFIGURED') settlement_type
    from public.finance_expedition_invoice_items ii
    join public.finance_expedition_trips t on t.id=ii.trip_id
    left join public.expedition_drivers d on lower(btrim(d.name))=lower(btrim(t.driver))
    where nullif(btrim(t.driver),'') is not null
    group by ii.invoice_id,btrim(t.driver),coalesce(d.settlement_type,'UNCONFIGURED')
  ), allocated as (
    select t.invoice_id,t.invoice_number,t.invoice_date,t.invoice_total,
      p.cash_received,p.tax_deduction,d.driver,d.sj_count,d.gross_share,d.settlement_type,
      case when t.invoice_total>0 then p.tax_deduction*d.gross_share/t.invoice_total else 0 end tax_share,
      case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end net_cash_share
    from totals t join paid p on p.invoice_id=t.invoice_id
    join drivers d on d.invoice_id=t.invoice_id
    where p.created_at >= (select effective_from from public.finance_expedition_settlement_settings where singleton=true)
  )
  select a.invoice_id,a.invoice_number,a.invoice_date,a.driver,a.sj_count,a.invoice_total,
    a.cash_received,a.tax_deduction,a.gross_share,a.tax_share,a.net_cash_share,
    case when lower(btrim(a.driver))='arip indirwan' then a.net_cash_share when a.settlement_type='PERSONAL_VEHICLE' then (a.sj_count*100000)::numeric else 0::numeric end,
    case when lower(btrim(a.driver))='arip indirwan' then 0::numeric
      when a.settlement_type='PERSONAL_VEHICLE'
      then greatest(0,a.net_cash_share-a.sj_count*100000)
      when a.settlement_type='COMPANY_VEHICLE' then a.net_cash_share else 0::numeric end,
    case when lower(btrim(a.driver))='arip indirwan' then a.net_cash_share when a.settlement_type='PERSONAL_VEHICLE' then (a.sj_count*100000)::numeric else 0::numeric end,
    (x.id is not null),x.paid_on
  from allocated a
  left join public.finance_expedition_driver_payouts x
    on x.invoice_id=a.invoice_id and lower(btrim(x.driver_name))=lower(btrim(a.driver))
  order by a.invoice_date desc,a.invoice_number,a.driver;
end $function$;

CREATE OR REPLACE FUNCTION public.finance_expedition_driver_payout_preview_v2()
 RETURNS TABLE(invoice_id uuid, invoice_number text, invoice_date date, customer_name text, driver_name text, settlement_type text, invoice_total numeric, cash_received numeric, tax_deduction numeric, sj_count integer, gross_share numeric, tax_share numeric, net_cash_share numeric, company_fee numeric, payout_due numeric, payout_id uuid, payout_paid_on date)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid()
    and p.active and p.role in ('ADMIN','KEUANGAN','OWNER')) then raise exception 'Akses ditolak.'; end if;
  return query
  with totals as (
    select i.id invoice_id,i.invoice_number,i.invoice_date,i.customer_name,
      coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric invoice_total
    from public.finance_expedition_invoices i
    join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
    join public.finance_expedition_trips t on t.id=ii.trip_id
    where i.status='PAID'
    group by i.id
  ), paid as (
    select p.invoice_id,sum(p.amount)::numeric cash_received,
      sum(p.tax_deduction)::numeric tax_deduction,max(p.paid_on) paid_on,max(p.created_at) created_at
    from public.finance_expedition_payments p group by p.invoice_id
  ), drivers as (
    select ii.invoice_id,btrim(t.driver) driver,count(*)::integer sj_count,
      sum(t.trip_price+t.additional-t.deduction)::numeric gross_share,
      coalesce(d.settlement_type,'UNCONFIGURED') settlement_type
    from public.finance_expedition_invoice_items ii
    join public.finance_expedition_trips t on t.id=ii.trip_id
    left join public.expedition_drivers d on lower(btrim(d.name))=lower(btrim(t.driver))
    where nullif(btrim(t.driver),'') is not null
    group by ii.invoice_id,btrim(t.driver),coalesce(d.settlement_type,'UNCONFIGURED')
  )
  select t.invoice_id,t.invoice_number,t.invoice_date,t.customer_name,d.driver,d.settlement_type,
    t.invoice_total,p.cash_received,p.tax_deduction,d.sj_count,d.gross_share,
    case when t.invoice_total>0 then p.tax_deduction*d.gross_share/t.invoice_total else 0 end,
    case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end,
    case when lower(btrim(d.driver))='arip indirwan' then (case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end) when d.settlement_type='PERSONAL_VEHICLE' then (d.sj_count*100000)::numeric else 0::numeric end,
    case when lower(btrim(d.driver))='arip indirwan' then 0::numeric
      when d.settlement_type='PERSONAL_VEHICLE'
      then greatest(0,case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end-d.sj_count*100000)
      when d.settlement_type='COMPANY_VEHICLE'
      then case when t.invoice_total>0 then p.cash_received*d.gross_share/t.invoice_total else 0 end
      else 0::numeric end,
    x.id,x.paid_on
  from totals t join paid p on p.invoice_id=t.invoice_id
  join drivers d on d.invoice_id=t.invoice_id
  left join public.finance_expedition_driver_payouts x
    on x.invoice_id=t.invoice_id and lower(btrim(x.driver_name))=lower(btrim(d.driver))
  where p.created_at >= (select effective_from from public.finance_expedition_settlement_settings where singleton=true)
  order by t.invoice_date desc,t.invoice_number,d.driver;
end $function$;

CREATE OR REPLACE FUNCTION public.finance_pay_expedisi_bru_driver_payout_v1(p_invoice_id uuid, p_driver_name text, p_paid_on date, p_method text DEFAULT 'TRANSFER'::text, p_reference text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_invoice_total numeric;v_cash numeric;v_tax numeric;v_receipt_date date;
  v_gross numeric;v_count integer;v_settlement text;v_driver text;
  v_tax_share numeric;v_net numeric;v_fee numeric;v_payout numeric;v_id uuid;
begin
  if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role) then
    raise exception 'Akses ditolak.';
  end if;
  if p_paid_on is null or nullif(btrim(coalesce(p_driver_name,'')),'') is null then
    raise exception 'Tanggal pembayaran dan sopir wajib diisi.';
  end if;
  if lower(btrim(coalesce(p_driver_name,'')))='arip indirwan' then
    raise exception 'Arip Indirwan menggunakan kendaraan perusahaan; tidak ada pembayaran hak sopir.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('BRU-DRIVER-PAYOUT:'||p_invoice_id::text||':'||lower(btrim(p_driver_name)),0));

  select i.total_amount into v_invoice_total
  from public.expedisi_bru_invoices i where i.id=p_invoice_id and i.status='LUNAS';
  if not found then raise exception 'INV BRU belum lunas atau tidak ditemukan.'; end if;

  select d.name,
    case when lower(btrim(d.name))='nanang' then 'PERSONAL_VEHICLE' else d.settlement_type end
  into v_driver,v_settlement
  from public.expedition_drivers d where lower(btrim(d.name))=lower(btrim(p_driver_name));
  if not found or v_settlement not in('PERSONAL_VEHICLE','COMPANY_VEHICLE') then
    raise exception 'Skema sopir belum diatur di Master Expedisi.';
  end if;

  select coalesce(sum(p.amount),0),coalesce(sum(p.tax_deduction),0),max(p.paid_on)
  into v_cash,v_tax,v_receipt_date
  from public.expedisi_bru_payments p where p.invoice_id=p_invoice_id;
  if v_receipt_date is null then raise exception 'Penerimaan INV BRU belum ditemukan.'; end if;
  if p_paid_on<v_receipt_date then raise exception 'Tanggal pembayaran hak sopir tidak boleh sebelum tanggal penerimaan INV.'; end if;

  select count(*)::integer,coalesce(sum(coalesce(ii.amount,t.tariff_amount_snapshot,0)),0)::numeric
  into v_count,v_gross
  from public.expedisi_bru_invoice_items ii
  join public.expedisi_bru_trips t on t.id=ii.trip_id
  where ii.invoice_id=p_invoice_id and lower(btrim(t.driver_name))=lower(btrim(v_driver));
  if v_count=0 then raise exception 'Sopir ini tidak memiliki SJ pada INV BRU yang dipilih.'; end if;
  if v_invoice_total<=0 then raise exception 'Total INV BRU tidak valid.'; end if;
  if exists(select 1 from public.expedisi_bru_driver_payouts x
    where x.invoice_id=p_invoice_id and lower(btrim(x.driver_name))=lower(btrim(v_driver))) then
    raise exception 'Hak sopir untuk INV BRU ini sudah dibayarkan.';
  end if;

  v_tax_share:=v_tax*v_gross/v_invoice_total;
  v_net:=v_cash*v_gross/v_invoice_total;
  v_fee:=case when v_settlement='PERSONAL_VEHICLE' then v_count*100000::numeric else 0::numeric end;
  if v_net+0.0001<v_fee then raise exception 'Bagian kas bersih lebih kecil dari potongan perusahaan Rp %.',v_fee; end if;
  v_payout:=greatest(0,v_net-v_fee);

  insert into public.expedisi_bru_driver_payouts(
    invoice_id,driver_name,trip_count,invoice_total,gross_share,tax_share,net_cash_share,
    company_fee,payout_amount,paid_on,method,reference,notes,created_by
  ) values(
    p_invoice_id,v_driver,v_count,v_invoice_total,v_gross,v_tax_share,v_net,v_fee,v_payout,
    p_paid_on,nullif(btrim(coalesce(p_method,'')),''),nullif(btrim(coalesce(p_reference,'')), ''),
    nullif(btrim(coalesce(p_notes,'')),''),auth.uid()
  ) returning id into v_id;
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.finance_pay_expedition_driver_payout_v2(p_invoice_id uuid, p_driver_name text, p_paid_on date, p_method text DEFAULT 'TRANSFER'::text, p_reference text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_invoice_total numeric; v_cash numeric; v_tax numeric; v_count integer; v_gross numeric;
  v_tax_share numeric; v_net_share numeric; v_fee numeric; v_payout numeric; v_id uuid;
  v_paid_on date; v_created_at timestamptz; v_settlement_type text; v_driver_name text;
begin
  if not exists(select 1 from public.profiles p where p.user_id=auth.uid()
    and p.active and p.role in ('ADMIN','KEUANGAN')) then raise exception 'Akses ditolak.'; end if;
  if p_paid_on is null then raise exception 'Tanggal pembayaran hak sopir wajib.'; end if;
  if nullif(btrim(coalesce(p_driver_name,'')),'') is null then raise exception 'Sopir wajib dipilih.'; end if;
  if lower(btrim(coalesce(p_driver_name,'')))='arip indirwan' then
    raise exception 'Arip Indirwan menggunakan kendaraan perusahaan; tidak ada pembayaran hak sopir.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('EXPEDITION-DRIVER-PAYOUT:'||p_invoice_id::text||':'||lower(btrim(p_driver_name)),0));

  select d.name,d.settlement_type into v_driver_name,v_settlement_type
  from public.expedition_drivers d where lower(btrim(d.name))=lower(btrim(p_driver_name));
  if not found or v_settlement_type not in ('PERSONAL_VEHICLE','COMPANY_VEHICLE') then
    raise exception 'Skema sopir belum diatur di Master Expedisi.';
  end if;

  select coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric into v_invoice_total
  from public.finance_expedition_invoice_items ii
  join public.finance_expedition_trips t on t.id=ii.trip_id where ii.invoice_id=p_invoice_id;
  if not exists(select 1 from public.finance_expedition_invoices i where i.id=p_invoice_id and i.status='PAID') then
    raise exception 'Invoice belum berstatus PAID.';
  end if;
  select coalesce(sum(amount),0),coalesce(sum(tax_deduction),0),max(paid_on),max(created_at)
    into v_cash,v_tax,v_paid_on,v_created_at
  from public.finance_expedition_payments where invoice_id=p_invoice_id;
  if v_paid_on is null or v_created_at < (select effective_from from public.finance_expedition_settlement_settings where singleton=true) then
    raise exception 'Pembagian ini hanya berlaku untuk penerimaan sejak aturan baru diberlakukan.';
  end if;
  if p_paid_on < v_paid_on then raise exception 'Tanggal pembayaran hak sopir tidak boleh sebelum tanggal penerimaan INV.'; end if;
  select count(*)::integer,coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric
    into v_count,v_gross
  from public.finance_expedition_invoice_items ii
  join public.finance_expedition_trips t on t.id=ii.trip_id
  where ii.invoice_id=p_invoice_id and lower(btrim(t.driver))=lower(btrim(v_driver_name));
  if v_count=0 then raise exception 'Sopir ini tidak memiliki SJ pada INV yang dipilih.'; end if;
  if v_invoice_total<=0 then raise exception 'Total invoice tidak valid.'; end if;
  if exists(select 1 from public.finance_expedition_driver_payouts x
    where x.invoice_id=p_invoice_id and lower(btrim(x.driver_name))=lower(btrim(v_driver_name))) then
    raise exception 'Hak sopir untuk INV ini sudah dibayarkan.';
  end if;

  v_tax_share:=v_tax*v_gross/v_invoice_total;
  v_net_share:=v_cash*v_gross/v_invoice_total;
  v_fee:=case when v_settlement_type='PERSONAL_VEHICLE' then v_count*100000 else 0 end;
  if v_net_share+0.0001<v_fee then
    raise exception 'Bagian kas bersih sopir lebih kecil dari potongan perusahaan Rp %.',v_fee;
  end if;
  v_payout:=greatest(0,v_net_share-v_fee);
  insert into public.finance_expedition_driver_payouts(
    invoice_id,driver_name,trip_count,invoice_total,gross_share,tax_share,net_cash_share,
    company_fee,payout_amount,paid_on,method,reference,notes,created_by
  ) values (
    p_invoice_id,v_driver_name,v_count,v_invoice_total,v_gross,v_tax_share,v_net_share,
    v_fee,v_payout,p_paid_on,nullif(trim(coalesce(p_method,'')),''),
    nullif(trim(coalesce(p_reference,'')),''),nullif(trim(coalesce(p_notes,'')),''),auth.uid()
  ) returning id into v_id;
  return v_id;
end $function$;

alter table public.finance_expedition_driver_payouts add constraint expedition_no_arip_payout check (lower(btrim(coalesce(driver_name,'')))<>'arip indirwan');
alter table public.expedisi_bru_driver_payouts add constraint bru_no_arip_payout check (lower(btrim(coalesce(driver_name,'')))<>'arip indirwan');
