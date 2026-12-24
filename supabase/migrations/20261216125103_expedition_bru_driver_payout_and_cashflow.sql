-- Complete BRU driver settlement: same Master rules, one payout per invoice/driver.
-- Nanang is always personal vehicle; Arip Indirwan is always company vehicle.
create or replace function public.enforce_expedition_named_driver_settlement()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
begin
  if lower(btrim(coalesce(new.name,'')))='nanang' then
    new.settlement_type:='PERSONAL_VEHICLE';
  elsif lower(btrim(coalesce(new.name,'')))='arip indirwan' then
    new.settlement_type:='COMPANY_VEHICLE';
  end if;
  return new;
end;
$$;

update public.expedition_drivers
set settlement_type=case
  when lower(btrim(name))='nanang' then 'PERSONAL_VEHICLE'
  when lower(btrim(name))='arip indirwan' then 'COMPANY_VEHICLE'
  else settlement_type
end,
updated_at=now()
where lower(btrim(name)) in ('nanang','arip indirwan');

drop trigger if exists trg_expedition_named_driver_settlement on public.expedition_drivers;
create trigger trg_expedition_named_driver_settlement
before insert or update of name,settlement_type on public.expedition_drivers
for each row execute function public.enforce_expedition_named_driver_settlement();

create table if not exists public.expedisi_bru_driver_payouts (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.expedisi_bru_invoices(id) on delete restrict,
  driver_name text not null,
  trip_count integer not null check(trip_count>0),
  invoice_total numeric(18,2) not null check(invoice_total>=0),
  gross_share numeric(18,2) not null check(gross_share>=0),
  tax_share numeric(18,2) not null check(tax_share>=0),
  net_cash_share numeric(18,2) not null check(net_cash_share>=0),
  company_fee numeric(18,2) not null check(company_fee>=0),
  payout_amount numeric(18,2) not null check(payout_amount>=0),
  paid_on date not null,
  method text,
  reference text,
  notes text,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
create unique index if not exists expedisi_bru_driver_payout_invoice_driver_uidx
on public.expedisi_bru_driver_payouts(invoice_id,lower(btrim(driver_name)));
create index if not exists expedisi_bru_driver_payout_paid_on_idx
on public.expedisi_bru_driver_payouts(paid_on desc);

alter table public.expedisi_bru_driver_payouts enable row level security;
drop policy if exists expedisi_bru_driver_payout_read on public.expedisi_bru_driver_payouts;
create policy expedisi_bru_driver_payout_read
on public.expedisi_bru_driver_payouts for select to authenticated
using(private.my_bms_role() in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role));
grant select on public.expedisi_bru_driver_payouts to authenticated;
revoke insert,update,delete on public.expedisi_bru_driver_payouts from anon,authenticated;

create or replace function public.finance_expedisi_bru_driver_payout_preview_v1()
returns table(
  invoice_id uuid,invoice_number text,invoice_date date,driver_name text,settlement_type text,
  invoice_total numeric,cash_received numeric,tax_deduction numeric,sj_count integer,
  gross_share numeric,tax_share numeric,net_cash_share numeric,company_fee numeric,
  payout_due numeric,payout_id uuid,payout_paid_on date
)
language plpgsql security definer set search_path=''
as $$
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
    case when d.settlement_type='PERSONAL_VEHICLE' then d.sj_count*100000::numeric else 0::numeric end,
    case when d.settlement_type='PERSONAL_VEHICLE'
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
$$;
revoke all on function public.finance_expedisi_bru_driver_payout_preview_v1() from public,anon;
grant execute on function public.finance_expedisi_bru_driver_payout_preview_v1() to authenticated;

create or replace function public.finance_pay_expedisi_bru_driver_payout_v1(
  p_invoice_id uuid,p_driver_name text,p_paid_on date,p_method text default 'TRANSFER',
  p_reference text default null,p_notes text default null
) returns uuid
language plpgsql security definer set search_path=''
as $$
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
$$;
revoke all on function public.finance_pay_expedisi_bru_driver_payout_v1(uuid,text,date,text,text,text) from public,anon;
grant execute on function public.finance_pay_expedisi_bru_driver_payout_v1(uuid,text,date,text,text,text) to authenticated;

create or replace function public.finance_cashflow_entries_v7()
returns table(txn_date date,txn_type text,source text,amount numeric,barn_id uuid,
  contract_assignment_id uuid,detail text,reference text)
language plpgsql security definer set search_path=''
as $$
begin
  if private.my_bms_role() not in('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role) then
    raise exception 'Akses ditolak.';
  end if;
  return query
  select * from public.finance_cashflow_entries_v6()
  union all
  select p.paid_on,'KELUAR'::text,'BAYAR HAK SOPIR BOUNTY'::text,p.payout_amount,
    null::uuid,null::uuid,concat('INV ',i.invoice_number,' · ',p.driver_name),coalesce(p.reference,'')
  from public.finance_expedition_driver_payouts p
  join public.finance_expedition_invoices i on i.id=p.invoice_id
  union all
  select p.paid_on,'KELUAR'::text,'BAYAR HAK SOPIR BRU'::text,p.payout_amount,
    null::uuid,null::uuid,concat('INV ',i.invoice_number,' · ',p.driver_name),coalesce(p.reference,'')
  from public.expedisi_bru_driver_payouts p
  join public.expedisi_bru_invoices i on i.id=p.invoice_id;
end;
$$;
revoke all on function public.finance_cashflow_entries_v7() from public,anon;
grant execute on function public.finance_cashflow_entries_v7() to authenticated;


-- Include both Bounty and BRU driver payouts in consolidated Expedition P&L.
create or replace function public.finance_expedition_profit_loss_v2()
returns table(
  expedition_revenue numeric,operational_bop numeric,operational_profit numeric,
  maintenance_bop numeric,net_profit numeric,cash_received numeric,receivable numeric
)
language sql security definer set search_path=''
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
    from public.expedisi_bru_invoices i where i.status in ('TERBIT','LUNAS')
  ),
  operational as (
    select coalesce(sum(b.amount),0)::numeric amount
    from public.finance_expedition_bop b
    where b.category not in ('SERVIS','BAN','PAJAK_KENDARAAN','PERBAIKAN')
  ),
  maintenance as (
    select coalesce(sum(m.amount),0)::numeric amount from public.finance_expedition_maintenance m
  ),
  paid as (
    select (coalesce((select sum(p.amount) from public.finance_expedition_payments p),0)
      +coalesce((select sum(p.amount) from public.expedisi_bru_payments p),0))::numeric amount
  ),
  tax as (
    select (coalesce((select sum(p.tax_deduction) from public.finance_expedition_payments p),0)
      +coalesce((select sum(p.tax_deduction) from public.expedisi_bru_payments p),0))::numeric amount
  ),
  driver_payout as (
    -- Akrual hak sopir timbul ketika INV lunas; jangan menunggu transfer payout.
    -- Preview menghitung seluruh hak per INV/sopir dan tidak menggandakan pembayaran aktual.
    select (coalesce((select sum(p.payout_due) from public.finance_expedition_driver_payout_preview_v2() p),0)
      +coalesce((select sum(p.payout_due) from public.finance_expedisi_bru_driver_payout_preview_v1() p),0))::numeric amount
  ),
  bounty_receivable as (
    select coalesce(sum(greatest(0,gross.total-coalesce(pay.settled,0))),0)::numeric amount
    from (
      select i.id,coalesce(sum(t.trip_price+t.additional-t.deduction),0)::numeric total
      from public.finance_expedition_invoices i
      join public.finance_expedition_invoice_items ii on ii.invoice_id=i.id
      join public.finance_expedition_trips t on t.id=ii.trip_id
      where i.status in ('ISSUED','PAID') group by i.id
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
  select (bounty_revenue.amount+bru_revenue.amount)::numeric,
    operational.amount,
    (bounty_revenue.amount+bru_revenue.amount-tax.amount-operational.amount)::numeric,
    maintenance.amount,
    (bounty_revenue.amount+bru_revenue.amount-tax.amount-operational.amount-maintenance.amount-driver_payout.amount)::numeric,
    paid.amount,(greatest(0,bounty_receivable.amount)+bru_receivable.amount)::numeric
  from bounty_revenue,bru_revenue,operational,maintenance,paid,tax,driver_payout,bounty_receivable,bru_receivable
  where private.my_bms_role() in ('ADMIN'::public.bms_role,'KEUANGAN'::public.bms_role,'OWNER'::public.bms_role);
$$;
revoke execute on function public.finance_expedition_profit_loss_v2() from public,anon;
grant execute on function public.finance_expedition_profit_loss_v2() to authenticated;
