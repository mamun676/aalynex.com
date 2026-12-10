import { test } from 'node:test';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('../js/config.js', import.meta.url), 'utf8');
function eq(actual,expected){if(actual!==expected)throw Error(`Expected ${expected}, got ${actual}`)}
function setup(source){
  const sessionFor=id=>({user:{id},access_token:`token-${id}`});
  let session=sessionFor('creator'),authError=null,listener,now=1000,requests=[],deferred=null,fail=false,empty=false;
  const auth={async getSession(){return {data:{session},error:authError}},onAuthStateChange(fn){listener=fn;return {data:{subscription:{unsubscribe(){}}}}}};
  const window={_accountSessionEpoch:1,supabaseClient:{auth}};
  const fetch=async(_url,options)=>{
    const token=options.headers.Authorization;
    requests.push({token,body:JSON.parse(options.body)});
    if(deferred){const wait=deferred;deferred=null;await wait;}
    return {ok:!fail,status:fail?403:200,json:async()=>({downloadUrl:empty?null:`url:${token}:${requests.length}`})};
  };
  const api=new Function('window','location','fetch','console','Date','URLSearchParams',source+'\nreturn {s3GetUrl,s3UrlCache};')(window,{search:''},fetch,{log(){},warn(){},error(){}},{now:()=>now},class {get(){return null}});
  return {...api,window,requests,
    setUser(id,event='SIGNED_IN'){session=id?sessionFor(id):null;if(event)listener(event,session)},
    advance(ms){now+=ms},setError(value){authError=value},fail(value){fail=value},empty(value){empty=value},
    hold(){let release;deferred=new Promise(r=>release=r);return release}};
}

test("same-account cache hit avoids second signing request", async () => { await (async s=>{const first=await s.s3GetUrl('key');eq(await s.s3GetUrl('key'),first);eq(s.requests.length,1)})(setup(source)); });
test("parallel first requests both complete", async () => { await (async s=>{const out=await Promise.all([s.s3GetUrl('a'),s.s3GetUrl('b')]);eq(out.every(Boolean),true);eq(s.requests.length,2)})(setup(source)); });
test("logout clears cache and denies further lookups", async () => { await (async s=>{await s.s3GetUrl('key');s.setUser(null,'SIGNED_OUT');eq(s.s3UrlCache.size,0);eq(await s.s3GetUrl('key'),null);eq(s.requests.length,1)})(setup(source)); });
test("account switch never reuses another account URL", async () => { await (async s=>{const first=await s.s3GetUrl('key');s.setUser('freelancer');const second=await s.s3GetUrl('key');eq(first===second,false);eq(s.requests[1].token,'Bearer token-freelancer')})(setup(source)); });
test("account change without event still scopes cache", async () => { await (async s=>{const first=await s.s3GetUrl('key');s.setUser('freelancer',null);eq((await s.s3GetUrl('key'))===first,false);eq(s.requests.length,2)})(setup(source)); });
test("late response after account switch is discarded", async () => { await (async s=>{const release=s.hold();const pending=s.s3GetUrl('key');await Promise.resolve();s.setUser('freelancer');const fresh=await s.s3GetUrl('key');release();eq(await pending,null);eq(await s.s3GetUrl('key'),fresh)})(setup(source)); });
test("late response after logout and same-account login is discarded", async () => { await (async s=>{const release=s.hold();const pending=s.s3GetUrl('key');await Promise.resolve();s.setUser(null,'SIGNED_OUT');s.setUser('creator');release();eq(await pending,null);eq(s.s3UrlCache.size,0)})(setup(source)); });
test("app session epoch invalidates same-account cached URL", async () => { await (async s=>{const first=await s.s3GetUrl('key');s.window._accountSessionEpoch++;eq((await s.s3GetUrl('key'))===first,false);eq(s.requests.length,2)})(setup(source)); });
test("expired URL is refreshed", async () => { await (async s=>{const first=await s.s3GetUrl('key');s.advance(13*60*1000+1);eq((await s.s3GetUrl('key'))===first,false)})(setup(source)); });
test("auth errors never return cached URL", async () => { await (async s=>{await s.s3GetUrl('key');s.setError(Error('auth failed'));eq(await s.s3GetUrl('key'),null);eq(s.s3UrlCache.size,0)})(setup(source)); });
test("signer errors and missing URL do not poison cache", async () => { await (async s=>{s.fail(true);eq(await s.s3GetUrl('key'),null);s.fail(false);s.empty(true);eq(await s.s3GetUrl('key'),null);eq(s.s3UrlCache.size,0);s.empty(false);eq(Boolean(await s.s3GetUrl('key')),true)})(setup(source)); });
test("project media remains blocked from generic signer", async () => { await (async s=>{let rejected=false;try{await s.s3GetUrl('bucket/projects/p1/final/video.mp4')}catch(e){rejected=/project-scoped verified signer/.test(e.message)}eq(rejected,true);eq(s.requests.length,0)})(setup(source)); });
