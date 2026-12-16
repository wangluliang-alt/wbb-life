import push from "npm:web-push@3.6.7";
const base=Deno.env.get("SUPABASE_URL")!,key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const headers={'Access-Control-Allow-Origin':'https://wangluliang-alt.github.io','Access-Control-Allow-Headers':'authorization,apikey,content-type,x-client-info','Access-Control-Allow-Methods':'POST,OPTIONS','Cache-Control':'no-store'};
const reply=(x:any,status=200)=>Response.json(x,{headers,status});
async function rpc(op:string,b:any={}){
 const res=await fetch(base+'/rest/v1/rpc/life_reminder_api',{method:'POST',headers:{apikey:key,Authorization:'Bearer '+key,'Content-Type':'application/json'},body:JSON.stringify({op,b})});
 if(!res.ok)throw Error('database '+res.status);return res.json()
}
async function send(sub:any,title:string,tag:string){
 try{await push.sendNotification(sub,JSON.stringify({web_push:8030,notification:{title:'🌸 WBB Reminder',body:title,navigate:'https://wangluliang-alt.github.io/wbb-life/reminder/',tag,silent:false},title,tag}),{TTL:300,urgency:'high',timeout:8000});return 'accepted'}catch(e){return String(e.statusCode||'failed')}
}
Deno.serve(async req=>{
if(req.method==='OPTIONS')return new Response('ok',{headers});
try{
if(req.method!=='POST')return reply({},405);
const b=await req.json(),auth=req.headers.get('Authorization')||'';
let uid;
if(b.op!=='tick'&&b.op!=='probe'){
 const res=await fetch(base+'/auth/v1/user',{headers:{apikey:key,Authorization:auth}});
 if(!res.ok||!(uid=(await res.json()).id))return reply({},401)
}
const {keys,secret}=await rpc('config',push.generateVAPIDKeys());
push.setVapidDetails('https://wangluliang-alt.github.io/wbb-life/',keys.publicKey,keys.privateKey);
if(!uid){
 if(auth!=='Bearer '+secret)return reply({},403);
 if(b.op==='probe'){
 const sub={endpoint:'https://web.push.apple.com/Qinvalid',keys:{p256dh:push.generateVAPIDKeys().publicKey,auth:crypto.randomUUID().replaceAll('-','').slice(0,22)}};
 const request=push.generateRequestDetails(sub,'test');return reply({encrypted:request.body.length>0,publicLength:keys.publicKey.length})
 }
const jobs=await rpc('claim');
await Promise.all(jobs.map(async (job:any)=>{
 const {device,rid,rev,due,sub,title}=job;
 const state=await rpc('current',job)?await send(sub,title,device+rid+due):'superseded';
 await rpc('result',{...job,state})
}));return reply({processed:jobs.length})
}
if(b.op==='key')return reply({key:keys.publicKey});
const device=b.device;
if(b.op==='test'){
const sub=await rpc('test',{uid,device});if(!sub)return reply({},429);
return reply({state:await send(sub,'Take water out of freezer. (Test notification)',crypto.randomUUID())})
}
function validItem(j:any){
 if(!j||typeof j.id!=='string'||j.id.length>200||!j.id||JSON.stringify(j).length>5000||typeof j.title!=='string'||j.title.length>200||!/^20\d\d-\d\d-\d\d$/.test(j.date)||!/^([01]\d|2[0-3]):[0-5]\d$/.test(j.time)||!['active','paused','done','cancelled','due'].includes(j.status)||!['daily','weekly','monthly','yearly','custom','none'].includes(j.repeat)||![0,1,3,5,10,15,30].includes(Number(j.alertMinutes||0))||![0,1,2,3,5,10].includes(Number(j.alertCount||0)))return false;
 if(j.repeat==='custom'&&(!Array.isArray(j.days)||!j.days.length||!j.days.every((d:any)=>Number.isInteger(d)&&d>=0&&d<7)))return false;
 if(j.zone)new Intl.DateTimeFormat('en',{timeZone:j.zone});
 return Number.isFinite(Date.parse(j.date+'T'+j.time));
}
if(b.op==='cloud'){
 if(!Array.isArray(b.imports)||!Array.isArray(b.changes)||b.imports.length>200||b.changes.length>200||!b.imports.every(validItem)||!b.changes.every((m:any)=>validItem(m.item)&&m.id===m.item.id&&Number.isSafeInteger(m.base)&&m.base>=0&&/^[0-9a-f-]{36}$/i.test(m.opId)&&(!m.dependsOn||/^[0-9a-f-]{36}$/i.test(m.dependsOn))))return reply({},400);
 new Intl.DateTimeFormat('en',{timeZone:b.zone});
 return reply(await rpc('cloud',{uid,device,imports:b.imports,changes:b.changes,zone:b.zone}));
}
if(b.op==='register'||b.op==='sync'){
 const {sub,zone}=b;
 if(typeof device!=='string'||!/^[0-9a-f-]{36}$/i.test(device)||!sub||!/^https:\/\/(web\.push\.apple\.com|fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|[a-z0-9-]+\.notify\.windows\.com)\/[a-zA-Z0-9_:/%=-]+$/.test(sub.endpoint)||JSON.stringify(sub).length>4096||!sub.keys?.auth||!sub.keys.p256dh)return reply({},400);
 new Intl.DateTimeFormat('en',{timeZone:zone});
 if(b.op==='register')return reply(await rpc('register',{uid,device,sub,zone}));
 const {items,rev}=b;
 if(!Array.isArray(items)||items.length>500||!items.every(validItem)||!Number.isSafeInteger(rev))return reply({},400);
 return reply(await rpc('sync',{uid,device,sub,zone,items,rev}));
}
return reply({},400)
}catch(e){console.error(e.name);return reply({error:'request failed'},500)}
})
