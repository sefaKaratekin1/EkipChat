self.addEventListener('install', (event) => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('push', (event) => {
  let payload = {};
  try {
    if (event.data) {
      payload = event.data.json();
    }
  } catch (_) {
    try {
      const txt = event.data ? event.data.text() : '';
      if (txt) payload = { body: txt };
    } catch (_) {}
  }

  const title = String(payload.title || 'EkipChat');
  const body = String(payload.body || 'Yeni bildiriminiz var');
  const tag = String(payload.tag || 'ekipchat');
  const isCall = payload.type === 'call';

  event.waitUntil(
    self.registration.showNotification(title, {
      body,
      icon: '/icons/Icon-192.png',
      badge: '/icons/Icon-192.png',
      tag,
      renotify: true,
      vibrate: [200, 100, 200],
      requireInteraction: isCall,
      data: payload,
    }),
  );
});

self.addEventListener('pushsubscriptionchange', (event) => {
  event.waitUntil(
    (async () => {
      try {
        const oldSub = event.oldSubscription;
        const appServerKey =
          oldSub && oldSub.options && oldSub.options.applicationServerKey;
        if (!appServerKey || !self.registration.pushManager) return;
        await self.registration.pushManager.subscribe({
          userVisibleOnly: true,
          applicationServerKey: appServerKey,
        });
      } catch (_) {}
    })(),
  );
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  event.waitUntil(
    self.clients
      .matchAll({ type: 'window', includeUncontrolled: true })
      .then((clients) => {
        for (const client of clients) {
          if ('focus' in client) {
            return client.focus();
          }
        }
        if (self.clients.openWindow) {
          return self.clients.openWindow('/');
        }
      }),
  );
});
