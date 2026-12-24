const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const {JSDOM}=require('jsdom');
const source=fs.readFileSync(require('node:path').join(__dirname,'../main-2321.js'),'utf8');
const layoutCode=source.slice(source.indexOf('function rememberAppMenu()'),source.indexOf('async function printFinanceDocument'));
const resetCode=source.slice(source.indexOf('function resetAppSessionState()'),source.indexOf('async function logout()'));

function setup(){
 const dom=new JSDOM('<div id="app"></div>',{runScripts:'outside-only',url:'https://example.test/'});
 const w=dom.window;
 const logs=[];const denied=new Set();let error='';
 Object.assign(w,{
   root:w.document.getElementById('app'),tab:'dashboard',title:{dashboard:'Dashboard',rekap_produksi:'Rekap Produksi',rhpp:'Cek RHPP',estimasi:'Estimasi'},
   profile:{role:'ADMIN',full_name:'Uji'},canViewTab:k=>!denied.has(k),
   appNav:()=>['dashboard','rekap_produksi','rhpp','estimasi'].map(k=>'<button data-tab="'+k+'">'+k+'</button>').join(''),
   esc:v=>String(v??'').replaceAll('&','&amp;').replaceAll('"','&quot;').replaceAll('<','&lt;'),
   logAppActivity:(action,tab)=>logs.push([action,tab]),
   render:async()=>w.layout('<section class="panel">'+w.tab+'</section>'),
   searchableSelectObservers:[],navInitialCollapsePending:true,canRoleDeleteTxn:()=>true,
   decorateNavigation(){},enforceOwnerReadOnly(){},applyPendingSubmitFeedback(){},enhanceSearchableSelects(){},
   decorateMobileActionIcons(){},requestAnimationFrame(){},updateTableScrollHints(){},enhanceGlobalHistoryTables(){},
   matchMedia:()=>({matches:false,addEventListener(){}}),msg:x=>{error=x},
   bmsWorkPerformanceRequest:0
 });
 w.eval(layoutCode);
 w.eval(resetCode);
 const trail=()=>Array.from(w.__bmsMenuTrail||[]);
 const mobile=()=>w.document.querySelector('.app-menu-back-mobile');
 const desktop=()=>w.document.querySelector('.app-menu-back-desktop');
 const open=k=>w.root.querySelector('[data-tab="'+k+'"]').onclick();
 return {dom,w,logs,denied,trail,mobile,desktop,open,error:()=>error};
}

test('menu back follows actual visited tabs, skips same-menu rerenders and works from desktop or mobile',async()=>{
 const {dom,w,logs,trail,mobile,desktop,open}=setup();
 await w.render();assert.deepEqual(trail(),['dashboard']);assert.equal(mobile(),null);
 open('rekap_produksi');
 assert.equal(mobile().getAttribute('aria-label'),'Kembali ke Dashboard');
 await w.render();open('rekap_produksi');assert.deepEqual(trail(),['dashboard','rekap_produksi']);
 // Programmatic transitions (e.g. Dashboard to Estimasi) are recorded too.
 w.tab='estimasi';await w.render();open('rhpp');
 assert.deepEqual(trail(),['dashboard','rekap_produksi','estimasi','rhpp']);
 assert.equal(desktop().getAttribute('aria-label'),'Kembali ke Estimasi');
 await desktop().onclick();
 assert.equal(w.tab,'estimasi');assert.deepEqual(trail(),['dashboard','rekap_produksi','estimasi']);
 await mobile().onclick();assert.equal(w.tab,'rekap_produksi');
 await mobile().onclick();assert.equal(w.tab,'dashboard');assert.equal(mobile(),null);
 assert.deepEqual(trail(),['dashboard']);assert.deepEqual(logs.at(-1),['MENU_OPEN','dashboard']);
 dom.window.close();
});

test('back ignores newly restricted menus and clears navigation on account change',async()=>{
 const {dom,w,denied,trail,mobile,open}=setup();
 await w.render();open('rhpp');open('rekap_produksi');denied.add('rhpp');
 assert.equal(w.previousAppMenuIndex(w.__bmsMenuTrail),0);
 await mobile().onclick();
 assert.equal(w.tab,'dashboard');assert.deepEqual(trail(),['dashboard']);
 open('rekap_produksi');w.resetAppSessionState();
 assert.equal(w.__bmsMenuTrail,undefined);assert.equal(w.tab,'dashboard');
 w.profile={role:'PPL',full_name:'Uji PPL'};await w.render();assert.equal(mobile(),null);
 dom.window.close();
});

test('failed back navigation preserves the previous menu and can be retried',async()=>{
 const {dom,w,trail,mobile,open,error}=setup();
 await w.render();open('rekap_produksi');
 const render=w.render;w.render=async()=>{throw Error('Koneksi terputus')};
 await mobile().onclick();assert.equal(w.tab,'rekap_produksi');
 assert.deepEqual(trail(),['dashboard','rekap_produksi']);assert.equal(mobile().disabled,false);assert.equal(error(),'Koneksi terputus');
 w.render=render;await mobile().onclick();assert.equal(w.tab,'dashboard');assert.equal(mobile(),null);
 dom.window.close();
});
