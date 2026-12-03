// Sends one Web Push to each subscription: n3's notify actor runs it with a
// JSON record on stdin, {notification: {title, body, url}, subscriptions:
// [{endpoint, keys: {p256dh, auth}}]}, and reads back one line per
// subscription, {endpoint, status}. The VAPID keys are n3's own, in
// vapid.json next to the store (made with `deno run -A keys.ts`).
import webpush from "npm:web-push@3.6.7";

const here = new URL("../../", import.meta.url).pathname;
const vapid = JSON.parse(await Deno.readTextFile(`${here}vapid.json`));
webpush.setVapidDetails(vapid.subject, vapid.publicKey, vapid.privateKey);

const input = JSON.parse(await new Response(Deno.stdin.readable).text());
const payload = JSON.stringify(input.notification);
for (const sub of input.subscriptions) {
  let status = 0;
  try {
    status = (await webpush.sendNotification(sub, payload, { TTL: 3600 })).statusCode;
  } catch (e) {
    status = (e as { statusCode?: number }).statusCode ?? -1;
    if (status === -1) console.error(`n3 push: ${e}`);
  }
  console.log(JSON.stringify({ endpoint: sub.endpoint, status }));
}
