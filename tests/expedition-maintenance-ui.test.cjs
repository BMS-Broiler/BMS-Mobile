const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {JSDOM}=require('jsdom');
const source=fs.readFileSync(path.join(__dirname,'../modules/bms-finance.js'),'utf8');
const page=source.slice(source.indexOf('async function financeExpeditionMaintenancePage(){'),source.indexOf('async function financeExpeditionMaintenancePage(){')+source.slice(source.indexOf('async function financeExpeditionMaintenancePage(){')).indexOf('\n}')+2);

test('Perawatan Expedisi shows editable history by default, compact form, filters and clean exports',async()=>{
  const dom=new JSDOM('<main id="app"></main>',{url:'https://example.test/',runScripts:'outside-only'});
  try{
    const w=dom.window,root=w.document.getElementById('app');
    const rows=[
      {id:'a',incurred_on:'2026-12-21',category:'SERVIS',vehicle:'Truk',amount:450000,notes:'Ganti oli',reference:'NOTA-A'},
      {id:'b',incurred_on:'2026-11-01',category:'BAN',vehicle:'D 9399 UA',amount:800000}
    ];
    let calls=[],exportCount=0;
    const read=name=>({
      select(){return this},order(){return this},
      eq(key,value){if(this.payload){calls.push({op:'update',id:value,payload:this.payload});Object.assign(rows.find(r=>r.id===value),this.payload);return Promise.resolve({error:null});}return this;},
      update(payload){this.payload=payload;return this;},
      insert(payload){calls.push({op:'insert',payload});rows.unshift({...payload,id:'c'});return Promise.resolve({error:null});},
      then(resolve){resolve({data:name==='finance_expedition_maintenance'?rows:[{plate_number:'D 9399 UA',vehicle_type:'Truk',active:true}],error:null});}
    });
    Object.assign(w,{root,profile:{role:'ADMIN'},db:{from:read},
      prodNum:x=>Number(x||0),prodFmt:x=>Number(x).toLocaleString('id-ID'),prodDateId:x=>x||'-',fmtNumber:x=>String(x),
      normalizeInputID:x=>x===''?null:Number(x),esc:x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])),
      layout:html=>{root.innerHTML=html;},bindNumberInputs:()=>{},msg:()=>{},
      adminDeleteTxnButton:(table,id)=>'<button type="button" data-admin-delete-table="'+table+'" data-admin-delete-id="'+id+'">Hapus</button>',
      bindAdminTransactionDeletes:rerender=>{root.querySelectorAll('[data-admin-delete-table]').forEach(btn=>btn.onclick=async()=>{calls.push({op:'delete',id:btn.dataset.adminDeleteId});rows.splice(rows.findIndex(r=>r.id===btn.dataset.adminDeleteId),1);await rerender();});},
      bindTableExportActions:opts=>{const table=w.document.getElementById(opts.tableId);assert.equal(table.querySelectorAll('button').length,0);exportCount=table.querySelectorAll('tbody tr').length;}
    });
    w.eval(page);
    await w.financeExpeditionMaintenancePage();
    const get=id=>w.document.getElementById(id),cards=()=>root.querySelectorAll('article.estimate-history-card');
    assert.equal(cards().length,2);assert.equal(get('fxMaintenanceForm'),null);
    assert.equal(get('fxMaintenanceEditSelect'),null);assert.equal(get('fxMaintenanceFilterDetails').open,false);
    assert.equal(root.querySelectorAll('[data-edit-exp-maintenance]').length,2);
    assert.equal(root.querySelectorAll('[data-admin-delete-table]').length,2);assert.equal(exportCount,2);
    await root.querySelector('[data-edit-exp-maintenance="a"]').onclick();
    assert.equal(get('fxMaintenanceForm').elements.vehicle.value,'Truk');
    assert.equal(get('fxMaintenanceForm').elements.amount.value,'450000');
    get('fxMaintenanceForm').elements.amount.value='500000';
    await get('fxMaintenanceForm').onsubmit({preventDefault(){}});
    assert.equal(calls[0].op,'update');assert.equal(calls[0].id,'a');assert.equal(calls[0].payload.vehicle,'Truk');
    assert.equal(rows[0].reference,'NOTA-A');assert.equal(get('fxMaintenanceForm'),null);
    await get('fxMaintenanceAdd').onclick();assert.ok(get('fxMaintenanceForm'));
    await get('fxMaintenanceCancel').onclick();assert.equal(get('fxMaintenanceForm'),null);
    await get('fxMaintenanceAdd').onclick();get('fxMaintenanceForm').elements.amount.value='123000';
    await get('fxMaintenanceForm').onsubmit({preventDefault(){}});assert.equal(calls[1].op,'insert');assert.equal(cards().length,3);
    get('fxMaintenanceHistoryFilter').elements.category.value='BAN';
    await get('fxMaintenanceHistoryFilter').onsubmit({preventDefault(){}});assert.equal(cards().length,1);assert.equal(exportCount,1);
    await get('fxMaintenanceHistoryReset').onclick();assert.equal(cards().length,3);
    await root.querySelector('[data-admin-delete-id="b"]').onclick();assert.deepEqual(calls[2],{op:'delete',id:'b'});assert.equal(cards().length,2);
    w.profile.role='OWNER';await w.financeExpeditionMaintenancePage();
    assert.equal(get('fxMaintenanceAdd'),null);assert.equal(get('fxMaintenanceForm'),null);
    assert.equal(root.querySelectorAll('[data-edit-exp-maintenance],[data-admin-delete-table]').length,0);assert.equal(cards().length,2);
  }finally{dom.window.close();}
});
