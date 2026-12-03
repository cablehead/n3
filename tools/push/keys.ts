// Makes n3's VAPID keys once, into vapid.json next to the store; never
// overwrites them, since every browser's subscription is tied to them.
import webpush from "npm:web-push@3.6.7";
const path = new URL("../../vapid.json", import.meta.url).pathname;
try { await Deno.stat(path); console.log("vapid.json already there"); Deno.exit(0); } catch { /* make them */ }
const k = webpush.generateVAPIDKeys();
await Deno.writeTextFile(path, JSON.stringify({ subject: "mailto:n3@example.com", publicKey: k.publicKey, privateKey: k.privateKey }), { mode: 0o600 });
console.log("made vapid.json");
