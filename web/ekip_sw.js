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

  event.waitUntil(
    self.registration.showNotification(title, {
      body,
      icon: 'icons/Icon-192.png',
      badge: 'icons/Icon-192.png',
      tag,
      renotify: true,
      data: payload,
    }),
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
