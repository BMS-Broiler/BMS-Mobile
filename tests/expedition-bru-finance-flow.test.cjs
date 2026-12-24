const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');

const finance=fs.readFileSync(path.join(__dirname,'../modules/bms-finance.js'),'utf8');
const migration=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261215150000_expedition_bounty_bru_combined_profit_loss.sql'),'utf8');

test('Laporan Keuangan Expedisi menggabungkan invoice, pembayaran, pajak dan piutang Bounty + BRU',()=>{
  assert.match(finance,/db\.from\('expedisi_bru_invoices'\)/);
  assert.match(finance,/db\.from\('expedisi_bru_payments'\)/);
  assert.match(finance,/const reportBruInvoices=bruInvoices\.filter\(bruInvoiceMatches\)/);
  assert.match(finance,/const allReportPayments=/);
  assert.match(finance,/const bruReceivable=/);
  assert.match(migration,/from public\.expedisi_bru_invoices i/);
  assert.match(migration,/from public\.expedisi_bru_payments p/);
  assert.match(migration,/sum\(p\.amount\+coalesce\(p\.tax_deduction,0\)\)/);
});

test('Buku Besar memperlakukan uang muka BRU sebagai arus kas dan tidak menggandakan realisasi biaya sebagai kas keluar',()=>{
  assert.match(finance,/db\.from\('expedisi_bru_cash_advances'\)/);
  assert.match(finance,/BRU-KAS-JALAN-REALISASI:/);
  assert.match(finance,/bruCashIssuedTotal/);
  assert.match(finance,/bruCashReturnedTotal/);
  assert.match(finance,/bruCashAdditionalTotal/);
  assert.match(finance,/cashBopOutTotal/);
  assert.match(finance,/Pengembalian Kas Jalan BRU/);
  assert.match(finance,/Tambahan Kas Jalan BRU/);
});

test('Menu BOP Expedisi menampilkan realisasi biaya BRU dari pertanggungjawaban Kas Jalan tanpa input ulang',()=>{
  assert.match(finance,/Biaya Aktual BRU · Dari Pertanggungjawaban Kas Jalan/);
  assert.match(finance,/const bruBopRows=rows\.filter/);
  assert.match(finance,/Biaya aktual dicatat otomatis, tidak perlu input ulang/);
  assert.match(finance,/data-select-bru-cash/);
});


test('Pembayaran INV BRU harus satu kali, langsung lunas, dan pajaknya tepat 2%',()=>{
  assert.match(finance,/const tax=Math\.round\(max\*0\.02\),expectedAmount=max-tax/);
  assert.match(finance,/bruPayments\.some\(p=>p\.invoice_id===invoiceId\)/);
  assert.match(finance,/Nominal diterima BRU harus Rp/);
  assert.match(finance,/Pajak otomatis 2% dari total INV/);
  const fullPayment=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261215170000_expedisi_bru_full_payment_only.sql'),'utf8');
  assert.match(fullPayment,/expedisi_bru_validate_full_payment/);
  assert.match(fullPayment,/Pembayaran bertahap tidak diperbolehkan/);
  assert.match(fullPayment,/new\.amount\+coalesce\(new\.tax_deduction,0\)/);
  assert.match(fullPayment,/sum\(amount\+coalesce\(tax_deduction,0\)\)/);
  const strictPayment=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261216140000_expedition_single_receipt_exact_2pct_guard.sql'),'utf8');
  assert.match(strictPayment,/v_tax:=round\(v_total\*0\.02,0\)/);
  assert.match(strictPayment,/Pelunasan BRU harus sesuai pajak 2%/);
  assert.match(strictPayment,/INV BRU hanya boleh memiliki satu transaksi pelunasan/);
});

test('Penerimaan Bounty dikunci satu kali penuh dan pajaknya tepat 2%',()=>{
  const strictPayment=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261216140000_expedition_single_receipt_exact_2pct_guard.sql'),'utf8');
  assert.match(strictPayment,/finance_validate_expedition_payment_2pct_v1/);
  assert.match(strictPayment,/Satu INV Bounty hanya boleh memiliki satu penerimaan penuh/);
  assert.match(strictPayment,/INV Bounty sudah memiliki penerimaan/);
  assert.match(strictPayment,/finance_save_expedition_payment_atomic/);
  assert.match(finance,/Pajak otomatis 2% dari total INV/);
  assert.match(finance,/Nominal diterima harus Rp/);
});

test('Penerimaan BRU dapat dikoreksi aman sebelum payout dan terkunci setelah hak sopir dibayar',()=>{
  assert.match(finance,/window\.__bruPaymentEdit/);
  assert.match(finance,/data-edit-bru-payment/);
  assert.match(finance,/finance_correct_expedisi_bru_payment_v1/);
  assert.match(finance,/if\(editBruPayment\)/);
  assert.match(finance,/\.filter\(x=>!editRecord\|\|x\.key===editKey\)/);
  assert.match(finance,/selected\.total/);
  assert.match(finance,/Terkunci · bagian mitra sudah dibayar/);
  const correction=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261216125352_expedisi_bru_payment_correction.sql'),'utf8');
  assert.match(correction,/finance_correct_expedisi_bru_payment_v1/);
  assert.match(correction,/Penerimaan BRU tidak dapat dikoreksi setelah hak sopir dibayarkan/);
  assert.match(correction,/Koreksi hanya tersedia untuk INV BRU dengan satu penerimaan penuh/);
  assert.match(correction,/tax_deduction=v_tax/);
});


test('Nanang tidak dapat menerima Kas Jalan BRU dari UI maupun database',()=>{
  const bru=fs.readFileSync(path.join(__dirname,'../modules/bms-expedition-bru.js'),'utf8');
  assert.match(bru,/trips\.filter\(t=>String\(t\.driver_name\|\|''\)\.trim\(\)\.toLowerCase\(\)!=='nanang'\)/);
  const migration=fs.readFileSync(path.join(__dirname,'../supabase/migrations/20261216125703_bru_cash_advance_block_private_driver.sql'),'utf8');
  assert.match(migration,/Kas Jalan BRU tidak boleh diberikan kepada Nanang/);
  assert.match(migration,/trg_bru_cash_advance_personal_vehicle/);
  assert.match(migration,/before insert or update of trip_id,driver/);
  assert.match(migration,/revoke all on function public\.enforce_bru_cash_advance_personal_vehicle\(\) from public,anon,authenticated/);
});


test('Ringkasan Penerimaan BRU tidak memasukkan INV yang dibatalkan',()=>{
  assert.match(finance,/const activeBruInvoices=bruInvoices\.filter\(i=>i\.status!=='BATAL'\)/);
  assert.match(finance,/activeBruInvoices\.reduce\(\(n,x\)=>n\+prodNum\(x\.total_amount\),0\)/);
  assert.match(finance,/\.\.\.activeBruInvoices\.map\(x=>\(\{source:'BRU'/);
});

test('Kas Jalan Expedisi uses one combined SJ list and opens the selected BRU workflow',async()=>{
  const {JSDOM}=require('jsdom');
  const dom=new JSDOM('<main id="app"></main>',{url:'https://example.test/',runScripts:'outside-only'});
  try{
    const w=dom.window,root=w.document.getElementById('app');
    const nav=fs.readFileSync(path.join(__dirname,'../main-2321.js'),'utf8');
    const dispatch=fs.readFileSync(path.join(__dirname,'../modules/bms-admin.js'),'utf8');
    assert.match(nav,/bop_expedisi:'Kas Jalan Expedisi'/);
    assert.match(nav,/const expeditionItems=\[\s*'bop_expedisi','expedisi_pembayaran','perawatan_expedisi','rincian_hak_sopir'/);
    assert.match(dispatch,/if\(tab==='expedisi_bru_kas_jalan'\)\{tab='bop_expedisi';return financeExpeditionBopPage\(\);\}/);
    const trips=[{id:'B',mts_sj:'B-01',driver:'Arip',vehicle:'D',trip_date:'2026-12-01',zone:'Cirebon'},{id:'N',mts_sj:'N-01',driver:'Nanang',vehicle:'P',trip_date:'2026-12-02'}];
    const bruTrips=[
      {id:'R1',sj_number:'R-01',driver_name:'Arip',vehicle_number:'D',trip_date:'2026-12-02',status:'TERBIT'},
      {id:'R2',sj_number:'R-02',driver_name:'Arip',vehicle_number:'D',trip_date:'2026-12-03',status:'TERBIT'},
      {id:'R3',sj_number:'R-03',driver_name:'Arip',vehicle_number:'D',trip_date:'2026-12-04',status:'TERBIT'},
      {id:'R4',sj_number:'R-04',driver_name:'Nanang',vehicle_number:'P',trip_date:'2026-12-05',status:'TERBIT'},
      {id:'R5',sj_number:'R-05',driver_name:'Arip',vehicle_number:'D',trip_date:'2026-12-06',status:'BATAL'}
    ];
    const fixtures={
      finance_expedition_bop:[{trip_id:'B',reference:'AUTO_TRIP',amount:685000},{bru_trip_id:'R3',reference:'BRU-KAS-JALAN-REALISASI:A3:1',amount:600000,category:'BRU · BBM'}],
      finance_expedition_trips:trips,expedition_drivers:[{name:'Arip',settlement_type:'COMPANY_VEHICLE'},{name:'Nanang',settlement_type:'PERSONAL_VEHICLE'}],
      expedition_vehicles:[{plate_number:'D',ownership_type:'COMPANY'},{plate_number:'P',ownership_type:'PERSONAL'}],
      expedisi_bru_trips:bruTrips,
      expedisi_bru_cash_advances:[{id:'A2',trip_id:'R2',status:'OPEN',amount:800000},{id:'A3',trip_id:'R3',status:'SETTLED',amount:800000,expense_total:600000,cash_returned:200000}]
    };
    const read=table=>({select(){return this},order(){return this},eq(){return this},neq(){return this},like(){return this},then(resolve){resolve({data:fixtures[table]||[],error:null})}});
    Object.assign(w,{db:{from:read,rpc:async()=>{throw Error('No mutation during navigation')}},profile:{role:'ADMIN'},
      prodNum:x=>Number(x||0),prodFmt:x=>Number(x||0).toLocaleString('id-ID'),prodDateId:x=>x||'-',fmtNumber:String,
      normalizeInputID:x=>Number(x||0),esc:x=>String(x??'').replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c])),
      financeOriginalNoteDisplay:x=>x||'-',layout:h=>{root.innerHTML=h},bindNumberInputs:()=>{},bindTableExportActions:()=>{},msg:x=>assert.fail(x)});
    const bru=fs.readFileSync(path.join(__dirname,'../modules/bms-expedition-bru.js'),'utf8');
    const bruStart=bru.indexOf('async function financeExpeditionBruKasJalanPage(){');
    w.eval(finance.slice(finance.indexOf('async function financeExpeditionBopPage(){'),finance.indexOf('async function financeAdvancePage(){')));
    w.eval(bru.slice(bruStart,bru.indexOf('\n}',bruStart)+2));
    await w.financeExpeditionBopPage();
    assert.equal(root.querySelectorAll('article.estimate-history-card').length,4);
    assert.match(root.textContent,/B-01 · BOUNTY/);
    assert.doesNotMatch(root.textContent,/N-01|R-04|R-05/);
    assert.equal(root.querySelector('[data-select-bru-cash="R2"]').textContent,'Selesaikan');
    assert.equal(root.querySelector('[data-select-bru-cash="R3"]').textContent,'Rincian');
    await root.querySelector('[data-select-bru-cash="R1"]').onclick();
    assert.equal(w.document.getElementById('bruCashAdvanceForm').elements.trip_id.value,'R1');
    assert.equal(w.document.querySelectorAll('select[name="trip_id"] option').length,2);
    root.querySelector('#bruCashBack').click();await new Promise(r=>setTimeout(r,0));
    await root.querySelector('[data-select-bru-cash="R2"]').onclick();
    assert.ok(root.querySelector('#bruCashSettlementForm'));
    assert.equal(root.querySelector('#bruCashAdvanceForm'),null);
    root.querySelector('#bruCashBack').click();await new Promise(r=>setTimeout(r,0));
    await root.querySelector('[data-select-bru-cash="R3"]').onclick();
    assert.equal(root.querySelector('#bruCashAdvanceForm'),null);
    assert.equal(root.querySelector('#bruCashSettlementForm'),null);
    root.querySelector('#bruCashBack').click();await new Promise(r=>setTimeout(r,0));
    const filter=root.querySelector('#fxBopStatusFilter');filter.value='BELUM';await filter.onchange();
    assert.equal(root.querySelectorAll('article.estimate-history-card').length,2);
  }finally{dom.window.close();}
});

test('one receipt form lists both sources, keeps 2% tax, original write paths, corrections and locks',async()=>{
  const {JSDOM}=require('jsdom');
  const dom=new JSDOM('<main id="app"></main>',{url:'https://example.test/',runScripts:'outside-only'});
  try{
    const w=dom.window,root=w.document.getElementById('app');
    const date='2026-12-23';
    const bounty=(id,total,status='ISSUED')=>({id,invoice_number:'B-'+id,customer_name:'Bounty',status,invoice_total:total,total_amount:total});
    const bru=(id,total,status='TERBIT')=>({id,invoice_number:'R-'+id,total_amount:total,status});
    const pay=(id,invoice_id,amount)=>({id,invoice_id,amount,tax_deduction:amount/49,paid_on:date,method:'TRANSFER'});
    const fixtures={
      finance_expedition_invoices:[bounty('SAME',7600000),bounty('PAID',1000000,'PAID'),bounty('VOID',1000000,'VOID')],
      expedisi_bru_invoices:[bru('SAME',5685000),bru('PAID',1000000,'LUNAS'),bru('LOCKED',1000000,'LUNAS'),bru('VOID',1000000,'BATAL')],
      finance_expedition_payments:[pay('PB','PAID',980000)],
      expedisi_bru_payments:[pay('PR','PAID',980000),pay('PL','LOCKED',980000)]
    };
    const summaries=()=>fixtures.finance_expedition_invoices.map(i=>{
      const r=fixtures.finance_expedition_payments.filter(p=>p.invoice_id===i.id);
      return {...i,invoice_id:i.id,paid_total:r.reduce((n,p)=>n+p.amount,0),receivable:r.length?0:i.invoice_total};
    });
    const mutations=[],messages=[],exports=[];
    let dataError=false;
    const read=table=>{
      const q={select:()=>q,order:()=>q,then:resolve=>Promise.resolve({data:fixtures[table]||[],error:dataError&&table==='expedisi_bru_invoices'?{message:'Error BRU'}:null}).then(resolve),
        insert:async payload=>{mutations.push({table,payload});return {error:null}}};return q;
    };
    const rpc=async(name,payload)=>{
      if(name==='finance_expedition_summary_v1')return {data:summaries()};
      if(name==='finance_expedition_payment_editable_ids_v1')return {data:[{payment_id:'PB'}]};
      if(name==='finance_expedisi_bru_driver_payout_preview_v1')return {data:[{invoice_id:'LOCKED',payout_id:'SETTLED'}]};
      if(name.startsWith('finance_correct_')||name==='finance_save_expedition_payment_atomic'){mutations.push({name,payload});return {error:null}}
      return {data:[]};
    };
    Object.assign(w,{root,db:{from:read,rpc},profile:{role:'ADMIN'},prodNum:v=>Number(v||0),prodFmt:v=>Number(v||0).toLocaleString('id-ID'),prodDateId:v=>v||'-',fmtNumber:v=>String(v??''),
      normalizeInputID:v=>v==null||v===''?null:Number(v),esc:v=>String(v??'').replaceAll('&','&amp;').replaceAll('"','&quot;').replaceAll('<','&lt;'),
      layout:h=>root.innerHTML=h,msg:v=>messages.push(v),bindNumberInputs(){},bindAdminTransactionDeletes(){},adminDeleteTxnButton:()=>'',bindTableExportActions:opts=>exports.push(opts)});
    w.HTMLElement.prototype.scrollIntoView=()=>{};
    w.eval(finance);
    await w.financeExpeditionPaymentPage();
    const form=()=>w.document.getElementById('fxPaymentForm');
    const select=()=>form().elements.invoice_id;
    const options=()=>[...select().options].map(o=>o.value);
    const choose=key=>{select().value=key;select().dispatchEvent(new w.Event('change'));};
    const submit=async amount=>{form().elements.amount.value=String(amount);form().elements.paid_on.value=date;await form().onsubmit({preventDefault(){}});};
    assert.deepEqual(options(),['','BOUNTY:SAME','BRU:SAME']);
    assert.equal(w.document.getElementById('bruFinancePaymentForm'),null);
    assert.match(select().options[2].textContent,/BRU.*5\.685\.000/);
    assert.equal(w.document.querySelectorAll('#fxPaymentHistoryTable tbody tr').length,3);
    assert.equal(w.document.querySelector('[data-edit-bru-payment="PL"]'),null);
    assert.match(w.document.getElementById('fxPaymentHistoryTable').textContent,/Terkunci · bagian mitra sudah dibayar/);
    assert.equal(exports.at(-1).tableId,'fxPaymentHistoryTable');
    choose('BRU:SAME');
    assert.match(w.document.getElementById('fxPaymentTaxPreview').value,/113\.700.*5\.571\.300/);
    await submit(5685000);assert.equal(mutations.length,0);assert.match(messages.at(-1),/Nominal diterima BRU harus Rp/);
    await submit(5571300);
    assert.equal(mutations.length,1);assert.equal(mutations[0].table,'expedisi_bru_payments');assert.equal(mutations[0].payload.invoice_id,'SAME');assert.equal(mutations[0].payload.tax_deduction,113700);assert.equal(mutations[0].payload.amount,5571300);
    choose('BOUNTY:SAME');assert.match(w.document.getElementById('fxPaymentTaxPreview').value,/152\.000.*7\.448\.000/);
    await submit(7448000);
    assert.equal(mutations.length,2);assert.equal(mutations[1].name,'finance_save_expedition_payment_atomic');assert.equal(mutations[1].payload.p_invoice_id,'SAME');assert.equal(mutations[1].payload.p_amount,7448000);
    await w.document.querySelector('[data-edit-bru-payment="PR"]').onclick();
    assert.deepEqual(options(),['','BRU:PAID']);assert.equal(select().value,'BRU:PAID');assert.match(w.document.getElementById('fxPaymentTaxPreview').value,/20\.000.*980\.000/);
    await submit(980000);assert.equal(mutations[2].name,'finance_correct_expedisi_bru_payment_v1');assert.equal(mutations[2].payload.p_payment_id,'PR');
    await w.document.querySelector('[data-edit-exp-payment="PB"]').onclick();
    assert.deepEqual(options(),['','BOUNTY:PAID']);assert.equal(select().value,'BOUNTY:PAID');
    await submit(980000);assert.equal(mutations[3].name,'finance_correct_expedition_payment_atomic');assert.equal(mutations[3].payload.p_payment_id,'PB');
    await w.document.querySelector('[data-edit-bru-payment="PR"]').onclick();
    await w.document.getElementById('fxPaymentCancelEdit').onclick();assert.deepEqual(options(),['','BOUNTY:SAME','BRU:SAME']);
    dataError=true;await w.financeExpeditionPaymentPage();
    assert.ok(form().querySelector('[type=submit]').disabled);choose('BRU:SAME');await submit(5571300);assert.equal(mutations.length,4);
  }finally{dom.window.close()}
});
