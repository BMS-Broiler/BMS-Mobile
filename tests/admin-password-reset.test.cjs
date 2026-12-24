const {test}=require('node:test');
const assert=require('node:assert/strict');
const {readFileSync}=require('node:fs');
const {join}=require('node:path');
const {runInNewContext}=require('node:vm');
const {stripTypeScriptTypes}=require('node:module');
const {JSDOM}=require('jsdom');
const read=p=>readFileSync(join(__dirname,'..',p),'utf8');
const adminId='11111111-1111-4111-8111-111111111111',targetId='22222222-2222-4222-8222-222222222222';
const fixturePassword='Fixture-Reset-2026!';
const edge=stripTypeScriptTypes(read('supabase/functions/admin-reset-bms-password/index.ts').replace(/^import[^\n]*\n/gm,''));
function edgeFixture({role='ADMIN',active=true,validAuth=true,targetExists=true,updateError=false}={}){
  let handler;const updates=[];const calls=[];
  const createClient=(_url,key)=>key==='anon'?{auth:{getUser:async token=>({data:{user:validAuth&&token==='test-token'?{id:adminId}:null},error:null})}}:{
    from:table=>({select:fields=>({eq:(_col,id)=>({maybeSingle:async()=>{calls.push({table,fields,id});return {data:id===adminId?{role,active}:targetExists?{user_id:targetId}:null,error:null};}})})}),
    auth:{admin:{updateUserById:async(id,value)=>{updates.push([id,JSON.parse(JSON.stringify(value))]);return {data:{user:updateError?null:{id}},error:updateError?new Error('provider detail'):null};}}}
  };
  runInNewContext(edge,{Response,TextEncoder,createClient,Deno:{env:{get:k=>({SUPABASE_URL:'https://fixture.invalid',SUPABASE_ANON_KEY:'anon',SUPABASE_SERVICE_ROLE_KEY:'server-only'})[k]},serve:fn=>handler=fn}});
  const request=(body,token='test-token')=>handler(new Request('https://fixture.invalid/reset',{method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)}));
  return {request,updates,calls};
}
test('server resets only the selected user password after real auth and active ADMIN validation',async()=>{
  const f=edgeFixture();const r=await f.request({user_id:targetId,password:fixturePassword,role:'OWNER',email:'untrusted@invalid'});
  assert.equal(r.status,200);assert.deepEqual(await r.json(),{ok:true});assert.deepEqual(f.updates,[[targetId,{password:fixturePassword}]]);assert.equal(f.calls[0].id,adminId);assert.equal(f.calls[1].id,targetId);
});
test('server rejects missing/invalid session, non-admin and inactive admin before mutation',async()=>{
  for(const [f,token,status] of [[edgeFixture(),null,401],[edgeFixture({validAuth:false}),'test-token',401],[edgeFixture({role:'OWNER'}),'test-token',403],[edgeFixture({role:'LOGISTIK'}),'test-token',403],[edgeFixture({active:false}),'test-token',403]]){
    const r=await f.request({user_id:targetId,password:fixturePassword},token);assert.equal(r.status,status);assert.equal(f.updates.length,0);
  }
});
test('server rejects short, overlong, malformed, self and nonexistent user requests',async()=>{
  for(const [body,stat] of [[{user_id:targetId,password:'short'},400],[{user_id:targetId,password:'x'.repeat(73)},400],[{user_id:'invalid',password:fixturePassword},400],[{user_id:adminId,password:fixturePassword},400],[{user_id:targetId,password:fixturePassword},404]]){
    const f=edgeFixture({targetExists:stat!==404});const r=await f.request(body);assert.equal(r.status,stat);assert.equal(f.updates.length,0);
  }
});
test('provider failure does not expose password, tokens or raw errors',async()=>{
  const f=edgeFixture({updateError:true});const r=await f.request({user_id:targetId,password:fixturePassword});assert.equal(r.status,400);const s=await r.text();assert.doesNotMatch(s,/provider detail|Fixture-Reset|test-token|server-only/);
});
async function uiFixture(role){
  const dom=new JSDOM('<div id="root"></div>',{runScripts:'outside-only'});const w=dom.window,root=w.document.getElementById('root'),calls=[],messages=[];
  const rows=[{user_id:adminId,full_name:'Admin Test',email:'admin@fixture.invalid',role:'ADMIN',active:true},{user_id:targetId,full_name:'User Test',email:'user@fixture.invalid',role:'LOGISTIK',active:true}];w.HTMLElement.prototype.scrollIntoView=function(){};
  Object.assign(w,{root,profile:{role},session:{user:{id:adminId}},TextEncoder,esc:s=>String(s??'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/"/g,'&quot;'),layout:html=>root.innerHTML=html,attachListFilter:()=>{},msg:(s,ok)=>messages.push({s,ok}),db:{rpc:async()=>({data:rows,error:null}),from:()=>({select:()=>({order:async()=>({data:rows,error:null})})}),functions:{invoke:async(name,args)=>{calls.push(JSON.parse(JSON.stringify({name,args})));return {data:{ok:true},error:null};}}}});
  const source=read('modules/bms-rhpp-users.js');w.eval(source.slice(source.indexOf('async function users(){')));await w.users();return {w,root,calls,messages,close:()=>w.close()};
}
test('administrator reset form targets only another account, validates confirmation, clears on cancel and success',async()=>{
  const f=await uiFixture('ADMIN');try{
    const btns=f.root.querySelectorAll('[data-reset-user-password]');assert.equal(btns.length,1);assert.equal(btns[0].dataset.resetUserPassword,targetId);
    const panel=f.root.querySelector('#resetUserPasswordPanel'),form=f.root.querySelector('#resetUserPasswordForm');btns[0].click();assert.equal(panel.hidden,false);
    form.elements.password.value=fixturePassword;form.elements.confirm_password.value='Mismatch';await form.onsubmit({preventDefault(){}});assert.equal(f.calls.length,0);assert.match(f.messages.at(-1).s,/tidak sama/);
    f.root.querySelector('#cancelUserPasswordReset').click();assert.equal(panel.hidden,true);assert.equal(form.elements.password.value,'');
    btns[0].click();form.elements.password.value=fixturePassword;form.elements.confirm_password.value=fixturePassword;await form.onsubmit({preventDefault(){}});
    assert.deepEqual(f.calls,[{name:'admin-reset-bms-password',args:{body:{user_id:targetId,password:fixturePassword}}}]);assert.equal(panel.hidden,true);assert.equal(form.elements.password.value,'');assert.equal(f.messages.at(-1).ok,true);
  }finally{f.close();}
});
test('Owner can only view users; other roles cannot open the user master',async()=>{
  for(const role of ['OWNER','LOGISTIK','PPL','MARKETING','KEUANGAN']){const f=await uiFixture(role);try{assert.equal(f.root.querySelectorAll('[data-reset-user-password]').length,0);assert.equal(f.root.querySelector('#resetUserPasswordForm'),null);}finally{f.close();}}
});
