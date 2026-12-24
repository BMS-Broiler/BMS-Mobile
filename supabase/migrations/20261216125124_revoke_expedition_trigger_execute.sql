-- Trigger-only helper; do not expose it as an RPC endpoint.
revoke all on function public.enforce_expedition_named_driver_settlement() from public,anon,authenticated;
