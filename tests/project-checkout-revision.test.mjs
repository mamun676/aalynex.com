import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');
const helperSource = read('js/ax-delivery-revisions.js');
const paymentSource = read('js/payments.js');
const chatSource = read('js/chat.js');
const chatFunction = chatSource.slice(chatSource.indexOf('async function axPayInChat('), chatSource.indexOf('\nfunction triggerApproveAndPay('));
const id = n => String(n).padStart(8,'0')+'-1111-4111-8111-111111111111';
const p = {id:id(50),creatorId:id(51),freelancerId:id(60),title:'Reel',editedUploaded:true};
const message = (n,time,kind,previewId=null) => ({
 id:id(n),time,from:p.freelancerId,
 text:kind==='preview'?'Project Preview: Reel':'Final Delivery'+(previewId?' [AXPV:'+previewId+']':''),
 file_url:'users/'+p.freelancerId+'/projects/'+p.id+'/'+kind+'/'+id(n)+'.mp4'
});
const preview=message(1,1,'preview'),final=message(2,2,'final',preview.id);
const nextPreview=message(3,3,'preview'),nextFinal=message(4,4,'final',nextPreview.id);
const expected={previewId:preview.id,finalId:final.id,previewKey:preview.file_url,finalKey:final.file_url};
const copy = x => JSON.parse(JSON.stringify(x));

function harness(options={}) {
 const key=[p.creatorId,p.freelancerId].sort().join('_');
 const state={messages:options.messages||[preview,final],calls:[],toasts:[],opened:0,sync:0};
 const CU={id:p.creatorId,role:'creator',name:'Creator',email:'creator@example.test'};
 class Razorpay {
  constructor(config){state.checkout=config;}
  on(){}
  open(){state.opened++;}
 }
 const context={
  console, CU, window:{_accountSessionEpoch:1,Razorpay,addEventListener(){}},
  URL,location:{href:'https://aalynex.example/'}, document:{querySelectorAll(){return [];}},
  activeManageProjectId:p.id,DB:{projects:()=>[p],messages:()=>({[key]:state.messages})},
  supaClient:{auth:{getSession:async()=>({data:{session:{user:{id:CU.id}}}})},functions:{invoke:async(name,{body})=>{
   state.calls.push({name,body:copy(body)});
   if(name==='project-media-v2')return {data:{projectId:p.id,...options.paymentState}};
   if(name==='project-recover-v2')return {data:{project_id:p.id,status:options.recovery||'no_managed_checkout'}};
   if(name==='project-billing-readiness-v1'){
    if(options.duringReadiness)options.duringReadiness(state,context);
    return {data:{projectId:p.id,canStartCheckout:true}};
   }
   if(name==='project-order-v2'){
    if(options.orderError)return {error:{context:{status:422,clone:()=>({json:async()=>({error:'Delivery revision could not be verified.'})})}}};
    return {data:{id:'order_Test123',project_id:p.id,amount:20600,currency:'INR',key_id:'rzp_live_mock',revision:options.responseRevision===undefined?body.revision:options.responseRevision}};
   }
   throw Error('Unexpected invoke: '+name);
  }}},
  syncFromSupabase:async()=>{state.sync++;},showToast:(message)=>state.toasts.push(message),
  axCheckVerifiedChatPayment:async()=>{if(options.duringChatPreflight)options.duringChatPreflight(state,context);return {};},
  axBillingReady:new Map([[p.id,{canStartCheckout:true}]]),axBillingKey:x=>x,
  axBillingText:x=>x,axRefreshBillingStatus:async()=>{}
 };
 const api=runInNewContext(helperSource+'\n'+paymentSource+'\n'+chatFunction+'\n({completePayment,axPayInChat,axDeliveryRevision})',context);
 return {state,...api};
}
const order = h=>h.state.calls.find(c=>c.name==='project-order-v2');

test('project payment page sends exact reviewed revision to order API',async()=>{
 const h=harness();await h.completePayment();
 assert.deepEqual(order(h).body,{projectId:p.id,revision:expected});
 assert.equal(h.state.opened,1);
});
test('chat Pay sends exact selected final revision',async()=>{
 const h=harness();await h.axPayInChat(p.id,final.id);
 assert.deepEqual(order(h).body,{projectId:p.id,revision:expected});
 assert.equal(h.state.opened,1);
});
test('old chat final cannot be paid after newer complete revision',async()=>{
 const h=harness({messages:[preview,final,nextPreview,nextFinal]});await h.axPayInChat(p.id,final.id);
 assert.equal(order(h),undefined);assert.equal(h.state.opened,0);
});
test('new preview awaiting its final blocks both entry paths',async()=>{
 const a=harness({messages:[preview,final,nextPreview]});await a.completePayment();
 const b=harness({messages:[preview,final,nextPreview]});await b.axPayInChat(p.id,final.id);
 assert.equal(order(a),undefined);assert.equal(order(b),undefined);
});
test('absent cached messages refresh for review without starting an order',async()=>{
 const h=harness({messages:[]});await h.completePayment();
 assert.equal(h.state.sync,1);assert.equal(order(h),undefined);
});
test('a new delivery arriving during chat preflight is not substituted',async()=>{
 const h=harness({duringChatPreflight:s=>s.messages=[preview,final,nextPreview,nextFinal]});await h.axPayInChat(p.id,final.id);
 assert.equal(order(h),undefined);assert.equal(h.state.opened,0);
});
test('revision changed during billing readiness blocks checkout',async()=>{
 const h=harness({duringReadiness:s=>s.messages=[preview,final,nextPreview,nextFinal]});await h.completePayment();
 assert.equal(order(h),undefined);
});
test('backend response with different revision never opens Razorpay',async()=>{
 const h=harness({responseRevision:{...expected,finalId:nextFinal.id}});await h.completePayment();
 assert.ok(order(h));assert.equal(h.state.opened,0);
});
test('422 rejection never opens Razorpay and shows error',async()=>{
 const h=harness({orderError:true});await h.completePayment();
 assert.equal(h.state.opened,0);assert.match(h.state.toasts.at(-1),/revision could not be verified/);
});
test('already paid project cannot start another charge',async()=>{
 const h=harness({paymentState:{paid:true,verified:true,downloadUnlocked:true}});await h.completePayment();
 assert.equal(order(h),undefined);assert.equal(h.state.opened,0);
});
test('unresolved prior checkout cannot create another order',async()=>{
 const h=harness({recovery:'pending'});await h.completePayment();
 assert.equal(order(h),undefined);assert.equal(h.state.opened,0);
});
test('malformed object keys are rejected before order request',async()=>{
 const h=harness({messages:[preview,{...final,file_url:final.file_url.replace('users/'+p.freelancerId,'users/'+id(80))}]});await h.completePayment();
 assert.equal(order(h),undefined);
});
test('repeated Pay click while checkout busy cannot create another order',async()=>{
 const h=harness();await Promise.all([h.completePayment(),h.completePayment()]);
 assert.equal(h.state.calls.filter(c=>c.name==='project-order-v2').length,1);
 assert.equal(h.state.opened,1);
});

test('project payment page offers a link to review the assigned editor delivery',()=>{
 const source=read('js/creator.js');
 assert.match(source,/axReviewProjectDelivery/);
 assert.match(paymentSource,/currentChatUserId=project.freelancerId/);
 assert.match(read('js/utils.js'),/'axReviewProjectDelivery'/);
});
