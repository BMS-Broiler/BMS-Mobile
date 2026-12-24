const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const source=fs.readFileSync(path.join(__dirname,'../modules/bms-finance.js'),'utf8');
const navigation=fs.readFileSync(path.join(__dirname,'../main-2321.js'),'utf8');
const dispatch=fs.readFileSync(path.join(__dirname,'../modules/bms-admin.js'),'utf8');

test('Invoice PDF restores original table colors and keeps left alignment and print colors',()=>{
  assert.ok(source.includes('print-color-adjust:exact!important'));
  assert.ok(source.includes('background:#2f86bd!important;background-color:#2f86bd!important;color:#fff!important'));
  assert.ok(source.includes('background:#f7f7f7!important'));
  assert.ok(source.includes('background:#fff!important'));
  assert.ok(source.includes('border-bottom:1px solid #ddd'));
  assert.doesNotMatch(source,/#174f73|#dcebf7|#f7fafd|bgcolor=/);
  assert.ok(source.includes('text-align:left!important'));
  assert.ok(source.includes('vertical-align:top;text-align:left!important;text-align-last:left!important'));
});



test('Rincian Hak Sopir memiliki menu Keuangan tersendiri dan membuka halaman khusus',()=>{
  assert.match(navigation,/rincian_hak_sopir:'Rincian Bagian Mitra'/);
  assert.match(navigation,/subgroup\('Expedisi',expeditionItems\)/);
  assert.match(dispatch,/tab==='rincian_hak_sopir'\)return financeExpeditionDriverRightsPage\(\)/);
  assert.match(source,/async function financeExpeditionDriverRightsPage\(\)/);
});

test('Rincian Hak menampilkan INV Bounty yang sudah dibuat, termasuk belum lunas',()=>{
  assert.match(source,/for\(const inv of reportInvoices\.filter\(x=>x\.status!=='VOID'\)\)/);
  assert.doesNotMatch(source,/if\(!inv\|\|inv\.status!=='PAID'\)continue/);
  assert.match(source,/MENUNGGU PEMBAYARAN/);
  assert.match(source,/Menunggu pembayaran/);
});

test('Pajak dan kas bersih dibagi proporsional setelah INV dibayar',()=>{
  assert.match(source,/const ratio=gross\/invoiceGross/);
  assert.match(source,/const tax=isPaid&&gross>0\?invoiceTax\*ratio:null/);
  assert.match(source,/const net=isPaid&&gross>0\?invoiceCash\*ratio:null/);
});

test('Hak sopir mengikuti Master kecuali aturan khusus Arip dari Owner',()=>{
  assert.match(source,/db\.from\('expedition_drivers'\)\.select\('id,code,name,settlement_type'\)/);
  assert.match(source,/const driverSettlementType=name=>driverMasters\.find/);
  assert.match(source,/const personal=settlementType==='PERSONAL_VEHICLE',companyVehicle=settlementType==='COMPANY_VEHICLE'/);
  assert.match(source,/const driverRight=companyOnly\?0:isPaid&&personal\?Math\.max\(0,net-100000\):isPaid&&companyVehicle\?net:null/);
  assert.match(source,/MASTER SOPIR BELUM DIATUR/);
  assert.match(source,/Bounty: skema mengikuti Master Sopir/);
  assert.match(source,/const companyOnly=driver\.trim\(\)\.toLowerCase\(\)==='arip indirwan'/);
});

test('Pembayaran hak sopir tersedia untuk semua skema Master melalui RPC generik',()=>{
  assert.match(source,/finance_expedition_driver_payout_preview_v2/);
  assert.match(source,/finance_pay_expedition_driver_payout_v2/);
  assert.match(source,/p_driver_name:driverName/);
  assert.match(source,/Pilih INV dan sopir yang belum dibayar/);
  assert.match(source,/Skema Master:/);
});

test('Rincian Hak per SJ menampilkan potongan pajak, hak perusahaan, hak sopir, dan status',()=>{
  assert.match(source,/Pajak Dipotong/);
  assert.match(source,/Bagian Perusahaan/);
  assert.match(source,/Bagian Mitra/);
  assert.match(source,/DIBAYAR/);
});

test('Penerimaan Bounty menampilkan pajak otomatis dan laporan penerimaan memisahkan kas dengan pajak',()=>{
  assert.match(source,/fxPaymentTaxPreview/);
  assert.match(source,/Potongan Pajak \(otomatis\)/);
  assert.match(source,/tax_deduction\|\|0/);
  assert.match(source,/Total Pajak Dipotong/);
});

test('Rincian Hak juga memasukkan setiap SJ dari INV BRU dengan sumber data dan kolom BRU tersendiri',()=>{
  assert.match(source,/for\(const inv of reportBruInvoices\.filter/);
  assert.match(source,/bruTripIdsForInvoice\(inv\.id\)/);
  assert.match(source,/source:'BRU'/);
  assert.match(source,/x\.trip\.sj_number/);
  assert.match(source,/x\.trip\.area_name_snapshot/);
  assert.match(source,/const settlementType=driver\.toLowerCase\(\)==='nanang'\?'PERSONAL_VEHICLE':driverSettlementType\(driver\)/);
  assert.match(source,/const company=companyOnly\?net:personal\?100000:companyVehicle\?0:null/);
  assert.match(source,/const driverRight=companyOnly\?0:isPaid&&personal\?Math\.max\(0,net-100000\):isPaid&&companyVehicle\?net:null/);
  assert.match(source,/MASTER SOPIR BELUM DIATUR/);
  assert.match(source,/x\.source==='BRU'/);
});

test('Baris SJ Bounty diberi sumber BOUNTY agar sopir seperti Nanang muncul pada pilihan INV',()=>{
  assert.match(source,/hakPerSjRows\.push\(\{source:'BOUNTY',invoice:inv,trip,driver,settlementType,gross,tax,net,company,driverRight,status,paidOn:payout\?\.paid_on\|\|null\}\)/);
  assert.match(source,/selectedFlowRows=selectedFlowInvoice\?hakPerSjRows\.filter\(x=>x\.source===selectedFlowInvoice\.source&&x\.invoice\.id===selectedFlowInvoice\.invoice\.id\)/);
});

test('Laporan Per Sopir memakai alur pilih INV, buka rincian, lalu pilih sopir',()=>{
  assert.match(source,/__fxDriverReportFlow/);
  assert.match(source,/fxDriverFlowInvoice/);
  assert.match(source,/fxDriverFlowOpen/);
  assert.match(source,/fxDriverFlowDriver/);
  assert.match(source,/selectedFlowRows=selectedFlowInvoice\?hakPerSjRows\.filter/);
  assert.match(source,/selectedFlowReportRows=selectedFlowRows\.filter\(x=>checkedFlowDrivers\.includes\(x\.driver\)\)/);
  assert.match(source,/BRU: mengikuti Master Sopir\. Kendaraan pribadi dipotong Rp100\.000 per trip; Arip Indirwan tidak menerima bagian mitra; seluruh kas bersihnya menjadi bagian perusahaan\./);
});


test('Laba Rugi Global menampilkan laba bersih Expedisi dan tidak menghitung ganda perawatan',async()=>{
  const vm=require('node:vm');
  const globalPage=source.slice(source.indexOf('async function financeGlobalProfitLossPage(){'),source.indexOf('async function financeReportPage(){'));
  const fmt=n=>new Intl.NumberFormat('id-ID').format(n);
  for(const net of [12478920,-500000,0])for(const rhppEntered of [false,true]){
    const maintenance=12119000,barnProfit=20000000,barnMaintenance=2000000,office=1000000,other=500000;
    const pendingCost=325984780,realAmount=rhppEntered?400000000:0;
    const fixtures={
      finance_cycle_profit_loss_v2:[{contract_assignment_id:'A',active:false,laba_operasional_produksi:barnProfit},{contract_assignment_id:'OLD',active:false,laba_operasional_produksi:999999},{contract_assignment_id:'PENDING',active:false,bop_produksi:310004780,sapronak_luar:14700000,tambah_daging:1280000,rhpp_real:realAmount,rhpp_system:999999999,laba_operasional_produksi:realAmount-pendingCost},{contract_assignment_id:'ACTIVE',active:true,bop_produksi:30800255,rhpp_real:0,laba_operasional_produksi:-30800255}],
      rhpp_real:rhppEntered?[{contract_assignment_id:'PENDING'}]:[],
      finance_expedition_profit_loss_period_v1:[{expedition_revenue:67862000,operational_bop:33005000,operational_profit:33788980,maintenance_bop:maintenance,net_profit:net}],
      logistics_contract_assignments:[{id:'A',cycle_type:'MANDIRI',start_date:'2026-04-27'},{id:'OLD',cycle_type:'MANDIRI',start_date:'2026-04-26'},{id:'PENDING',cycle_type:'MITRA',start_date:'2026-08-18'},{id:'ACTIVE',cycle_type:'MITRA',start_date:'2026-12-02'}],
      finance_expedition_maintenance:[{incurred_on:'2026-04-27',category:'SERVIS',amount:10430000},{incurred_on:'2026-04-27',category:'PAJAK_KENDARAAN',amount:1689000},{incurred_on:'2026-04-26',category:'ARSIP',amount:31743000}],
      barn_maintenance_costs:[{incurred_on:'2026-04-27',category:'KANDANG',amount:barnMaintenance},{incurred_on:'2026-04-26',category:'ARSIP',amount:6962600}],
      bop_outside:[{incurred_on:'2026-04-27',expense_scope:'KANTOR',category:'LISTRIK',amount:office},{incurred_on:'2026-04-30',expense_scope:'UMUM',category:'LAINNYA',amount:other},{incurred_on:'2026-04-26',expense_scope:'UMUM',category:'ARSIP',amount:22722085}]
    };
    const result=key=>({data:fixtures[key]||[],error:null});
    let html='';
    const context=vm.createContext({
      EXPEDITION_ACTIVE_PERIOD_FROM:'2026-04-27',prodNum:n=>Number(n)||0,prodFmt:fmt,esc:String,
      loadGlobalExpeditionPersonalSplit:async()=>({gross:13705000,tax:205940,rights:9191060,fee:900000,sj:9,pendingSj:3,unclassified:0}),
      db:{rpc:(key,args)=>{if(key==='finance_expedition_profit_loss_period_v1')assert.equal(args.p_from,'2026-04-27');return Promise.resolve(result(key));},
        from:key=>({select:()=>Object.assign(Promise.resolve(result(key)),{is:()=>Promise.resolve(result(key))})})},
      assignmentIdentity:(_a,_b,_c,a)=>a.id==='A'?'Randegan':a.id,layout:s=>{html=s;},document:{getElementById:()=>null},msg:s=>assert.fail(s)
    });
    await vm.runInContext(globalPage+';financeGlobalProfitLossPage()',context);
    const row=(label,value)=>'<tr><td>'+label+'</td><td>'+value+'</td></tr>';
    const truckNet=net-13705000+205940+9191060;
    const totalExp=truckNet+900000;
    assert.ok(html.includes('<span>Laba Bersih Expedisi</span><strong>Rp '+fmt(totalExp)+'</strong>'));
    assert.ok(html.includes(row('Pendapatan Truk Perusahaan','Rp '+fmt(54157000))));
    assert.ok(html.includes(row('Pendapatan Jasa (9 Trip)','Rp '+fmt(900000))));
    assert.ok(html.includes(row('<strong>Total Pendapatan</strong>','<strong>Rp '+fmt(55057000)+'</strong>')));
    assert.ok(html.includes(row('Potongan Pajak','Rp '+fmt(-862080))));
    assert.ok(html.includes(row('BOP Expedisi','Rp '+fmt(-33005000))));
    const companyRights=33788980-maintenance-net-9191060;
    if(companyRights)assert.ok(html.includes(row('Imbalan Sopir Truk Perusahaan','Rp '+fmt(-companyRights))));
    else assert.doesNotMatch(html,/Imbalan Sopir Truk Perusahaan/);
    assert.match(html,/3 trip kendaraan pribadi belum lunas/);
    assert.ok(html.includes(row('<strong>Laba Bersih Expedisi</strong>','<strong>Rp '+fmt(totalExp)+'</strong>')));
    assert.ok(html.includes(row('Laba Bersih Expedisi','Rp '+fmt(totalExp))));
    assert.ok(html.includes(row('Servis Kendaraan','Rp '+fmt(-10430000))));
    assert.ok(html.includes(row('Pajak Kendaraan','Rp '+fmt(-1689000))));
    assert.equal(totalExp,55057000-862080-33005000-companyRights-maintenance);
    assert.ok(html.includes(row('<strong>Total Biaya Global</strong>','<strong>Rp '+fmt(barnMaintenance+office+other)+'</strong>')));
    const expectedTotal=barnProfit-pendingCost+realAmount+truckNet+900000-(barnMaintenance+office+other);
    assert.ok(html.includes(row('<strong>LABA/RUGI GLOBAL'+(rhppEntered?'':' (SEMENTARA)')+'</strong>','<strong>Rp '+fmt(expectedTotal)+'</strong>')));
    assert.ok(html.includes(row('RHPP Real Mitra','Rp '+fmt(realAmount))));
    assert.ok(html.includes(row('Total BOP Produksi','Rp '+fmt(310004780))));
    assert.doesNotMatch(html,/999\.999\.999|ACTIVE/);
    if(rhppEntered)assert.doesNotMatch(html,/RHPP Real belum lengkap|Belum input/);
    else{assert.match(html,/1 siklus selesai belum diinput/);assert.match(html,/Biaya aktual Rp 325\.984\.780/);assert.match(html,/Belum input/);}
    assert.ok(html.includes('Randegan'));
    assert.ok(html.indexOf('Servis Kendaraan')<html.indexOf('3. Biaya Global'));
    assert.doesNotMatch(html,/Rincian Perawatan Expedisi|Pendapatan Lain Expedisi|Laba setelah pajak/);
    assert.doesNotMatch(html,/ARSIP/);
  }
});

test('Global separates personal truck gross and allocated tax, counts only paid company fees',()=>{
  const vm=require('node:vm');
  const helper=source.slice(source.indexOf('function globalExpeditionPersonalSplit('),source.indexOf('async function loadGlobalExpeditionPersonalSplit('));
  const ctx=vm.createContext({prodNum:n=>Number(n)||0});
  vm.runInContext(helper,ctx);
  const drivers=[{name:'Nanang',settlement_type:'PERSONAL_VEHICLE'},{name:'Arip Indirwan',settlement_type:'COMPANY_VEHICLE'}];
  const vehicles=[{plate_number:'B 9267 TJ',ownership_type:'PERSONAL'},{plate_number:'D 9399 UA',ownership_type:'COMPANY'}];
  const data={drivers,vehicles,sources:[
    {valid:['ISSUED','PAID'],paid:'PAID',
      invoices:[{id:'paid',status:'PAID',invoice_date:'2026-12-01'},{id:'open',status:'ISSUED',invoice_date:'2026-12-20'},{id:'old',status:'PAID',invoice_date:'2026-04-26'}],
      items:[{invoice_id:'paid',trip_id:'personal'},{invoice_id:'paid',trip_id:'company'},{invoice_id:'paid',trip_id:'historical'},{invoice_id:'open',trip_id:'openPersonal'},{invoice_id:'old',trip_id:'oldPersonal'}],
      trips:[{id:'personal',driver:'Nanang',vehicle:'B 9267 TJ',trip_price:1000000},{id:'company',driver:'Arip Indirwan',vehicle:'D 9399 UA',trip_price:1000000},{id:'historical',vehicle:'D 9399 UA',trip_price:500000},{id:'openPersonal',driver:'Nanang',trip_price:1200000},{id:'oldPersonal',driver:'Nanang',trip_price:600000}],
      payments:[{invoice_id:'paid',paid_on:'2026-12-01',tax_deduction:50000},{invoice_id:'old',paid_on:'2026-04-26',tax_deduction:12000}],
      shares:[{driver_name:'Nanang',invoice_date:'2026-12-01',sj_count:1,company_fee:100000,payout_due:880000},{driver_name:'Arip Indirwan',invoice_date:'2026-12-01',sj_count:1,company_fee:980000,payout_due:0}]},
    {bru:true,valid:['TERBIT','LUNAS'],paid:'LUNAS',invoices:[{id:'bru',status:'LUNAS',invoice_date:'2026-12-19',total_amount:500000}],
      items:[{invoice_id:'bru',trip_id:'b',amount:500000}],trips:[{id:'b',driver_name:'NANANG',vehicle_number:'B 9267 TJ'}],
      payments:[{invoice_id:'bru',paid_on:'2026-12-19',tax_deduction:10000}],shares:[{driver_name:'NANANG',settlement_type:'PERSONAL_VEHICLE',invoice_date:'2026-12-19',sj_count:1,company_fee:100000,payout_due:390000}]}
  ]};
  const r=ctx.globalExpeditionPersonalSplit(data,'2026-04-27');
  assert.deepEqual(JSON.parse(JSON.stringify(r)),{gross:2700000,tax:30000,rights:1270000,fee:200000,sj:2,pendingSj:1,unclassified:0});
});

test('SQL settlement menghitung hak berdasarkan Master dan mendukung pembayaran per sopir',()=>{
  const migration=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261215160000_expedition_driver_master_settlement_v2.sql'),'utf8');
  assert.match(migration,/left join public\.expedition_drivers d on lower\(btrim\(d\.name\)\)=lower\(btrim\(t\.driver\)\)/);
  assert.match(migration,/d\.settlement_type='PERSONAL_VEHICLE'/);
  assert.match(migration,/d\.settlement_type='COMPANY_VEHICLE'/);
  assert.match(migration,/finance_expedition_driver_payout_preview_v2/);
  assert.match(migration,/finance_pay_expedition_driver_payout_v2/);
  assert.match(migration,/p_driver_name text/);
});


test('BRU memiliki preview dan pembayaran hak sopir yang tersambung ke laporan dan Arus Kas',()=>{
  assert.match(source,/finance_expedisi_bru_driver_payout_preview_v1/);
  assert.match(source,/finance_pay_expedisi_bru_driver_payout_v1/);
  assert.match(source,/bruDriverPayoutForm/);
  assert.match(source,/reportBruDriverShares/);
  assert.match(source,/driverPayoutDueTotal=reportDriverShares\.reduce[\s\S]*reportBruDriverShares\.reduce/);
  assert.match(source,/finance_cashflow_entries_v7/);
  assert.match(source,/source:'BRU',payout_amount:p\.payout_due,paid_on:p\.payout_paid_on/);
  assert.match(source,/reportPayouts\.forEach\(x=>\{const inv=x\.source==='BRU'\?bruInvoiceById\(x\.invoice_id\):invoiceById\(x\.invoice_id\)/);
});

test('Migrasi payout BRU memakai aturan Nanang dan Arip serta mengunci pembayaran ganda',()=>{
  const migration=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261216125103_expedition_bru_driver_payout_and_cashflow.sql'),'utf8');
  assert.match(migration,/expedisi_bru_driver_payouts/);
  assert.match(migration,/create unique index if not exists expedisi_bru_driver_payout_invoice_driver_uidx/);
  assert.match(migration,/lower\(btrim\(coalesce\(new\.name,''\)\)\)='nanang'[\s\S]*PERSONAL_VEHICLE/);
  assert.match(migration,/lower\(btrim\(coalesce\(new\.name,''\)\)\)='arip indirwan'[\s\S]*COMPANY_VEHICLE/);
  assert.match(migration,/finance_pay_expedisi_bru_driver_payout_v1/);
  assert.match(migration,/finance_cashflow_entries_v7/);
  assert.match(migration,/BAYAR HAK SOPIR BRU/);
  assert.match(migration,/public\.expedisi_bru_driver_payouts p/);
});

test('P&L mengakru hak sopir Bounty dan BRU saat INV lunas, bukan hanya setelah transfer payout',()=>{
  const migration=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261216125103_expedition_bru_driver_payout_and_cashflow.sql'),'utf8');
  assert.match(migration,/sum\(p\.payout_due\) from public\.finance_expedition_driver_payout_preview_v2/);
  assert.match(migration,/sum\(p\.payout_due\) from public\.finance_expedisi_bru_driver_payout_preview_v1/);
  assert.match(migration,/Akrual hak sopir timbul ketika INV lunas/);
});


test('Arus Kas v7 tidak menggandakan payout Bounty yang sudah tercatat pada v6',()=>{
  const migration=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261216125955_fix_duplicate_bounty_payout_cashflow.sql'),'utf8');
  assert.match(migration,/select \* from public\.finance_cashflow_entries_v6\(\)/);
  assert.match(migration,/BAYAR HAK SOPIR BRU/);
  assert.doesNotMatch(migration,/BAYAR HAK SOPIR BOUNTY/);
});

test('Laba Rugi splits private vehicle company fee within total revenue without changing profit',()=>{
  assert.match(source,/\.\.\.reportDriverShares\.filter\(x=>driverSettlementType\(x\.driver_name\)==='PERSONAL_VEHICLE'\)/);
  assert.match(source,/\.\.\.reportBruDriverShares\.filter\(x=>x\.settlement_type==='PERSONAL_VEHICLE'\)/);
  assert.match(source,/const personalCompanyFeeTotal=personalCompanyFeeRows\.reduce\(\(n,x\)=>n\+prodNum\(x\.company_fee\),0\)/);
  assert.match(source,/const expeditionRevenueExcludingCompanyFee=revenueTotal-personalCompanyFeeTotal;/);
  assert.match(source,/Pendapatan Jasa \(/);
  assert.match(source,/Total Pendapatan/);
  assert.match(source,/Bagian Mitra \(Akrual\)/);
  assert.doesNotMatch(source,/Hak Nanang \(Akrual\)/);
  assert.match(source,/const netProfit=operationalProfit-maintenanceTotal-driverPayoutDueTotal;/);
});

test('Shared period starts April 27 for global businesses and costs, preserving archived data',()=>{
  assert.match(source,/EXPEDITION_ACTIVE_PERIOD_FROM='2026-04-27'/);
  assert.match(source,/db\.rpc\('finance_expedition_profit_loss_period_v1',\{p_from:EXPEDITION_ACTIVE_PERIOD_FROM\}\)/);
  assert.match(source,/const inActivePeriod=x=>String\(x\.incurred_on\|\|''\)>=EXPEDITION_ACTIVE_PERIOD_FROM/);
  assert.match(source,/const expMaint=\(mr\.data\|\|\[\]\)\.filter\(inActivePeriod\),bopUmumRows=\(gr\.data\|\|\[\]\)\.filter\(inActivePeriod\),barnMaintRows=\(kmr\.data\|\|\[\]\)\.filter\(inActivePeriod\)/);
  const sql=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261221031003_expedition_profit_loss_period_closing.sql'),'utf8');
  assert.match(sql,/finance_expedition_profit_loss_period_v1\(p_from date\)/);
  assert.match(sql,/i\.invoice_date>=p_from/);
  assert.match(sql,/b\.incurred_on>=p_from/);
  assert.match(sql,/m\.incurred_on>=p_from/);
  assert.match(sql,/p\.paid_on>=p_from/);
  assert.match(sql,/p\.invoice_date>=p_from/);
  assert.match(sql,/private\.my_bms_role\(\)/);
  assert.doesNotMatch(sql,/\b(?:delete|truncate)\s+from\b/i);
});
