-- Qualify the Expedition P&L fields to avoid PL/pgSQL OUT-column ambiguity.
create or replace function public.finance_company_profit_loss_v2()
returns table(
  kandang_operational_profit numeric,
  maintenance_long_term numeric,
  kandang_net_profit numeric,
  expedition_revenue numeric,
  expedition_bop numeric,
  expedition_profit_loss numeric,
  bop_umum numeric,
  company_profit_loss numeric
)
language plpgsql security definer set search_path=''
as $$
begin
 if not exists(select 1 from public.profiles p where p.user_id=auth.uid() and p.active and p.role in ('ADMIN','KEUANGAN','OWNER')) then
  raise exception 'Akses ditolak.';
 end if;
 return query
 with eligible as (
  select c.* from public.finance_cycle_profit_loss_v2() c
  join public.logistics_contract_assignments a on a.id=c.contract_assignment_id
  where not c.active
    and ((a.cycle_type='MANDIRI' and exists(
      select 1 from public.production_mandiri_final mf
      where mf.contract_assignment_id=c.contract_assignment_id
        and mf.harvest_value is not null and mf.sapronak_cost is not null
    )) or (a.cycle_type<>'MANDIRI' and exists(
      select 1 from public.rhpp_real rr where rr.contract_assignment_id=c.contract_assignment_id
    )))
 ), k as (
  select coalesce(sum(laba_operasional_produksi),0)::numeric operational,
    coalesce(sum(perawatan_jangka_panjang),0)::numeric maintenance,
    coalesce(sum(laba_bersih_akhir),0)::numeric net
  from eligible
 ), e as (
  select x.expedition_revenue,
    (x.operational_bop+x.maintenance_bop)::numeric expedition_bop,
    x.net_profit::numeric expedition_profit_loss
  from public.finance_expedition_profit_loss_v2() x
 ), u as (
  select coalesce(sum(amount),0)::numeric amount from public.bop_outside
 )
 select k.operational,k.maintenance,k.net,e.expedition_revenue,e.expedition_bop,
   e.expedition_profit_loss,u.amount,k.net+e.expedition_profit_loss-u.amount
 from k,e,u;
end $$;
revoke execute on function public.finance_company_profit_loss_v2() from public,anon;
grant execute on function public.finance_company_profit_loss_v2() to authenticated;
