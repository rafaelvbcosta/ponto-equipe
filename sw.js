// Service worker do Ponto Equipe: recebe os lembretes (push) e guarda o app no aparelho para abrir sem internet.
// Página do app: rede primeiro (para receber atualizações) e cópia guardada quando não há conexão.
// Bibliotecas com versão fixa (CDN), ícones e fontes: cópia guardada primeiro. Dados do Supabase nunca passam pelo cache.
const CACHE = 'ponto-app-v1';
const SUPABASE_JS = 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.119.0/dist/umd/supabase.js';
const SHELL = ['./', 'manifest.webmanifest', 'icon-192.png', 'icon.svg', SUPABASE_JS];

self.addEventListener('install', (e) => {
  e.waitUntil((async () => {
    const c = await caches.open(CACHE);
    await Promise.all(SHELL.map((u) => c.add(new Request(u, u.startsWith('http') ? { mode: 'cors' } : {})).catch(() => {})));
    await self.skipWaiting();
  })());
});
self.addEventListener('activate', (e) => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (k.startsWith('ponto-app-') && k !== CACHE) await caches.delete(k);
  await self.clients.claim();
})()));

const ESTATICOS = /^https:\/\/(cdn\.jsdelivr\.net|fonts\.googleapis\.com|fonts\.gstatic\.com)\//;
self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  const mesmo = url.origin === self.location.origin && url.pathname.startsWith(new URL(self.registration.scope).pathname);
  if (req.mode === 'navigate' && mesmo) {
    e.respondWith((async () => {
      try {
        const resp = await fetch(req);
        if (resp.ok) { const c = await caches.open(CACHE); await c.put('./', resp.clone()); }
        return resp;
      } catch (_) {
        return (await caches.match('./')) || (await caches.match(req, { ignoreSearch: true })) || Response.error();
      }
    })());
    return;
  }
  if ((mesmo && !url.pathname.endsWith('/sw.js')) || ESTATICOS.test(req.url)) {
    e.respondWith((async () => {
      const hit = await caches.match(req, { ignoreSearch: mesmo });
      if (hit) return hit;
      const resp = await fetch(req);
      if (resp.ok || resp.type === 'opaque') { const c = await caches.open(CACHE); c.put(req, resp.clone()).catch(() => {}); }
      return resp;
    })());
  }
});

self.addEventListener('push', (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { body: e.data ? e.data.text() : '' }; }
  e.waitUntil(self.registration.showNotification(d.title || 'Ponto Equipe', {
    body: d.body || '',
    icon: 'icon-192.png',
    tag: d.tag || 'ponto',
    renotify: true,
    data: { url: d.url || './#hoje' },
  }));
});

self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || './', self.registration.scope).href;
  e.waitUntil((async () => {
    const list = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const c of list) {
      if (c.url.startsWith(self.registration.scope)) {
        try { c.postMessage({ go: new URL(url).hash.slice(1) || 'hoje' }); } catch (_) { /* ignore */ }
        return c.focus();
      }
    }
    return self.clients.openWindow(url);
  })());
});
