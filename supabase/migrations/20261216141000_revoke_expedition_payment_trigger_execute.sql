-- Trigger-only integrity functions must not be callable as PostgREST RPCs.
revoke all on function public.finance_validate_expedition_payment_2pct_v1() from public,anon,authenticated;
revoke all on function public.expedisi_bru_validate_full_payment() from public,anon,authenticated;
