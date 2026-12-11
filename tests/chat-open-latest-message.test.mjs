import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const chat=readFileSync(new URL('../js/chat.js',import.meta.url),'utf8');
const creator=readFileSync(new URL('../js/creator.js',import.meta.url),'utf8');
const freelancer=readFileSync(new URL('../js/freelancer.js',import.meta.url),'utf8');
const html=readFileSync(new URL('../index.html',import.meta.url),'utf8');
const helper=chat.slice(chat.indexOf('const axChatScrollTickets'),chat.indexOf('function chatBack()'));
function box(height=2400) {
 let top=0;
 return {scrollHeight:height,clientHeight:400,writes:0,nextHeight:height,
  get scrollTop(){return top},
  set scrollTop(v){top=Math.max(0,Math.min(v,this.scrollHeight-this.clientHeight));this.writes++},
  set innerHTML(_){this.scrollHeight=this.nextHeight;top=0;}
 };
}
function fixture() {
 let el=box(); const frames=[];
 const deps={CU:{id:'a'},currentChatUserId:'b',window:{_accountSessionEpoch:1},
  document:{getElementById:()=>el},requestAnimationFrame:fn=>frames.push(fn)};
 const api=new Function('deps','with(deps){'+helper+'\nreturn {scrollChatToBottom,axRepaintChatMessages};}')(deps);
 return {api,deps,frames,get el(){return el},replace(){el=box();return el},flush(){while(frames.length)frames.shift()();}};
}
test('new long chat starts at bottom synchronously, before animation frame',()=>{
 const f=fixture();f.api.scrollChatToBottom();assert.equal(f.el.scrollTop,2000);f.flush();assert.equal(f.el.scrollTop,2000);
});
test('empty or short conversation remains at zero without overflow',()=>{
 const f=fixture();f.el.scrollHeight=200;f.api.scrollChatToBottom();f.flush();assert.equal(f.el.scrollTop,0);
});
test('late layout growth during first frames keeps latest visible',()=>{
 const f=fixture();f.api.scrollChatToBottom();f.el.scrollHeight=2800;f.flush();assert.equal(f.el.scrollTop,2400);
});
test('manual scroll up cancels pending bottom adjustment',()=>{
 const f=fixture();f.api.scrollChatToBottom();f.el.scrollTop=1000;f.flush();assert.equal(f.el.scrollTop,1000);
});
test('replacing conversation panel invalidates old frame',()=>{
 const f=fixture();f.api.scrollChatToBottom();const old=f.el;const writes=old.writes;const next=f.replace();f.flush();assert.equal(old.writes,writes);assert.equal(next.writes,0);
});
test('switching peer invalidates old frame even if element reused',()=>{
 const f=fixture();f.api.scrollChatToBottom();const writes=f.el.writes;f.deps.currentChatUserId='c';f.flush();assert.equal(f.el.writes,writes);
});
test('account epoch change invalidates old frame',()=>{
 const f=fixture();f.api.scrollChatToBottom();const writes=f.el.writes;f.deps.window._accountSessionEpoch++;f.flush();assert.equal(f.el.writes,writes);
});
test('incoming render follows latest only when already near bottom',()=>{
 const f=fixture();f.el.scrollTop=1980;f.el.nextHeight=3000;f.api.axRepaintChatMessages(f.el,'new');assert.equal(f.el.scrollTop,2600);f.flush();assert.equal(f.el.scrollTop,2600);
});
test('background render while reading older messages preserves scroll',()=>{
 const f=fixture();f.el.scrollTop=500;f.el.nextHeight=3000;f.api.axRepaintChatMessages(f.el,'new');f.flush();assert.equal(f.el.scrollTop,500);
});
test('background repaint invalidates a queued scroll after reader moves up',()=>{
 const f=fixture();f.api.scrollChatToBottom();f.el.scrollTop=600;f.el.nextHeight=3000;f.api.axRepaintChatMessages(f.el,'new');f.flush();assert.equal(f.el.scrollTop,600);
});
test('both initial dashboard message renderers scroll newly inserted thread and preserve quiet reading',()=>{
 for(const source of [creator,freelancer]){
  assert.match(source,/m\.innerHTML = html;\s*if \(p === 'chat'\) \{[\s\S]*?keepReading[\s\S]*?else scrollChatToBottom\(\)/);
  assert.equal((source.match(/axRepaintChatMessages\(el, msgHtml\)/g)||[]).length,2);
 }
});
test('explicit thread switch keeps original mobile reveal and calls bottom positioning',()=>{
 assert.match(chat,/classList\.add\('show-chat'\);\s*const msgEl = document\.getElementById\('chat-msgs-el'\);\s*if \(msgEl\) scrollChatToBottom\(\)/);
});
test('realtime, polling and legacy lookup use reading-position preserving repaint',()=>{
 assert.match(chat,/axRepaintChatMessages\(el, renderMsgs\(msgs, myId\)\)/);
 assert.equal((chat.match(/axRepaintChatMessages\(el, renderMsgs\(allMsgs\[key\], CU.id\)\)/g)||[]).length,2);
 assert.match(chat,/axRepaintChatMessages\(box,renderMsgs/);
});
test('all three changed production scripts have new cache versions',()=>{
 for(const script of ['chat','creator','freelancer'])assert.match(html,new RegExp('js/'+script+'\\.js\\?v=[^"]+-chat-scroll-20261211'));
});
