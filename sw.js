const CACHE_PREFIX='bms-pwa-shell-';
const CACHE_NAME=CACHE_PREFIX+'v2468-backup-no-password-fix';
const SHELL=[
  './',
  './index.html',
  './style.css?v=2465-driver-checkbox',
  './mobile-form-responsive.css?v=2386-classic-restored',
  './bms-typography.css?v=2393-barn-header',
  './bms-performance.css?v=2394-admin-performance',
  './vendor/supabase-2.57.0.js',
  './bms-data-config.js?v=2386-classic-restored',
  './bms-core.js?v=2402-rhpp-transaction-details',
  './main-2321.js?v=2465-driver-checkbox',
  './modules/bms-master-logistics.js?v=2409-optional-shipping-sj',
  './modules/bms-production.js?v=2461-production-ip-filter',
  './modules/bms-finance.js?v=2465-driver-checkbox',
  './modules/bms-expedition-bru.js?v=2455-bounty-fixed-tariff',
  './modules/bms-inventory.js?v=2389-master-search',
  './modules/bms-performance.js?v=2394-admin-performance',
  './modules/bms-expedition-reports.js?v=2457-logistics-bru-bounty',
  './modules/bms-admin.js?v=2468-backup-no-password-fix',
  './modules/bms-rhpp-details.js?v=2404-rhpp-all-harvest-rows',
  './modules/bms-rhpp-users.js?v=2466-admin-password-reset',
  './modules/bms-dashboard-reports.js?v=2456-feed-stock-by-type',
  './bms-start.js?v=2386-classic-restored',
  './assets/bms_login_logo.jpg',
  './assets/bms_app_icon_180.png?v=6-original-20261001',
  './assets/bms_app_icon_192.png?v=6-original-20261001',
  './assets/bms_app_icon_512.png?v=6-original-20261001',
  './assets/bms_express_logo.jpg',
  './assets/bms_favicon.ico?v=7-desktop',
  './manifest.webmanifest?v=6-original-20261001'
];

self.addEventListener('install',event=>{
  event.waitUntil(
    caches.open(CACHE_NAME).then(cache=>cache.addAll(SHELL)).then(()=>self.skipWaiting())
  );
});

self.addEventListener('activate',event=>{
  event.waitUntil(
    caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith(CACHE_PREFIX)&&k!==CACHE_NAME).map(k=>caches.delete(k))))
      .then(()=>self.clients.claim())
  );
});

self.addEventListener('fetch',event=>{
  const req=event.request;
  if(req.method!=='GET')return;
  const url=new URL(req.url);
  if(url.origin!==self.location.origin||!url.pathname.startsWith(new URL(self.registration.scope).pathname))return;

  if(req.mode==='navigate'){
    event.respondWith(
      fetch(req,{cache:'no-store'}).then(res=>{
        if(!res.ok)return res;
        const copy=res.clone();
        caches.open(CACHE_NAME).then(c=>c.put('./index.html',copy)).catch(()=>{});
        return res;
      }).catch(async()=>await caches.match('./index.html')||new Response('Aplikasi belum tersedia. Sambungkan internet lalu muat ulang.',{status:503,headers:{'Content-Type':'text/plain;charset=utf-8'}}))
    );
    return;
  }

  if(url.origin===self.location.origin && (
      url.pathname.endsWith('.js') ||
      url.pathname.endsWith('.css') ||
      url.pathname.endsWith('.webmanifest')
  )){
    event.respondWith(
      fetch(req,{cache:'no-store'}).then(res=>{
        if(!res.ok)return res;
        const copy=res.clone();
        caches.open(CACHE_NAME).then(c=>c.put(req,copy)).catch(()=>{});
        return res;
      }).catch(async()=>await caches.match(req)||new Response('Komponen belum tersedia.',{status:503}))
    );
    return;
  }

  event.respondWith(
    caches.match(req).then(hit=>hit||fetch(req).then(res=>{
      if(res.ok&&url.origin===self.location.origin){
        const copy=res.clone();
        caches.open(CACHE_NAME).then(c=>c.put(req,copy)).catch(()=>{});
      }
      return res;
    }))
  );
});

self.addEventListener('message',event=>{
  if(event.data&&event.data.type==='SKIP_WAITING')self.skipWaiting();
});
