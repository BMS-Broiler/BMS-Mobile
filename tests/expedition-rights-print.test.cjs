const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {JSDOM}=require('jsdom');

test('invoice detail prints only the active driver and SJ, with matching totals and pending status',async()=>{
  const dom=new JSDOM('<main id="app"></main>',{url:'https://example.test/app/',runScripts:'outside-only'});
  try{
    const w=dom.window, date='2026-12-16';
    const trip=(id,driver)=>({id,driver,trip_date:date,mts_sj:'SJ-'+id,trip_price:500000,vehicle:'T 1234',zone:'Area 1'});
    const inv=(id,status)=>({id,invoice_number:'INV-'+id,invoice_date:date,status,total_amount:1000000});
    const fixtures={
      finance_expedition_trips:[trip('N','Nanang'),trip('A','Arip Indirwan'),trip('P','Nanang')],
      finance_expedition_invoices:[inv('1','PAID'),inv('2','ISSUED'),inv('3','ISSUED')],
      finance_expedition_invoice_items:[{invoice_id:'1',trip_id:'N'},{invoice_id:'1',trip_id:'A'},{invoice_id:'2',trip_id:'P'}],
      finance_expedition_payments:[{invoice_id:'1',paid_on:date,amount:980000,tax_deduction:20000}],
      finance_expedition_driver_payouts:[{invoice_id:'1',driver_name:'Nanang',paid_on:date,payout_amount:390000}],
      expedition_drivers:[{name:'Nanang',settlement_type:'PERSONAL_VEHICLE'},{name:'Arip Indirwan',settlement_type:'COMPANY_VEHICLE'}],
      expedisi_bru_invoices:[{...inv('4','LUNAS'),total_amount:500000}],
      expedisi_bru_trips:[{id:'B',driver_name:'Arip Indirwan',trip_date:date,sj_number:'BRU-SJ',vehicle_number:'T 5555',area_name_snapshot:'Area BRU',tariff_amount_snapshot:500000}],
      expedisi_bru_invoice_items:[{invoice_id:'4',trip_id:'B',amount:500000}],
      expedisi_bru_payments:[{invoice_id:'4',paid_on:date,amount:490000,tax_deduction:10000}]
    };
    let captured, printHeading, excelHeading, printArea, excelArea;
    const read=name=>({select(){return this},order(){return this},then(resolve){resolve({data:fixtures[name]||[]})}});
    Object.assign(w,{db:{from:read,rpc:async()=>({data:[]})},tab:'rincian_hak_sopir',
      esc:x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])),
      prodNum:x=>Number(x||0),prodFmt:x=>Number(x).toLocaleString('id-ID',{maximumFractionDigits:0}),prodDateId:x=>x||'-',
      layout:html=>{w.document.querySelector('#app').innerHTML=html},msg:message=>{throw new Error(message)},
      printFinanceDocument:(id,heading)=>{printHeading=heading;printArea=w.document.getElementById(id).querySelectorAll("tbody tr").length},exportFinanceDocumentExcel:(id,heading)=>{excelHeading=heading;excelArea=w.document.getElementById(id).querySelectorAll("tbody tr").length},
      BMSCore:{savePdfHtml:async(html,filename,options)=>{captured={html,filename,options}}}});
    w.eval(fs.readFileSync(path.join(__dirname,'../modules/bms-finance.js'),'utf8'));
    await w.financeExpeditionDriverRightsPage();
    const get=id=>w.document.getElementById(id);
    assert.equal(get('fxDriverFlowPrint'),null);
    const openInvoice=async key=>{const select=get('fxDriverFlowInvoice');select.value=key;select.onchange();await get('fxDriverFlowOpen').onclick()};
    await openInvoice('BOUNTY:1');
    assert.equal(get('fxDriverFlowPrint').disabled,false);
    get('fxReportCenterPrint').onclick();get('fxReportCenterPrintExcel').onclick();
    assert.match(printHeading,/Rincian Bagian Mitra/);assert.equal(excelHeading,printHeading);
    await get('fxDriverFlowPrint').onclick();
    let printed=new JSDOM(captured.html).window.document;
    assert.equal(printed.querySelectorAll('tbody tr').length,2);
    assert.match(printed.querySelector('.rights-summary').textContent,/Rp 590\.000/);
    assert.match(printed.body.textContent,/PENDAPATAN PERUSAHAAN/);
    assert.match(printed.querySelector('.rights-summary').textContent,/Rp 390\.000/);
    assert.equal(printed.querySelector('h1').textContent,'Rincian Bagian Mitra');
    assert.match(printed.title,/Bagian Mitra/);
    assert.match(printed.querySelector('.rights-summary').textContent,/Bagian Perusahaan.*Total Bagian Mitra/);
    assert.doesNotMatch(printed.body.textContent,/Hak Sopir|Hak Perusahaan/i);
    assert.match(captured.filename,/^Rincian_Bagian_Mitra_/);
    assert.equal(get('fxDriverFlowPrint').textContent,'Cetak Rincian Mitra');
    assert.equal(captured.options.pageSize,'landscape');
    assert.match(captured.filename,/Semua_Sopir/);
    const check=(name,checked)=>{
      const input=name==='ALL'?get('fxDriverFlowAll'):[...get('fxDriverFlowChecks').querySelectorAll('[data-flow-driver]')].find(x=>x.value===name);
      input.checked=checked;input.dispatchEvent(new w.Event('change',{bubbles:true}));
    };
    assert.equal(get('fxDriverFlowAll').checked,true);
    check('Arip Indirwan',false);
    assert.equal(get('fxDriverFlowAll').indeterminate,true);
    get('fxReportCenterPrint').onclick();get('fxReportCenterPrintExcel').onclick();
    assert.equal(printArea,1);assert.equal(excelArea,1);
    await get('fxDriverFlowPrint').onclick();
    printed=new JSDOM(captured.html).window.document;
    assert.equal(printed.querySelectorAll('tbody tr').length,1);
    assert.match(printed.body.textContent,/SJ-N/);
    assert.doesNotMatch(printed.body.textContent,/SJ-A|Arip|SJ-P/);
    assert.match(printed.body.textContent,/Rp 390\.000/);
    assert.match(printed.body.textContent,/DIBAYAR · 2026-12-16/);
    assert.equal(printed.querySelectorAll('button,select,input').length,0);
    assert.match(captured.filename,/Nanang/);
    check('Nanang',false);
    assert.equal(get('fxDriverFlowPrint').disabled,true);
    assert.equal(get('fxReportCenterPrint').disabled,true);
    assert.equal(get('fxReportCenterPrintExcel').disabled,true);
    assert.equal(get('fxDriverFlowAll').indeterminate,false);
    check('ALL',true);
    assert.equal(get('fxDriverFlowPrint').disabled,false);
    assert.equal(get('fxDriverFlowData').querySelectorAll('tbody tr').length,2);
    await openInvoice('BOUNTY:2');
    await get('fxDriverFlowPrint').onclick();
    assert.match(captured.html,/Menunggu pembayaran/);
    assert.match(captured.html,/Belum ditetapkan/);
    await openInvoice('BOUNTY:3');
    assert.equal(get('fxDriverFlowPrint').disabled,true);
    await openInvoice('BRU:4');
    await get('fxDriverFlowPrint').onclick();
    printed=new JSDOM(captured.html).window.document;
    assert.match(printed.body.textContent,/BRU-SJ/);
    assert.match(printed.querySelector('.rights-summary').textContent,/Rp 490\.000/);
    assert.match(printed.querySelector('.rights-summary').lastElementChild.textContent,/Rp 0/);
    assert.match(printed.body.textContent,/PENDAPATAN PERUSAHAAN/);
    assert.doesNotMatch(printed.body.textContent,/SJ-N/);
    // Verify the actual P&L display includes only the private-vehicle company's
    // per-SJ fee within total revenue and does not add it to the already-calculated profit.
    fixtures.expedisi_bru_invoices.push({...inv('5','LUNAS'),total_amount:500000});
    fixtures.expedisi_bru_trips.push({id:'BN',driver_name:'NANANG',trip_date:date,sj_number:'BRU-N',tariff_amount_snapshot:500000});
    fixtures.expedisi_bru_invoice_items.push({invoice_id:'5',trip_id:'BN',amount:500000});
    fixtures.expedisi_bru_payments.push({invoice_id:'5',paid_on:date,amount:490000,tax_deduction:10000});
    const rpcRows={
      finance_expedition_driver_invoice_shares_v1:[
        {invoice_id:'1',driver_name:'Nanang',sj_count:1,company_fee:100000,driver_payout:390000},
        {invoice_id:'1',driver_name:'Arip Indirwan',sj_count:1,company_fee:490000,driver_payout:0}
      ],
      finance_expedisi_bru_driver_payout_preview_v1:[
        {invoice_id:'4',driver_name:'Arip Indirwan',settlement_type:'COMPANY_VEHICLE',sj_count:1,company_fee:490000,payout_due:0},
        {invoice_id:'5',driver_name:'NANANG',settlement_type:'PERSONAL_VEHICLE',sj_count:1,company_fee:100000,payout_due:390000}
      ]
    };
    // Closing: old paid records remain available as an explicit archive period.
    const closedDate='2026-04-16';
    fixtures.finance_expedition_trips.push({...trip('H','Arip Indirwan'),trip_date:closedDate});
    fixtures.finance_expedition_invoices.push({...inv('H','PAID'),invoice_date:closedDate,total_amount:500000});
    fixtures.finance_expedition_invoice_items.push({invoice_id:'H',trip_id:'H'});
    fixtures.finance_expedition_payments.push({invoice_id:'H',paid_on:closedDate,amount:500000,tax_deduction:0});
    fixtures.finance_expedition_bop=[{trip_id:'H',incurred_on:closedDate,amount:100000}];
    fixtures.finance_expedition_maintenance=[{incurred_on:closedDate,amount:300000}];
    w.db.rpc=async name=>({data:rpcRows[name]||[]});
    w.tab='laporan_expedisi';
    w.__fxReportState={view:'LABA_RUGI',from:'',to:'',customer:'',vehicle:'',route:'',status:'',driver:''};
    await w.financeExpeditionProfitLossPage();
    const report=get('fxReportCenterPrintArea').textContent;
    assert.match(report,/Pendapatan ExpedisiRp 2\.300\.000Pendapatan Jasa \(2 Trip\)Rp 200\.000Total PendapatanRp 2\.500\.000/);
    assert.match(report,/Bagian Mitra \(Akrual\)Rp 780\.000/);
    assert.match(report,/Laba Bersih ExpedisiRp 1\.680\.000/);
    assert.doesNotMatch(report,/Hak Nanang/);
    assert.equal(get('fxReportFrom').value,'2026-04-27');
    get('fxReportFrom').value='2026-01-01';
    get('fxReportTo').value='2026-04-26';
    await get('fxReportApply').onclick();
    const archived=get('fxReportCenterPrintArea').textContent;
    assert.match(archived,/Periode arsip/);
    assert.match(archived,/Total PendapatanRp 500\.000/);
    assert.match(archived,/Laba Bersih ExpedisiRp 100\.000/);
    await get('fxReportReset').onclick();
    assert.equal(get('fxReportFrom').value,'2026-04-27');
    assert.match(get('fxReportCenterPrintArea').textContent,/Laba Bersih ExpedisiRp 1\.680\.000/);

    // Three drivers in one invoice: select two, not merely one or all.
    fixtures.finance_expedition_invoices.push({...inv('M','PAID'),total_amount:1500000});
    fixtures.finance_expedition_trips.push(trip('MA','Arip Indirwan'),trip('MN','Nanang'),trip('MD','Dedi'));
    fixtures.finance_expedition_invoice_items.push(...['MA','MN','MD'].map(id=>({invoice_id:'M',trip_id:id})));
    fixtures.finance_expedition_payments.push({invoice_id:'M',paid_on:date,amount:1470000,tax_deduction:30000});
    fixtures.expedition_drivers.push({name:'Dedi',settlement_type:'PERSONAL_VEHICLE'});
    w.tab='rincian_hak_sopir';
    w.__fxReportState={view:'RINCIAN_HAK',from:'',to:'',customer:'',vehicle:'',route:'',status:'',driver:''};
    await w.financeExpeditionDriverRightsPage();
    await openInvoice('BOUNTY:M');
    assert.equal(get('fxDriverFlowAll').checked,true);
    assert.equal(get('fxDriverFlowData').querySelectorAll('tbody tr').length,3);
    check('Arip Indirwan',false);
    assert.equal(get('fxDriverFlowData').querySelectorAll('tbody tr').length,2);
    assert.match(get('fxDriverFlowData').textContent,/Rp 1\.000\.000/);
    assert.match(get('fxDriverFlowData').textContent,/Rp 780\.000/);
    get('fxReportCenterPrint').onclick();get('fxReportCenterPrintExcel').onclick();
    assert.equal(printArea,2);assert.equal(excelArea,2);
    await get('fxDriverFlowPrint').onclick();
    printed=new JSDOM(captured.html).window.document;
    assert.equal(printed.querySelectorAll('tbody tr').length,2);
    assert.match(printed.body.textContent,/SJ-MN/);
    assert.match(printed.body.textContent,/SJ-MD/);
    assert.doesNotMatch(printed.querySelector('tbody').textContent,/SJ-MA|Arip/);
    assert.match(printed.querySelector('.rights-summary').textContent,/Rp 780\.000/);
    assert.match(captured.filename,/Sopir_Terpilih/);
    const invoiceSelect=get('fxDriverFlowInvoice');
    invoiceSelect.value='BOUNTY:1';invoiceSelect.onchange();
    assert.equal(get('fxDriverFlowChecks').disabled,true);
    assert.equal(get('fxReportCenterPrint').disabled,true);
    await get('fxDriverFlowOpen').onclick();
    assert.equal(get('fxDriverFlowAll').checked,true);
    assert.equal(get('fxDriverFlowData').querySelectorAll('tbody tr').length,2);


  }finally{dom.window.close()}
});

test('cashflow displays partner payment labels without changing source filter keys or totals',async()=>{
  const dom=new JSDOM('<main id="app"></main>',{url:'https://example.test/app/',runScripts:'outside-only'});
  try{
    const w=dom.window;
    const rows=[
      {txn_date:'2026-12-16',txn_type:'KELUAR',source:'BAGI HASIL SOPIR EXPEDISI',amount:390000,detail:'INV Bounty'},
      {txn_date:'2026-12-16',txn_type:'KELUAR',source:'BAYAR HAK SOPIR BRU',amount:250000,detail:'INV BRU'}
    ];
    let printed,excel;
    const read=()=>{const q={select:()=>q,eq:()=>q,is:()=>q,not:()=>q,maybeSingle:()=>q,then:resolve=>Promise.resolve({data:[]}).then(resolve)};return q};
    Object.assign(w,{
      db:{from:read,rpc:async()=>({data:rows})},
      prodNum:v=>Number(v||0),prodFmt:v=>Number(v).toLocaleString('id-ID'),prodDateId:v=>v,
      esc:v=>String(v??''),financeOriginalNoteDisplay:v=>v,financeShortReferenceDisplay:v=>v,
      layout:html=>{w.document.querySelector('#app').innerHTML=html},msg:v=>{throw Error(v)},
      printFinanceDocument:(id,label)=>{printed=[id,label]},exportFinanceDocumentExcel:(id,label)=>{excel=[id,label]}
    });
    w.eval(fs.readFileSync(path.join(__dirname,'../modules/bms-finance.js'),'utf8'));
    w.__financeCashflowState={from:'',to:'',barn:'',assignment:'',source:'',shown:true};
    await w.financeCashflowPage();
    const get=id=>w.document.getElementById(id);
    const report=()=>get('cashflowPrintArea').textContent;
    assert.match(report(),/PEMBAYARAN BAGIAN MITRA BOUNTY/);
    assert.match(report(),/PEMBAYARAN BAGIAN MITRA BRU/);
    assert.match(report(),/640\.000/);
    assert.doesNotMatch(report(),/HAK SOPIR|BAGI HASIL SOPIR/);
    const form=get('cashflowFilter');
    assert.equal(form.elements.source.querySelector('[value="BAYAR HAK SOPIR BRU"]').textContent,'PEMBAYARAN BAGIAN MITRA BRU');
    form.elements.source.value='BAYAR HAK SOPIR BRU';
    await form.onsubmit({preventDefault(){}});
    assert.equal(w.__financeCashflowState.source,'BAYAR HAK SOPIR BRU');
    assert.match(report(),/250\.000/);assert.doesNotMatch(report(),/390\.000|MITRA BOUNTY/);
    get('cashflowPrint').onclick();get('cashflowPrintExcel').onclick();
    assert.deepEqual(printed,['cashflowPrintArea','Rincian Arus Kas - PEMBAYARAN BAGIAN MITRA BRU']);
    assert.deepEqual(excel,printed);
  }finally{dom.window.close()}
});
