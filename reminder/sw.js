const C='wbb-reminder-v10';
self.addEventListener('install',e=>e.waitUntil(caches.open(C).then(c=>c.addAll(['./','./index.html','./manifest.webmanifest','./cloud-sync.js?v=10','./vendor/supabase-2.49.8.min.js'].map(u=>new Request(u,{cache:'reload'})))).then(()=>self.skipWaiting())));
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('wbb-reminder-')&&k!==C).map(k=>caches.delete(k)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',e=>{if(e.request.method==='GET'&&(e.request.mode==='navigate'||new URL(e.request.url).pathname.endsWith('/cloud-sync.js')||new URL(e.request.url).pathname.endsWith('/vendor/supabase-2.49.8.min.js')))e.respondWith(fetch(e.request,{cache:'no-store'}).then(r=>{if(r.ok){const copy=r.clone();e.waitUntil(caches.open(C).then(c=>c.put(e.request.mode==='navigate'?'./index.html':e.request,copy)))}return r}).catch(()=>caches.open(C).then(c=>c.match(e.request.mode==='navigate'?'./index.html':e.request))));});
self.addEventListener('push',e=>{
 let data={};try{data=e.data?.json()||{}}catch{}
 const n=data.notification||{};
 e.waitUntil(self.registration.showNotification(n.title||'🌸 WBB Reminder',{body:n.body||data.title||'Reminder',tag:n.tag||data.tag,silent:false,data:{url:self.registration.scope}}))
});
self.addEventListener('notificationclick',e=>{
 e.notification.close();
 e.waitUntil((async()=>{
 const wins=await clients.matchAll({type:'window',includeUncontrolled:true});
 const w=wins.find(x=>x.url.startsWith(self.registration.scope));
 return w?w.focus():clients.openWindow(self.registration.scope)
 })())
});