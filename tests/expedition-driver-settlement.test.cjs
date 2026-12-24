const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const source=fs.readFileSync(path.join(__dirname,'../modules/bms-expedition-reports.js'),'utf8'),ctx=vm.createContext({});vm.runInContext(source,ctx);

test('kendaraan pribadi mengikuti Master: potongan perusahaan Rp100.000 per trip',()=>{
  const m=ctx.expeditionDriverSettlementModel({
    driverName:'Sopir Pribadi',settlementType:'PERSONAL_VEHICLE',
    invoiceTotal:3000000,cashReceived:2850000,taxDeduction:150000,
    trips:[
      {driver:'Sopir Pribadi',trip_price:700000,additional:0,deduction:0},
      {driver:'Sopir Perusahaan',trip_price:1000000,additional:0,deduction:0},
      {driver:'Sopir Pribadi',trip_price:800000,additional:0,deduction:0},
      {driver:'Sopir Perusahaan',trip_price:500000,additional:0,deduction:0}
    ]
  });
  assert.equal(m.sjCount,2);
  assert.equal(m.grossShare,1500000);
  assert.equal(m.taxShare,75000);
  assert.equal(m.netCashShare,1425000);
  assert.equal(m.companyFee,200000);
  assert.equal(m.companyRetained,200000);
  assert.equal(m.payoutDue,1225000);
  assert.equal(m.valid,true);
});

test('Arip: seluruh kas bersih menjadi hak perusahaan dan hak sopir nol',()=>{
  const m=ctx.expeditionDriverSettlementModel({
    driverName:'Arip Indirwan',settlementType:'COMPANY_VEHICLE',
    invoiceTotal:1000000,cashReceived:950000,taxDeduction:50000,
    trips:[{driver:'Arip Indirwan',trip_price:1000000}]
  });
  assert.equal(m.sjCount,1);
  assert.equal(m.grossShare,1000000);
  assert.equal(m.taxShare,50000);
  assert.equal(m.netCashShare,950000);
  assert.equal(m.companyFee,950000);
  assert.equal(m.companyRetained,950000);
  assert.equal(m.payoutDue,0);
  assert.equal(m.valid,true);
});

test('aturan mengikuti jenis kendaraan pada Master, bukan nama sopir',()=>{
  const personal=ctx.expeditionDriverSettlementModel({
    driverName:'Nama Baru',settlementType:'PERSONAL_VEHICLE',invoiceTotal:500000,
    cashReceived:450000,taxDeduction:50000,trips:[{driver:'Nama Baru',trip_price:500000}]
  });
  const company=ctx.expeditionDriverSettlementModel({
    driverName:'Nanang',settlementType:'COMPANY_VEHICLE',invoiceTotal:500000,
    cashReceived:450000,taxDeduction:50000,trips:[{driver:'Nanang',trip_price:500000}]
  });
  assert.equal(personal.companyFee,100000);
  assert.equal(personal.payoutDue,350000);
  assert.equal(company.companyFee,0);
  assert.equal(company.payoutDue,450000);
});

test('payout kendaraan pribadi ditolak bila bagian kas bersih kurang dari potongan per trip',()=>{
  const m=ctx.expeditionDriverSettlementModel({
    driverName:'Sopir Pribadi',settlementType:'PERSONAL_VEHICLE',
    invoiceTotal:1000000,cashReceived:50000,taxDeduction:950000,
    trips:[{driver:'Sopir Pribadi',trip_price:1000000}]
  });
  assert.equal(m.valid,false);
  assert.equal(m.payoutDue,0);
});

test('sopir tanpa skema Master tidak diberi hak otomatis',()=>{
  const m=ctx.expeditionDriverSettlementModel({
    driverName:'Sopir Baru',settlementType:'UNCONFIGURED',
    invoiceTotal:1000000,cashReceived:950000,taxDeduction:50000,
    trips:[{driver:'Sopir Baru',trip_price:1000000}]
  });
  assert.equal(m.valid,false);
  assert.equal(m.payoutDue,0);
});

test('Arip exception does not change the settlement of another company-vehicle driver',()=>{
  const m=ctx.expeditionDriverSettlementModel({
    driverName:'Sopir Lain',settlementType:'COMPANY_VEHICLE',invoiceTotal:1000000,
    cashReceived:980000,taxDeduction:20000,trips:[{driver:'Sopir Lain',trip_price:1000000}]
  });
  assert.equal(m.payoutDue,980000);
  assert.equal(m.companyRetained,0);
});

test('Owner-approved migration removes Arip payout from both previews and blocks writes',()=>{
  const sql=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261220011538_expedition_arip_company_revenue.sql'),'utf8');
  assert.match(sql,/lower\(btrim\(d\.driver\)\)='arip indirwan' then 0::numeric/);
  assert.match(sql,/lower\(btrim\(d\.driver_name\)\)='arip indirwan' then 0::numeric/);
  assert.match(sql,/lower\(btrim\(a\.driver\)\)='arip indirwan' then a\.net_cash_share/);
  assert.equal((sql.match(/raise exception 'Arip Indirwan menggunakan kendaraan perusahaan; tidak ada pembayaran hak sopir\.'/g)||[]).length,2);
  assert.match(sql,/constraint expedition_no_arip_payout check/);
  assert.match(sql,/constraint bru_no_arip_payout check/);
});

test('two MTS documents in one Bounty trip count one private fee, no flat fee for Arip',()=>{
  const trip={driver:'Nanang',trip_price:1300000,mts_sj:'121133 / 121134'};
  const common={invoiceTotal:1300000,cashReceived:1274000,taxDeduction:26000};
  const privateResult=ctx.expeditionDriverSettlementModel({...common,driverName:'Nanang',settlementType:'PERSONAL_VEHICLE',trips:[trip]});
  assert.equal(privateResult.sjCount,1);
  assert.equal(privateResult.companyFee,100000);
  assert.equal(privateResult.payoutDue,1174000);
  const company=ctx.expeditionDriverSettlementModel({...common,driverName:'Arip Indirwan',settlementType:'COMPANY_VEHICLE',trips:[{...trip,driver:'Arip Indirwan'}]});
  assert.equal(company.sjCount,1);
  assert.equal(company.companyRetained,1274000);
  assert.equal(company.payoutDue,0);
});
