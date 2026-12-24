-- Owner clarification: Cirebon remains fixed Rp1,000,000 per trip.
UPDATE public.expedition_routes SET tariff_per_kg=NULL, tariff_per_kg_from=NULL
WHERE code='RTE-001' AND route_name='Cirebon-Majalengka' AND default_trip_price=1000000;
