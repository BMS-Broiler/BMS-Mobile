const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {JSDOM}=require('jsdom');
const source=fs.readFileSync(path.join(__dirname,'../modules/bms-finance.js'),'utf8');
const editor=source.slice(source.indexOf('function financeBountyRate('),source.indexOf('async function financeExpeditionBusinessPage('));
const destinations=[{id:'a',code:'A',name:'Bantrangsana'},{id:'b',code:'B',name:'Cicurug'}];
const feeds=[{id:'1',name:'Pakan CBC'},{id:'2',name:'Pakan BSC'}];
function setup(initial=[]){
  const dom=new JSDOM('<form><div id="groups"></div><button id="add" type="button">Tambah Tujuan</button></form>',{runScripts:'outside-only'});
  const w=dom.window,wrap=w.document.getElementById('groups'),add=w.document.getElementById('add');
  Object.assign(w,{esc:x=>String(x??'').replace(/&/g,'&amp;').replace(/"/g,'&quot;').replace(/</g,'&lt;'),fmtNumber:x=>String(x),normalizeInputID:x=>Number.isFinite(Number(x))?Number(x):null});
  w.eval(editor);
  const instance=w.financeExpeditionDestinationEditor(wrap,add,destinations,feeds,initial);
  return {dom,wrap,add,instance};
}
function fill(row,cargo,qty){
  row.querySelector('.fx-dest-cargo-search').value=cargo;
  row.querySelector('.fx-dest-qty').value=qty;
}
test('one destination may contain multiple feed lines, then a separate destination',()=>{
  const {dom,wrap,add,instance}=setup();
  try{
    const first=wrap.children[0];first.querySelector('.fx-dest-id').value='a';first.querySelector('.fx-dest-mts').value='121133';first.querySelector('.fx-dest-rr').value='130241';
    fill(first.querySelector('.fx-cargo-line'),'Pakan CBC','40');
    first.querySelector('.fx-add-cargo').click();
    fill(first.querySelectorAll('.fx-cargo-line')[1],'Pakan BSC','120');
    assert.equal(wrap.querySelectorAll('.fx-dest-id').length,1);
    add.click();const second=wrap.children[1];second.querySelector('.fx-dest-id').value='b';second.querySelector('.fx-dest-mts').value='121134';second.querySelector('.fx-dest-rr').value='130242';
    fill(second.querySelector('.fx-cargo-line'),'Pakan BSC','160');
    const result=JSON.parse(JSON.stringify(instance.read()));
    assert.equal(result.mts,'121133 / 121134');assert.equal(result.rr,'130241 / 130242');
    assert.deepEqual(result.data.map(x=>[x.mts_sj,x.rr]),[['121133','130241'],['121133','130241'],['121134','130242']]);
    assert.deepEqual(result.data.map(x=>[x.destination_id,x.cargo,x.qty,x.line_no]),[['a','Pakan CBC',40,1],['a','Pakan BSC',120,2],['b','Pakan BSC',160,3]]);
    first.querySelectorAll('.fx-remove-cargo')[1].click();
    assert.equal(first.querySelectorAll('.fx-cargo-line').length,1);
    second.querySelector('.fx-remove-group').click();assert.equal(wrap.children.length,1);
    assert.equal(first.querySelector('.fx-remove-cargo').hidden,true);
  }finally{dom.window.close();}
});
test('correction groups existing rows and preserves legacy feed and notes; rejects invalid qty',()=>{
  const {dom,wrap,instance}=setup([{destination_id:'a',mts_sj:'A1',rr:'R1',cargo:'Pakan CBC',qty:40,unit:'zak'},{destination_id:'a',mts_sj:'A1',rr:'R1',cargo:'Pakan lama',qty:120,unit:'kg',notes:'lama'},{destination_id:'b',mts_sj:'B1',rr:'R2',cargo:'Pakan BSC',qty:160,unit:'zak'}]);
  try{
    assert.equal(wrap.children.length,2);
    assert.equal(wrap.children[0].querySelectorAll('.fx-cargo-line').length,2);
    const result=JSON.parse(JSON.stringify(instance.read()));
    assert.equal(result.mts,'A1 / B1');assert.equal(result.data[1].cargo,'Pakan lama');assert.equal(result.data[1].notes,'lama');assert.equal(result.data[1].unit,'kg');
    wrap.children[0].querySelector('.fx-dest-qty').value='abc';assert.match(instance.read().error,/Qty/);
    wrap.children[0].querySelector('.fx-dest-qty').value='40';
    wrap.children[0].querySelector('.fx-dest-cargo-search').value='Bukan master';assert.match(instance.read().error,/Master Sapronak/);
  }finally{dom.window.close();}
});
test('Bounty create and correction send flattened cargo details and one fare to the existing RPCs',()=>{
  assert.match(source,/const detail=tripEditor\.read\(\);[\s\S]*?finance_save_expedition_trip_atomic[\s\S]*?p_trip_price:tripPrice[\s\S]*?p_destinations:detailData/);
  assert.match(source,/const detail=correctionEditor\.read\(\);[\s\S]*?finance_correct_expedition_trip_v1[\s\S]*?p_trip_price:tripPrice[\s\S]*?p_destinations:detailData/);
});

test('trip list and invoice picker display each destination once without losing cargo lines',()=>{
  const {runInNewContext}=require('node:vm');
  const declarations=source.slice(source.indexOf('  const detailsForTrip=id=>'),source.indexOf('  const invoiceTrips=id=>'));
  const tripDetails=[
    {trip_id:'A',line_no:1,destination_name:'Putri B Bantrangsana',cargo:'Pakan CBC',qty:40,unit:'zak'},
    {trip_id:'A',line_no:2,destination_name:'Putri B Bantrangsana',cargo:'Pakan BSC',qty:120,unit:'zak'},
    {trip_id:'A',line_no:3,destination_name:'Putri D Cicurug',cargo:'Pakan BSC',qty:160,unit:'zak'}
  ];
  const result=runInNewContext(declarations+';({destination:destinationText({id:"A"}),cargo:cargoText({id:"A"}),qty:totalQtyFor({id:"A"}),legacy:destinationText({id:"B",destination:"Tujuan lama"})})',{tripDetails,prodNum:Number,prodFmt:String});
  assert.equal(result.destination,'Putri B Bantrangsana • Putri D Cicurug');
  assert.equal(result.cargo,'Pakan CBC 40 zak • Pakan BSC 120 zak • Pakan BSC 160 zak');
  assert.equal(result.qty,320);
  assert.equal(result.legacy,'Tujuan lama');
});

test('Bounty tariff is date effective and weight is summed once across feed rows',()=>{
  const {dom,wrap,instance,add}=setup();
  try{
    const w=dom.window, route={tariff_per_kg:158,tariff_per_kg_from:'2026-12-21'};
    assert.equal(w.financeBountyRate(route,'2026-12-20'),null);
    assert.equal(w.financeBountyRate(route,'2026-12-21'),158);
    assert.equal(w.financeBountyRate({},'2026-12-21'),null);
    assert.equal(instance.weight(),null);
    const first=wrap.children[0];
    fill(first.querySelector('.fx-cargo-line'),'Pakan CBC','40');
    first.querySelector('.fx-add-cargo').click();
    fill(first.querySelectorAll('.fx-cargo-line')[1],'Pakan BSC','120');
    assert.equal(instance.weight(),8000);
    assert.equal(Math.round(instance.weight()*158),1264000);
    let updates=0;instance.onChange(()=>updates++);
    add.click();
    assert.equal(instance.weight(),null);
    const row=wrap.children[1].querySelector('.fx-cargo-line');
    fill(row,'Pakan BSC','1000');row.querySelector('.fx-dest-unit').value='kg';
    row.querySelector('.fx-dest-unit').dispatchEvent(new w.Event('change',{bubbles:true}));
    assert.equal(instance.weight(),9000);
    assert.ok(updates>0);
    row.querySelector('.fx-dest-unit').value='ekor';assert.equal(instance.weight(),null);
    wrap.children[1].querySelector('.fx-remove-group').click();
    assert.equal(instance.weight(),8000);
  }finally{dom.window.close();}
});
