const C='wbb-reminder-v6';
self.addEventListener('install',e=>e.waitUntil(caches.open(C).then(c=>c.addAll(['./','./index.html','./manifest.webmanifest'].map(u=>new Request(u,{cache:'reload'})))).then(()=>self.skipWaiting())));
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('wbb-reminder-')&&k!==C).map(k=>caches.delete(k)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',e=>{if(e.request.method==='GET'&&e.request.mode==='navigate')e.respondWith(fetch(e.request,{cache:'no-store'}).then(r=>{if(r.ok){const copy=r.clone();e.waitUntil(caches.open(C).then(c=>c.put('./index.html',copy)))}return r}).catch(()=>caches.open(C).then(c=>c.match('./index.html'))));});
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