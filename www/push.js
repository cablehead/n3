// Web Push: turning the bell on also subscribes this browser, so a
// notification arrives with no n3 page open. The server keeps the
// subscription in the store, and the notify actor (actors/notify.nu) sends to
// it.
const bell = document.getElementById("notify");
const reg = "serviceWorker" in navigator && "PushManager" in window ? navigator.serviceWorker.register("/sw.js") : null;
const b64 = (s) => Uint8Array.from(atob((s + "=".repeat((4 - (s.length % 4)) % 4)).replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
let key = null;
fetch("/push/key").then((r) => r.text()).then((k) => { key = b64(k.trim()); });
const post = (path, body) => fetch(path, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
const subscribe = async () => {
  const s = await (await reg).pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key });
  await post("/push/subscribe", s.toJSON());
};
const unsubscribe = async () => {
  const s = await (await reg).pushManager.getSubscription();
  if (s) { await post("/push/unsubscribe", { endpoint: s.endpoint }); await s.unsubscribe(); }
};
// In the click itself, before the bell's own handler turns it over, as Safari
// only subscribes from a click.
bell?.addEventListener("click", () => {
  if (!reg || !key) return;
  (window.n3Notify?.on() ? unsubscribe() : subscribe()).catch((e) => console.warn("n3 push:", e));
}, true);
// On from before: make sure the server still has this browser.
if (reg && window.n3Notify?.on()) reg.then((r) => r.pushManager.getSubscription()).then((s) => s && post("/push/subscribe", s.toJSON()));
