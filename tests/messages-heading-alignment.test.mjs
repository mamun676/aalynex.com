import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const creator=readFileSync(new URL('../js/creator.js',import.meta.url),'utf8');
const freelancer=readFileSync(new URL('../js/freelancer.js',import.meta.url),'utf8');
const html=readFileSync(new URL('../index.html',import.meta.url),'utf8');
test('Messages headings have identical markup',()=>{
 const heading=s=>s.match(/<div class="page-head"><h2>Messages<\/h2>[\s\S]*?<\/div>/)[0];
 assert.equal(heading(creator),'<div class="page-head"><h2>Messages</h2></div>');
 assert.equal(heading(creator),heading(freelancer));
});
for(const [role,source] of [['Creator',creator],['Freelancer',freelancer]]){
 const render=source.slice(source.indexOf('m.innerHTML = html;\nif (p === \'chat\') {'),source.indexOf('  // Only a click-driven render animates.'));
 function simulate(p,quiet,keepReading){
  const calls=[],inner={scrollTop:0};
  const m={set innerHTML(v){calls.push('paint')},scrollTo(o){calls.push('outer:'+o.top+':'+o.behavior)},querySelector(){return inner}};
  new Function('m','html','p','quiet','keepReading','oldPeer','currentChatUserId','oldTop','scrollChatToBottom',render)(m,'',p,quiet,keepReading,'a','a',420,()=>calls.push('bottom'));
  return {calls,inner};
 }
 test(role+' Messages entry resets outer scroll and keeps latest message opening',()=>{
  assert.deepEqual(simulate('chat',false,false).calls,['paint','outer:0:instant','bottom']);
 });
 test(role+' quiet chat update retains manual reading position',()=>{
  const result=simulate('chat',true,true);
  assert.deepEqual(result.calls,['paint']);assert.equal(result.inner.scrollTop,420);
 });
 test(role+' unrelated pages retain original behavior',()=>{
  assert.deepEqual(simulate('home',false,false).calls,['paint']);
 });
}
test('only updated dashboard scripts have heading alignment cache suffix',()=>{
 for(const role of ['creator','freelancer']) assert.match(html,new RegExp('js/'+role+'\\.js\\?v=[^"]+-heading-align'));
});
