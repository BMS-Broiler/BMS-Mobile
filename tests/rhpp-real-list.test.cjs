const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {JSDOM}=require('jsdom');
const source=fs.readFileSync(path.join(__dirname,'../modules/bms-rhpp-users.js'),'utf8');
const page=source.slice(0,source.indexOf('async function ownerProfitLossPage(){'));
test('RHPP Real list shows stored nominal beside system, including zero, and retains status and difference',async()=>{
  const dom=new JSDOM('<main id="app"></main>',{runScripts:'outside-only'});
  try{
    const w=dom.window,root=w.document.getElementById('app');
    const tables={rhpp_system_final:[{contract_assignment_id:'a',barn_id:'b',system_amount:100000,closed_on:'2026-11-01'},{contract_assignment_id:'c',barn_id:'b',system_amount:50000,closed_on:'2026-11-02'},{contract_assignment_id:'d',barn_id:'b',system_amount:30000,closed_on:'2026-11-03'}],rhpp_real:[{contract_assignment_id:'a',amount:120000},{contract_assignment_id:'c',amount:0}],logistics_contract_assignments:['a','c','d'].map(id=>({id,barn_id:'b',master_contract_id:'k'})),barns:[{id:'b',name:'Baturuyuk'}],contracts:[{id:'k',number:'Mitra'}]};
    Object.assign(w,{root,profile:{role:'ADMIN'},RHPP_SCREEN_STYLE:'',db:{from:name=>{const q={select:()=>q,order:()=>q,is:()=>q,then:resolve=>resolve({data:tables[name],error:null})};return q;}},prodNum:Number,prodFmt:x=>Number(x).toLocaleString('id-ID'),prodDateId:x=>x||'-',shortBarnLabel:b=>b.name,shortContractLabel:x=>x,assignmentCycleLabel:()=>'',esc:x=>String(x??''),layout:html=>{root.innerHTML=html},bindNumberInputs:()=>{},bindAdminTransactionDeletes:()=>{},msg:()=>{}});
    w.__financeRhppRealState={shown:true,selected:'',status:''};
    w.eval(page);await w.financeRhppRealPage();
    const table=root.querySelector('table');
    assert.deepEqual([...table.querySelectorAll('th')].map(x=>x.textContent),['Kandang','Kontrak','Close Sistem','RHPP Sistem','RHPP Real','Status Real','Selisih','Aksi']);
    const rows=[...table.querySelectorAll('tbody tr')].map(tr=>[...tr.cells].slice(3,7).map(c=>c.textContent));
    assert.deepEqual(rows,[['Rp 100.000','Rp 120.000','SUDAH INPUT','Rp 20.000'],['Rp 50.000','Rp 0','SUDAH INPUT','Rp -50.000'],['Rp 30.000','—','MENUNGGU','-']]);
    w.__financeRhppRealState.status='WAITING';await w.financeRhppRealPage();
    assert.equal(root.querySelectorAll('table tbody tr').length,1);
  }finally{dom.window.close();}
});
