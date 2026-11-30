// Tests for telegram-relay-worker.js with a fake KV and a fake Telegram API.  Run: node --test
import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { runDue } from "./telegram-relay-worker.js";

function env(extra = {}) {
  const store = new Map();
  return {
    TG_TOKEN: "123:ABC", TG_CHAT: "-100500", RELAY_KEY: "k",
    WATCHES: { get: async (k) => store.get(k) ?? null, put: async (k, v) => void store.set(k, v) },
    ...extra,
  };
}
let sent = [];
let telegramUp = true;
globalThis.fetch = async (url, init) => {
  if (!telegramUp) throw new Error("no connection");
  sent.push([url.split("/").pop(), JSON.parse(init.body)]);
  return new Response(JSON.stringify({ ok: true, result: { message_id: 7 } }));
};
const req = (path, body, key = "k", method = "POST") =>
  new Request(`https://relay.example${path}`, {
    method, headers: { "X-SafeTrip-Secret": key, "Content-Type": "application/json" },
    body: method === "POST" ? JSON.stringify(body) : undefined,
  });

test("needs the secret", async () => {
  const r = await worker.fetch(req("/", { text: "x" }, "wrong"), env());
  assert.equal(r.status, 403);
});

test("immediate SOS: message then location pin", async () => {
  sent = [];
  const r = await (await worker.fetch(req("/sos/telegram", { text: "SOS", details: { people: 2, x: null }, lat: 43.6, lon: 51.9, accuracy_m: 5000 }), env())).json();
  assert.deepEqual(r, { ok: true, message_id: 7, location_sent: true });
  assert.equal(sent[0][1].text, "SOS\npeople: 2");
  assert.equal(sent[1][1].horizontal_accuracy, 1500);
});

test("watch: arm, not due, due -> sent once; failures retried", async () => {
  const e = env();
  const future = new Date(Date.now() + 3600e3).toISOString().replace("Z", "+00:00");
  const a = await (await worker.fetch(req("/sos/watch", { trip_id: "T-1", return_by: future, text: "SOS ~43N", lat: 43, lon: 51 }), e)).json();
  assert.equal(a.watch.state, "armed");
  const id = a.watch.id;
  await worker.fetch(req("/sos/watch/update", { id, lat: 44, lon: 52 }), e);
  assert.deepEqual(await runDue(e, new Date()), []);                       // not due
  telegramUp = false;
  let t = await runDue(e, new Date(Date.now() + 2 * 3600e3));
  assert.equal(t[0].state, "armed");
  assert.match(t[0].last_error, /no connection/);
  telegramUp = true;
  sent = [];
  t = await runDue(e, new Date(Date.now() + 2 * 3600e3));
  assert.equal(t[0].state, "sent");
  assert.equal(t[0].attempts, 2);
  assert.match(sent[0][1].text, /^SOS ~43N\ntrip: T-1/);
  assert.equal(sent[1][1].latitude, 44);                                   // last known position
  assert.deepEqual(await runDue(e, new Date(Date.now() + 3 * 3600e3)), []); // never twice
  const g = await (await worker.fetch(req(`/sos/watch?id=${id}`, null, "k", "GET"), e)).json();
  assert.equal(g.watch.state, "sent");
});

test("watch: check-in cancels; validation", async () => {
  const e = env();
  const future = new Date(Date.now() + 3600e3).toISOString();
  const a = await (await worker.fetch(req("/sos/watch", { return_by: future, text: "SOS" }), e)).json();
  const c = await (await worker.fetch(req("/sos/watch/checkin", { id: a.watch.id }), e)).json();
  assert.equal(c.watch.state, "cancelled");
  assert.deepEqual(await runDue(e, new Date(Date.now() + 9e6)), []);
  assert.equal((await worker.fetch(req("/sos/watch", { return_by: "2026-11-30T18:00:00", text: "x" }), e)).status, 400);
  assert.equal((await worker.fetch(req("/sos/watch", { return_by: future, text: " " }), e)).status, 400);
  assert.equal((await worker.fetch(req("/sos/watch", { return_by: future, text: "x" }), env({ WATCHES: undefined }))).status, 500);
});
