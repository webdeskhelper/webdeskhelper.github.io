/* WebDesk Helper — service worker
   1. Supaya bisa dipasang di HP/laptop seperti aplikasi
   2. Supaya notifikasi bisa diklik dan langsung membuka tiketnya
   Data tiket TIDAK disimpan di sini: selalu diambil langsung dari server. */
const CACHE = "wdh-v5";
const FILE = ["./", "index.html", "bantuan.html", "favicon.svg", "icon-192.png", "icon-512.png", "manifest.webmanifest"];
self.addEventListener("install", e => { e.waitUntil(caches.open(CACHE).then(c => c.addAll(FILE)).catch(() => {})); self.skipWaiting(); });
self.addEventListener("activate", e => { e.waitUntil(caches.keys().then(k => Promise.all(k.filter(x => x !== CACHE).map(x => caches.delete(x))))); self.clients.claim(); });
// Selalu coba ambil versi terbaru dulu; pakai simpanan hanya kalau internet putus
self.addEventListener("fetch", e => {
  const u = new URL(e.request.url);
  if (e.request.method !== "GET" || u.origin !== location.origin) return;
  e.respondWith(fetch(e.request).then(r => { const c = r.clone(); caches.open(CACHE).then(x => x.put(e.request, c)); return r; }).catch(() => caches.match(e.request)));
});
self.addEventListener("notificationclick", e => {
  e.notification.close();
  const no = e.notification.data && e.notification.data.no;
  e.waitUntil(self.clients.matchAll({ type:"window", includeUncontrolled:true }).then(list => {
    const ada = list.find(c => c.url.includes(self.registration.scope));
    if (ada) { ada.focus(); if (no) ada.postMessage({ no }); return; }
    return self.clients.openWindow("./" + (no ? "#tiket=" + no : ""));
  }));
});
