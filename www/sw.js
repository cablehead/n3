// n3's service worker: a push shows as a notification, and clicking it
// opens n3 at the card that sent it (or brings an open n3 tab there).
self.addEventListener("push", (e) => {
  const n = e.data ? e.data.json() : { title: "n3", body: "" };
  e.waitUntil(self.registration.showNotification(n.title, { body: n.body, tag: n.tag, data: { url: n.url } }));
});
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  const url = new URL(e.notification.data?.url || "/", self.location.origin).href;
  e.waitUntil(clients.matchAll({ type: "window", includeUncontrolled: true }).then((ws) => {
    const w = ws.find((w) => new URL(w.url).origin === self.location.origin);
    return w ? w.focus().then(() => w.navigate(url)) : clients.openWindow(url);
  }));
});
