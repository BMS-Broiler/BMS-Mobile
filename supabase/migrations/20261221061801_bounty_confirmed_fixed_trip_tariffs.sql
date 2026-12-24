-- Owner confirmed both Bounty routes use fixed trip prices (21 December 2026).
-- Correct only the two owner-approved unbilled trips. Leave all other trip fares, BOP and settlements intact.
DO $$
DECLARE v_count integer;
BEGIN
 UPDATE public.expedition_routes
 SET default_trip_price=CASE code WHEN 'RTE-001' THEN 1056000 WHEN 'RTE-002' THEN 1267000 END,
     tariff_per_kg=NULL,tariff_per_kg_from=NULL
 WHERE (code='RTE-001' AND route_name='Cirebon-Majalengka') OR (code='RTE-002' AND route_name='Indramayu-Majalengka');
 GET DIAGNOSTICS v_count=ROW_COUNT;
 IF v_count<>2 THEN RAISE EXCEPTION 'Expected two Bounty routes'; END IF;

 UPDATE public.finance_expedition_trips t
 SET trip_price=1267000,tariff_per_kg_snapshot=NULL,billable_weight_kg_snapshot=NULL
 WHERE t.trip_date=DATE '2026-12-19' AND t.zone='Indramayu-Majalengka'
 AND ((t.mts_sj='121133' AND t.driver='Arip Indirwan') OR (t.mts_sj='121134' AND t.driver='Nanang'))
 AND t.trip_price=1264000 AND t.tariff_per_kg_snapshot=158 AND t.billable_weight_kg_snapshot=8000
 AND NOT EXISTS (SELECT 1 FROM public.finance_expedition_invoice_items i WHERE i.trip_id=t.id);
 GET DIAGNOSTICS v_count=ROW_COUNT;
 IF v_count<>2 THEN RAISE EXCEPTION 'Expected exactly two approved unbilled trips'; END IF;
END $$;
