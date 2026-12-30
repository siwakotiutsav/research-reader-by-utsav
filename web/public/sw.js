// Vite fills this list with the exact production JS, worker, CSS and WASM files.
const assets = /* precache */ [];
const namePrefix = 'rr-web-shell-';
const name = namePrefix + '3-BUILD_ID';
self.addEventListener('install', event => {
  event.waitUntil((async () => {
    const cache = await caches.open(name);
    await cache.addAll(['./','./index.html','./manifest.webmanifest','./icon.svg',...assets]
      .map(path => new Request(new URL(path,self.registration.scope), {cache:'reload'})));
    await self.skipWaiting();
  })());
});
self.addEventListener('activate',event => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key.startsWith(namePrefix) && key!==name) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});
self.addEventListener('fetch',event => {
  const request=event.request;
  if(request.method!=='GET'||!request.url.startsWith(self.registration.scope))return;
  event.respondWith((async()=>{
    const cache=await caches.open(name);
    return (await cache.match(request,{ignoreSearch:true})) || fetch(request);
  })());
});
