const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm');
const {JSDOM}=require('jsdom');
const source=fs.readFileSync(require('node:path').join(__dirname,'../modules/bms-production.js'),'utf8');
const snippet=source.slice(source.indexOf('function productionRhppActualSnapshot('),source.indexOf('async function pplRhppAbkViewPage('));
const final={contract_assignment_id:'A',chick_in_birds:'1000',total_harvest_birds:'960',total_harvest_kg:'1920',mortality_pct:'4',avg_bw_kg:'2',weighted_age:'35',net_feed_kg:'2880',fcr_actual:'1.5',ip:'365.71'};
const live={...final,total_harvest_birds:100,total_harvest_kg:150,ip:null};
const context=vm.createContext({});
vm.runInContext(snippet,context);
test('actual recap uses frozen RHPP values for closed cycles, not live or ABK values',()=>{
 const r=context.productionRhppActualSnapshot({id:'A',active:false},[final],[live]);
 assert.equal(r.source,'FINAL');assert.equal(r.chickIn,1000);assert.equal(r.chickOut,960);
 assert.equal(r.kg,1920);assert.equal(r.avg,2);assert.equal(r.feed,2880);
 assert.equal(r.age,35);assert.equal(r.fcr,1.5);assert.equal(r.ip,365.71);
});
test('active RHPP uses live values; missing final does not silently fall back; preserves null and zero',()=>{
 const active=context.productionRhppActualSnapshot({id:'A',active:true},[],[live]);
 assert.equal(active.source,'BERJALAN');assert.equal(active.chickOut,100);assert.equal(active.ip,null);
 const missing=context.productionRhppActualSnapshot({id:'A',active:false},[],[live]);
 assert.equal(missing.source,'BELUM TERSEDIA');assert.equal(missing.chickIn,null);assert.equal(missing.feed,null);
 const zero=context.productionRhppActualSnapshot({id:'A',active:true},[],[{...live,total_harvest_birds:0,net_feed_kg:0}]);
 assert.equal(zero.chickOut,0);assert.equal(zero.feed,0);
});
test('recap switches sources, keeps ABK default, filters actual final rows and exports selected table',async()=>{
 const dom=new JSDOM('<main></main>',{runScripts:'outside-only'});
 const w=dom.window; const a={id:'A',barn_id:'K',ppl_id:'P',start_date:'2026-12-10',active:false};
 const data={chicks:[{contract_assignment_id:'A',received:1000,doa:0,arrived_on:'2026-12-10'}],assignments:[a],barns:[{id:'K',name:'Kandang'}],links:[{contract_assignment_id:'A',initial_birds:1111,feed_pre_bags:7}],scopeRows:x=>x||[]};
 const tables={company_profile:{company_name:'BMS'},production_abk_results:[{id:'R',contract_assignment_id:'A'}],production_abk_result_sizes:[{result_id:'R',birds:50,weight_kg:100}],production_cycle_final_unified:[final]};
 const calls=[],baseOptions=[];let error=null;
 Object.assign(w,{productionBase:async(options)=>{baseOptions.push(options);return data},db:{from:name=>{calls.push(name);const q={select:()=>q,eq:()=>q,order:()=>q,maybeSingle:()=>q,then:resolve=>Promise.resolve({data:tables[name]}).then(resolve)};return q},rpc:async(name)=>{calls.push(name);return name==='finance_rhpp_summary_v6'?{data:[live],error}:{data:[{user_id:'P',full_name:'PPL'}]}}},profile:{role:'ADMIN'},prodNum:v=>Number(v)||0,prodFmt:(v,digits)=>Number(v).toFixed(digits),prodToday:()=> '2026-12-23',prodDateId:v=>v,esc:v=>String(v??''),shortBarnLabel:b=>b.name,assignmentCycleLabel:()=> 'S1',prodAge:()=>1,layout:html=>w.document.querySelector('main').innerHTML=html,msg:()=>{}});
 w.eval(snippet);
 await w.productionRecapPage();
 assert.equal(w.document.querySelector('[name=source]').value,'ABK');
 const initial=w.document.getElementById('productionRecapExportArea').querySelector('table').textContent;
 assert.match(initial,/1111/);assert.ok(!calls.includes('finance_rhpp_summary_v6'));
 const firstCallCount=calls.length;
 const form=w.document.getElementById('productionRecapFilter');
 form.elements.source.value='RHPP_AKTUAL';form.elements.status.value='CLOSED';
 await form.onsubmit({preventDefault(){}});
 assert.deepEqual(JSON.parse(JSON.stringify(baseOptions.at(-1))),{includeAbk:false,includeRhppCosts:false});
 assert.ok(calls.slice(firstCallCount).includes('production_cycle_final_unified'));
 assert.ok(calls.slice(firstCallCount).includes('finance_rhpp_summary_v6'));
 assert.ok(!calls.slice(firstCallCount).some(t=>/abk|recording/.test(t)));
 const report=w.document.getElementById('productionRecapExportArea');
 assert.match(report.textContent,/RHPP AKTUAL/);assert.match(report.textContent,/CLOSED · FINAL/);assert.match(report.textContent,/PAKAN NET/);
 const tds=[...report.querySelectorAll('tbody tr:first-child td')].map(x=>x.textContent);
 assert.equal(tds[6],'1000');assert.equal(tds[7],'960');assert.equal(tds[11],'2880.00');assert.equal(tds[13],'365.71');
 assert.ok(!report.textContent.includes('1111'));
 assert.equal(typeof w.document.getElementById('productionRecapPdf').onclick,'function');
 assert.equal(typeof w.document.getElementById('productionRecapExcel').onclick,'function');
 error={message:'RPC unavailable'};await w.productionRecapPage();
 assert.ok(w.document.getElementById('productionRecapPdf').disabled);
 assert.match(w.document.getElementById('productionRecapExportArea').textContent,/Data RHPP tidak dapat dimuat/);
 error=null;
 const f2=w.document.getElementById('productionRecapFilter');f2.elements.source.value='ABK';await f2.onsubmit({preventDefault(){}});
 assert.match(w.document.getElementById('productionRecapExportArea').textContent,/LIGA ABK/);
 assert.equal(w.document.getElementById('productionRecapExportArea').querySelector('table').textContent,initial);
 assert.deepEqual(JSON.parse(JSON.stringify(baseOptions.at(-1))),{});
 dom.window.close();
});

test('productionBase can exclude ABK and RHPP queries without changing default callers',async()=>{
 const base=source.slice(source.indexOf('async function productionBase('),source.indexOf('function estimateContractLivePrice('));
 const calls=[];
 const ctx=vm.createContext({profile:{role:'ADMIN'},db:{from:name=>{calls.push(name);const q={select:()=>q,order:()=>q,eq:()=>q,is:()=>q,then:resolve=>Promise.resolve({data:[]}).then(resolve)};return q}}});
 vm.runInContext(base,ctx);
 await ctx.productionBase({includeAbk:false,includeRhppCosts:false});
 assert.ok(!calls.includes('logistics_contract_assignment_abks'));assert.ok(!calls.includes('employees'));assert.ok(!calls.includes('logistics_rhpp_cost_summary'));
 calls.length=0;
 await ctx.productionBase();
 assert.ok(calls.includes('logistics_contract_assignment_abks'));assert.ok(calls.includes('employees'));assert.ok(calls.includes('logistics_rhpp_cost_summary'));
});

test('IP range filters both recap sources, totals and PDF; All IP restores every cycle',async()=>{
 const dom=new JSDOM('<main></main>',{runScripts:'outside-only'});
 const w=dom.window;
 const ids=['A','B','C','D'];
 const data={
   assignments:ids.map(id=>({id,barn_id:id,ppl_id:'P',start_date:'2026-12-10',active:id==='D'})),
   barns:ids.map(id=>({id,name:'Kandang '+id})),
   chicks:ids.map(id=>({contract_assignment_id:id,arrived_on:'2026-12-10'})),
   links:[],scopeRows:x=>x||[]
 };
 const finals=[{...final,contract_assignment_id:'A',ip:299.99},{...final,contract_assignment_id:'B',ip:300},{...final,contract_assignment_id:'C',ip:400}];
 const tables={company_profile:{company_name:'BMS'},production_abk_results:[],production_abk_result_sizes:[],production_cycle_final_unified:finals};
 let pdf='',message='';
 Object.assign(w,{productionBase:async()=>data,db:{from:name=>{const q={select:()=>q,eq:()=>q,order:()=>q,maybeSingle:()=>q,then:resolve=>Promise.resolve({data:tables[name]}).then(resolve)};return q},rpc:async name=>({data:name==='finance_rhpp_summary_v6'?[{...live,contract_assignment_id:'D'}]:[{user_id:'P',full_name:'PPL'}]})},profile:{role:'ADMIN'},prodNum:v=>Number(v)||0,prodFmt:(v,digits)=>Number(v).toFixed(digits),prodToday:()=> '2026-12-23',prodDateId:v=>v,esc:v=>String(v??''),shortBarnLabel:b=>b.name,assignmentCycleLabel:()=> 'S1',prodAge:()=>1,layout:html=>w.document.querySelector('main').innerHTML=html,msg:v=>{message=v},BMS_PRINT_LOGO:'logo.png',BMSCore:{savePdfHtml:async html=>{pdf=html}}});
 w.eval(snippet);
 await w.productionRecapPage();
 const form=()=>w.document.getElementById('productionRecapFilter');
 const report=()=>w.document.getElementById('productionRecapExportArea');
 const names=()=>[...report().querySelectorAll('tbody tr td:nth-child(2)')].map(x=>x.textContent);
 const change=async({source,mode,min='',max='',status=''})=>{
   const f=form();f.elements.source.value=source;f.elements.status.value=status;f.elements.ipMode.value=mode;f.elements.ipMode.onchange();f.elements.ipMin.value=min;f.elements.ipMax.value=max;await f.onsubmit({preventDefault(){}});
 };
 assert.equal(form().elements.ipMode.value,'ALL');
 assert.ok(form().elements.ipMin.disabled);
 for(const source of ['ABK','RHPP_AKTUAL']){
   await change({source,mode:'RANGE',min:'300',max:'400'});
   assert.deepEqual(names(),['Kandang B','Kandang C']);
   assert.equal(report().querySelector('tbody tr:last-child th:nth-child(3)').textContent,'2000');
   assert.match(report().textContent,/IP 300–400/);
   await w.document.getElementById('productionRecapPdf').onclick();
   assert.match(pdf,/Kandang B/);assert.doesNotMatch(pdf,/Kandang A|Kandang D/);
   await change({source,mode:'RANGE',min:'400'});
   assert.deepEqual(names(),['Kandang C']);
   await change({source,mode:'RANGE',min:'500',max:'400'});
   assert.match(message,/minimum tidak boleh melebihi/);assert.deepEqual(names(),['Kandang C']);
   await change({source,mode:'RANGE',max:'300',status:'CLOSED'});
   assert.deepEqual(names(),['Kandang A','Kandang B']);
   await change({source,mode:'ALL'});
   assert.deepEqual(names(),['Kandang A','Kandang B','Kandang C','Kandang D']);
   assert.ok(form().elements.ipMin.disabled);
 }
 await w.document.getElementById('productionRecapReset').onclick();
 assert.equal(form().elements.ipMode.value,'ALL');assert.equal(form().elements.ipMin.value,'');assert.equal(form().elements.ipMax.value,'');
 dom.window.close();
});
