const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const source=fs.readFileSync(path.join(__dirname,'../modules/bms-expedition-reports.js'),'utf8'),ctx=vm.createContext({});vm.runInContext(source,ctx);
const data={trips:[{id:'A',trip_date:'2026-11-10',driver:'Sopir A',vehicle:'D 1',mts_sj:'SJ1'},{id:'B',trip_date:'2026-11-11',driver:'Sopir B',vehicle:'D 2',reference:'KAS_JALAN_PENDING_SJ',total_qty:null},{id:'C',trip_date:'2026-11-11',driver:'Sopir A',vehicle:'D 1',total_qty:30}],destinations:[{trip_id:'A',line_no:1,destination_name:'Tujuan A',cargo:'Pakan',qty:10,unit:'ZAK'},{trip_id:'A',line_no:2,destination_name:'Tujuan B',cargo:'Pakan',qty:100,unit:'kg'}],links:[{trip_id:'A',invoice_id:'I'},{trip_id:'A',invoice_id:'I'}],invoices:[{id:'I',invoice_number:'INV1',status:'ISSUED'}]};
test('report counts trips once, retains multi-destinations and keeps different units separate',()=>{
 const m=ctx.logisticsExpeditionReportModel(data);assert.equal(m.rows.length,3);assert.equal(m.billed,1);assert.equal(m.pending,1);assert.equal(m.unbilled,1);assert.equal(m.quantities.find(q=>q.unit==='zak').quantity,10);assert.equal(m.quantities.find(q=>q.unit==='kg').quantity,100);assert.equal(m.unknownQuantity,2);assert.equal(m.rows.find(r=>r.id==='A').invoice,'INV1 (ISSUED)');assert.match(m.rows.find(r=>r.id==='A').destination,/Tujuan A.*Tujuan B/);assert.equal(m.crew.find(c=>c.driver==='Sopir A').trips,2);
});
test('report filters date driver vehicle status and search together',()=>{
 const m=ctx.logisticsExpeditionReportModel(data,{from:'2026-11-10',to:'2026-11-10',driver:'Sopir A',vehicle:'D 1',status:'SUDAH INVOICE',search:'tujuan b'});assert.equal(m.rows.length,1);assert.equal(ctx.logisticsExpeditionReportModel(data,{from:'2026-11-12'}).rows.length,0);assert.equal(ctx.logisticsExpeditionReportModel(data,{status:'MENUNGGU SJ'}).rows[0].id,'B');
});
test('missing quantities remain unavailable while recorded zero stays zero',()=>{
 const m=ctx.logisticsExpeditionReportModel({trips:[{id:'Z'}],destinations:[{trip_id:'Z',qty:0,unit:'kg'},{trip_id:'Z',qty:null,unit:'zak'}]});assert.equal(m.quantities[0].quantity,0);assert.equal(m.rows[0].quantityLines[1].quantity,null);assert.equal(m.unknownQuantity,1);
});

test('same destination appears once in report but all feed quantities remain',()=>{
 const input={trips:[{id:'A'}],destinations:[
  {trip_id:'A',line_no:1,destination_name:'Putri B Bantrangsana',cargo:'CBC',qty:40,unit:'zak'},
  {trip_id:'A',line_no:2,destination_name:'Putri B Bantrangsana',cargo:'BSC',qty:120,unit:'zak'},
  {trip_id:'A',line_no:3,destination_name:'Putri D Cicurug',cargo:'BSC',qty:160,unit:'zak'}]};
 const m=ctx.logisticsExpeditionReportModel(input);assert.equal(m.rows[0].destination,'Putri B Bantrangsana • Putri D Cicurug');assert.equal(m.rows[0].cargo,'CBC • BSC • BSC');assert.equal(m.quantities[0].quantity,320);
});


test('Bounty and BRU combine without mixing units, invoice namespaces or cancelled trips',()=>{
 const all={...data,bruTrips:[
  {id:'A',trip_date:'2026-11-12',sj_number:'BRU-1',driver_name:'Sopir A',vehicle_number:'D 1',area_name_snapshot:'Majalengka',destination_names_snapshot:'Kandang C',cargo_name:'Pakan',quantity:7.5,status:'SUDAH_INV'},
  {id:'B2',trip_date:'2026-11-12',sj_number:'BRU-2',driver_name:'BRU Only',vehicle_number:'D 3',quantity:8,status:'BELUM_INV'},
  {id:'B3',trip_date:'2026-11-13',sj_number:'BRU-3',quantity:99,status:'BATAL'}
 ],bruLinks:[{trip_id:'A',invoice_id:'I'},{trip_id:'A',invoice_id:'I'}],bruInvoices:[{id:'I',invoice_number:'BRU-INV',status:'LUNAS'}]};
 const m=ctx.logisticsExpeditionReportModel(all);
 assert.equal(m.rows.length,5);assert.equal(m.bountyCount,3);assert.equal(m.bruCount,2);
 assert.equal(m.billed,2);assert.equal(m.unbilled,2);assert.equal(m.pending,1);
 assert.equal(m.quantities.find(q=>q.unit==='ton').quantity,15.5);
 assert.equal(m.quantities.find(q=>q.unit==='zak').quantity,10);
 assert.equal(m.rows.find(r=>r.kind==='BRU'&&r.id==='A').invoice,'BRU-INV (LUNAS)');
 assert.equal(m.rows.find(r=>r.kind==='BOUNTY'&&r.id==='A').invoice,'INV1 (ISSUED)');
 assert.equal(ctx.logisticsExpeditionReportModel(all,{driver:'Sopir A'}).rows.length,3);
 assert.equal(ctx.logisticsExpeditionReportModel(all,{kind:'BRU',driver:'Sopir A',from:'2026-11-12',to:'2026-11-12',status:'SUDAH INVOICE',search:'kandang c'}).rows[0].mts_sj,'BRU-1');
 assert.equal(ctx.logisticsExpeditionReportModel(all,{kind:'BOUNTY'}).rows.length,3);
 const logistics=ctx.logisticsExpeditionReportModel({...all,bruLinks:[],bruInvoices:[]},{kind:'BRU'});
 assert.equal(logistics.billed,1);assert.equal(logistics.rows.find(r=>r.id==='A').invoice,'Nomor belum tersedia');
 assert.match(source,/bindHtmlExportActions\(\{elementId:'expLogReport'/);
});
