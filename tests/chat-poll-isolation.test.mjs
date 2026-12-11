import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('../js/chat.js', import.meta.url), 'utf8');
const code = source.slice(source.indexOf('let _chatPollInterval = null;'), source.indexOf('async function axLegacyAttachmentSendMsg'));
function setup() {
  const state = { CU:{id:'a'}, currentChatUserId:'b', window:{_accountSessionEpoch:1} };
  let messages = {}, saves = 0, renders = 0, polls = [], fetches=0, resolve;
  const query = {select(){return this},eq(){return this},gte(){return this},order(){fetches++;return new Promise(r=>{resolve=r})}};
  const ctx = {...state, supaClient:{from:()=>query}, DB:{messages:()=>structuredClone(messages),saveMessages:v=>{messages=v;saves++}},
    setInterval:fn=>{polls.push(fn);return polls.length},clearInterval:()=>{},
    getOrCreateConversation:async()=> 'conv', axChatObserveRow:()=>{},renderedMessageIds:new Set(),
    document:{getElementById:()=>({set innerHTML(v){renders++}})},renderMsgs:()=>'',axRepaintChatMessages:(el,html)=>{el.innerHTML=html},updateChatSidebarPreviews:()=>{}};
  const api=runInNewContext(code+'\n({startChatPolling,stopChatPolling})',ctx);
  const row={id:'m1',conversation_id:'conv',sender_id:'b',text:'hi',created_at:'2026-12-10T00:00:00Z'};
  const begin=async()=>{api.startChatPolling();const pending=polls.at(-1)();await Promise.resolve();return {pending}};
  return {api,ctx,begin,row,finish:(data=[row])=>resolve({data}), stats:()=>({saves,renders,fetches,messages}), put:m=>{messages=m},tick:()=>polls.at(-1)()};
}
test('normal poll saves and renders once',async()=>{const s=setup();const {pending}=await s.begin();s.finish();await pending;assert.equal(s.stats().saves,1);assert.equal(s.stats().renders,1);});
test('peer switch discards stale response',async()=>{const s=setup();const {pending}=await s.begin();s.ctx.currentChatUserId='c';s.finish();await pending;assert.equal(s.stats().saves,0);});
test('logout or account epoch change discards stale response',async()=>{const s=setup();const {pending}=await s.begin();s.ctx.window._accountSessionEpoch++;s.finish();await pending;assert.equal(s.stats().renders,0);});
test('stop and restart invalidates previous request even with same peer',async()=>{const s=setup();const {pending}=await s.begin();s.api.stopChatPolling();s.api.startChatPolling();s.finish();await pending;assert.equal(s.stats().saves,0);});
test('overlapping ticks cannot start another fetch',async()=>{const s=setup();const {pending}=await s.begin();await s.tick();assert.equal(s.stats().fetches,1);s.finish();await pending;});
test('realtime additions during fetch survive and duplicate rows are ignored',async()=>{const s=setup();const {pending}=await s.begin();s.put({'a_b':[{id:'rt',time:Date.parse('2026-12-10T00:00:01Z')}]});s.finish([s.row,s.row]);await pending;assert.deepEqual(s.stats().messages.a_b.map(x=>x.id),['m1','rt']);});
test('unexpected conversation or sender is ignored',async()=>{const s=setup();const {pending}=await s.begin();s.finish([{...s.row,conversation_id:'other'},{...s.row,sender_id:'x'}]);await pending;assert.equal(s.stats().saves,0);});
