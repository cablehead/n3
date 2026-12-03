// Web Push for n3: the bell (n2's "notify me") also subscribes this browser
// to n3's pushes when you turn it on, and drops the subscription when you
// turn it off, so a notification arrives with no n3 page open. The
// subscription goes to the server (POST /push/subscribe), which keeps it in
// the store; the notify actor (actors/notify.nu) sends to it.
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
// in the click itself, before n2's own handler turns the bell over, as
// Safari only subscribes from a click
bell?.addEventListener("click", () => {
  if (!reg || !key) return;
  (window.n2Notify?.on() ? unsubscribe() : subscribe()).catch((e) => console.warn("n3 push:", e));
}, true);
// on from before: make sure the server still has this browser
if (reg && window.n2Notify?.on()) reg.then((r) => r.pushManager.getSubscription()).then((s) => s && post("/push/subscribe", s.toJSON()));
