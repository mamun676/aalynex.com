import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const main = readFileSync(new URL('../js/main.js', import.meta.url), 'utf8');
const utils = readFileSync(new URL('../js/utils.js', import.meta.url), 'utf8');
const early = html.match(/<!-- Capture refresh intent[^]*?<script>([^]*?)<\/script>/)[1];
const boot = main.slice(main.indexOf('// Explicit mobile checkout'), main.indexOf('/* ── LOGO DRAG'));
const route = main.slice(main.indexOf('(function initBackButtonRouter()'), main.indexOf('/* ── TUF-style'));
const auth = utils.slice(utils.indexOf('let _axAuthEntryPending'), utils.indexOf('function toggleSidebar'));

function fixture({type='reload',view='creator',search='',legacy=false,landing=true}={}) {
  const events = [], calls = [], removed = [];
  const history = {state:view ? {view,page:'home'} : null, replaceState(s){this.state=s; calls.push(['replace',s]);}};
  const window = {
    history, location:{search}, performance:legacy ? {navigation:{type: type==='reload'?1:0}} : {getEntriesByType:()=>[{type}]},
    isPublicProfileView: new URLSearchParams(search).has('profile'),
    addEventListener:(event,fn)=>events.push([event,fn])
  };
  const document = {getElementById:id=>({classList:{remove:c=>removed.push(c),contains:c=>landing && id==='screen-landing' && c==='active'}})};
  const goAuth = (...args)=>calls.push(['auth',...args]);
  new Function('window','document','URLSearchParams',early)(window,document,URLSearchParams);
  new Function('window','document','URLSearchParams','goAuth',boot)(window,document,URLSearchParams,goAuth);
  new Function('window','history',route)(window,history);
  events.find(([e])=>e==='DOMContentLoaded')[1]();
  return {window,history,calls,removed};
}
for (const role of ['creator','freelancer']) {
  test(role+' dashboard reload restores verified-entry flow and early splash',()=>{
    const f=fixture({view:role});
    assert.equal(f.window._axDashboardRefreshRole,role);
    assert.deepEqual(f.removed,['splash-hide']);
    assert.deepEqual(f.calls,[['auth','login',undefined,role]]);
    assert.equal(f.history.state.view,role);
  });
}
test('ordinary navigation with stale dashboard history never auto-resumes',()=>{
  const f=fixture({type:'navigate'});assert.equal(f.removed.length,0);
  assert.deepEqual(f.calls,[['replace',{view:'landing'}]]);
});
test('browser history restoration is not treated as reload',()=>{
  const f=fixture({type:'back_forward'});assert.equal(f.removed.length,0);assert.equal(f.calls.some(c=>c[0]==='auth'),false);
});
for (const view of ['landing','auth',null]) {
  test('reload of '+view+' stays in ordinary entry flow',()=>{
    const f=fixture({view});assert.equal(f.removed.length,0);assert.equal(f.calls.some(c=>c[0]==='auth'),false);
  });
}
test('public profile route keeps precedence',()=>{
  const f=fixture({search:'?profile=abc'});assert.equal(f.removed.length,0);assert.equal(f.calls.some(c=>c[0]==='auth'),false);
});
test('checkout deep link retains existing explicit login flow',()=>{
  const f=fixture({search:'?checkoutProject=p123'});assert.equal(f.removed.length,0);
  assert.deepEqual(f.calls.filter(c=>c[0]==='auth'),[['auth','login']]);
});
test('legacy navigation timing reload still works',()=>{
  const f=fixture({legacy:true});assert.equal(f.window._axDashboardRefreshRole,'creator');
});
test('splash capture precedes landing markup and router script',()=>{
  assert.ok(html.indexOf('<!-- Capture refresh intent')<html.indexOf('id="screen-landing"'));
  assert.ok(html.includes('js/main.js?v=20261211-dashboard-refresh'));
  assert.ok(html.includes('js/utils.js?v=20261211-dashboard-refresh'));
});
function authFixture(user) {
  const calls=[];
  const deps={window:{},document:{getElementById:()=>({querySelectorAll:()=>[],scrollTop:10})},
    showSplash:()=>calls.push('splash'),axSavedWorkspaceUser:async()=>user,
    currentCreatorPage:'settings',currentFreelancerPage:'settings',
    closeSidebar:role=>calls.push('close:'+role),loginSuccess:async u=>calls.push('dashboard:'+u.role),
    showScreen:id=>calls.push(id),switchTab:tab=>calls.push('tab:'+tab),setSRole:role=>calls.push('signup:'+role),
    setLRole:role=>calls.push('login:'+role),_splashEl:()=>({classList:{remove(){}}}),hideSplash:()=>calls.push('hide')};
  return {calls,deps,go:new Function('deps','with(deps){'+auth+'\nreturn goAuth;}')(deps)};
}
for(const role of ['creator','freelancer']) {
  test('verified '+role+' refresh enters same dashboard and waits for ready',async()=>{
    const f=authFixture({role});await f.go('login',undefined,role);
    assert.deepEqual(f.calls,['splash','close:'+role,'dashboard:'+role,'hide']);
    assert.equal(f.deps[role==='creator'?'currentCreatorPage':'currentFreelancerPage'],'home');
  });
}
test('expired refresh falls back to landing, not login or workspace',async()=>{
  const f=authFixture(null);await f.go('login',undefined,'creator');
  assert.deepEqual(f.calls,['splash','screen-landing','hide']);
});
test('different verified role does not auto-enter on refresh',async()=>{
  const f=authFixture({role:'freelancer'});await f.go('login',undefined,'creator');
  assert.deepEqual(f.calls,['splash','screen-landing','hide']);
});
test('explicit login click still resumes saved workspace',async()=>{
  const f=authFixture({role:'freelancer'});await f.go('login');
  assert.deepEqual(f.calls,['splash','close:freelancer','dashboard:freelancer','hide']);
});
test('explicit login after logout still opens original role form',async()=>{
  const f=authFixture(null);await f.go('login','creator');
  assert.deepEqual(f.calls,['splash','screen-auth','tab:login','login:creator','hide']);
});
test('explicit signup after logout still opens signup form',async()=>{
  const f=authFixture(null);await f.go('signup','freelancer');
  assert.deepEqual(f.calls,['splash','screen-auth','tab:signup','signup:freelancer','hide']);
});
test('duplicate refresh entry is ignored',async()=>{
  const f=authFixture({role:'creator'});await Promise.all([f.go('login',undefined,'creator'),f.go('login',undefined,'creator')]);
  assert.equal(f.calls.filter(c=>c==='dashboard:creator').length,1);
});
