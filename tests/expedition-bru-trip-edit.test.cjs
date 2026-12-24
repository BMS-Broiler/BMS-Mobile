const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');

const bru=fs.readFileSync(path.join(__dirname,'../modules/bms-expedition-bru.js'),'utf8');
const migration=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261215053843_fix_bru_trip_edit_permissions.sql'),'utf8');

test('Edit Surat Jalan BRU has column-level update grants for every edited field',()=>{
  for(const column of [
    'trip_date','sj_number','driver_name','vehicle_number','cargo_name','quantity',
    'last_area_id','area_name_snapshot','tariff_code_snapshot','tariff_amount_snapshot',
    'notes','updated_at','vehicle_id','tariff_per_kg_snapshot',
    'billable_weight_kg_snapshot','destination_names_snapshot','base_tariff_per_kg_snapshot'
  ]) assert.match(migration,new RegExp('\\b'+column+'\\b'));
  assert.match(bru,/db\.from\('expedisi_bru_trips'\)\.update\(payload\)\.eq\('id',editTrip\.id\)/);
});
