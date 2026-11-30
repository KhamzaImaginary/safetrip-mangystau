// SafeTrip Mangystau - Telegram SOS relay + dead-man's switch for Cloudflare Workers (free plan).
//
// Why: (1) the phone app must not carry the bot token; (2) when the control time passes the phone
// usually has NO signal, so something that stays online must send the SOS. This Worker does both,
// with the same protocol as `safetrip serve` (POST /sos/telegram, /sos/watch...).
//
// Deploy (no laptop needed afterwards):
//   1. dash.cloudflare.com -> Workers & Pages -> Create -> "Hello World" Worker -> Deploy,
//      then "Edit code", replace everything with this file, Deploy.
//   2. Storage & Databases -> KV -> Create namespace "safetrip_watches".
//      Worker -> Settings -> Bindings -> Add -> KV namespace, variable name WATCHES -> that namespace.
//   3. Worker -> Settings -> Variables and secrets (type "Secret"):
//        TG_TOKEN   bot token from @BotFather
//        TG_CHAT    chat id of your rescue/organiser group (e.g. -1001234567890)
//        RELAY_KEY  any long random string; the app sends it as X-SafeTrip-Secret
//   4. Worker -> Settings -> Trigger events -> Add -> Cron trigger "*/2 * * * *" (every 2 minutes).
//   5. App: Settings -> Telegram -> mode "relay", Relay URL = https://<name>.<you>.workers.dev,
//      secret = RELAY_KEY; Server watch ON, server = the same URL.
//
// Endpoints (all need header X-SafeTrip-Secret):
//   POST /  or /sos/telegram   {text, details?, lat?, lon?, accuracy_m?} -> {ok, message_id, location_sent}
//   POST /sos/watch            {trip_id, return_by (ISO with offset), text, details?, lat?, lon?, accuracy_m?}
//   POST /sos/watch/update     {id, lat?, lon?, accuracy_m?, text?}
//   POST /sos/watch/checkin    {id}
//   GET  /sos/watch?id=        -> {ok, watch}
// The cron run sends every armed watch whose control time has passed and retries failures.
// KV use is small: one index key read per cron run, a few writes per trip.

const INDEX = "armed-index";

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (!env.RELAY_KEY || request.headers.get("X-SafeTrip-Secret") !== env.RELAY_KEY) {
      return json({ ok: false, error: "bad or missing X-SafeTrip-Secret" }, 403);
    }
    if (request.method === "GET" && url.pathname === "/sos/watch") {
      const w = await getWatch(env, url.searchParams.get("id"));
      return w ? json({ ok: true, telegram_configured: configured(env), watch: w }) : json({ ok: false, error: "unknown watch id" }, 400);
    }
    if (request.method !== "POST") return json({ ok: false, error: "POST only" }, 405);
    let body;
    try {
      body = await request.json();
    } catch {
      return json({ ok: false, error: "invalid JSON" }, 400);
    }
    switch (url.pathname) {
      case "/":
      case "/sos/telegram":
        return sendNow(env, body);
      case "/sos/watch":
        return arm(env, body);
      case "/sos/watch/update":
        return update(env, body);
      case "/sos/watch/checkin":
        return checkin(env, body);
      default:
        return json({ ok: false, error: `unknown path ${url.pathname}` }, 404);
    }
  },

  async scheduled(event, env, ctx) {
    ctx.waitUntil(runDue(env, new Date()));
  },
};

// ---------------------------------------------------------------- Telegram
function configured(env) {
  return Boolean(env.TG_TOKEN && env.TG_CHAT);
}

async function deliver(env, body) {
  if (!configured(env)) return { ok: false, error: "relay has no TG_TOKEN / TG_CHAT" };
  const text = String(body.text || "").trim();
  if (!text) return { ok: false, error: "empty SOS text" };
  const lines = [text];
  for (const [k, v] of Object.entries(body.details || {})) {
    if (v !== null && v !== undefined && v !== "") lines.push(`${k}: ${v}`);
  }
  const api = `https://api.telegram.org/bot${env.TG_TOKEN}`;
  const msg = await call(`${api}/sendMessage`, { chat_id: env.TG_CHAT, text: lines.join("\n").slice(0, 4096) });
  if (!msg.ok) return { ok: false, error: msg.description || "sendMessage failed" };
  let locationSent = false;
  const lat = Number(body.lat), lon = Number(body.lon);
  if (body.lat != null && body.lon != null && Math.abs(lat) <= 90 && Math.abs(lon) <= 180) {
    const loc = { chat_id: env.TG_CHAT, latitude: lat, longitude: lon };
    if (body.accuracy_m != null) loc.horizontal_accuracy = Math.max(0, Math.min(Number(body.accuracy_m), 1500));
    locationSent = (await call(`${api}/sendLocation`, loc)).ok === true;
  }
  return { ok: true, message_id: msg.result.message_id, location_sent: locationSent };
}

async function sendNow(env, body) {
  const r = await deliver(env, body);
  return json(r, r.ok ? 200 : r.error === "empty SOS text" ? 400 : 502);
}

// ---------------------------------------------------------------- watches
async function getWatch(env, id) {
  if (!env.WATCHES || !id) return null;
  const raw = await env.WATCHES.get(`watch:${id}`);
  return raw ? JSON.parse(raw) : null;
}

async function putWatch(env, w) {
  await env.WATCHES.put(`watch:${w.id}`, JSON.stringify(w), { expirationTtl: 60 * 60 * 24 * 30 });
}

async function index(env) {
  return JSON.parse((await env.WATCHES.get(INDEX)) || "[]");
}

async function setIndex(env, ids) {
  await env.WATCHES.put(INDEX, JSON.stringify([...new Set(ids)]));
}

async function arm(env, body) {
  if (!env.WATCHES) return json({ ok: false, error: "KV binding WATCHES is missing (see deploy step 2)" }, 500);
  const text = String(body.text || "").trim();
  if (!text) return json({ ok: false, error: "text (the composed SOS) is required" }, 400);
  const rb = String(body.return_by || "");
  if (!/[+-]\d\d:\d\d$|Z$/.test(rb) || isNaN(Date.parse(rb))) {
    return json({ ok: false, error: "bad return_by: needs a UTC offset, e.g. 2026-11-30T18:00:00+05:00" }, 400);
  }
  if (Date.parse(rb) <= Date.now()) return json({ ok: false, error: "return_by must be in the future" }, 400);
  const now = new Date().toISOString();
  const w = {
    id: crypto.randomUUID().replace(/-/g, "").slice(0, 12), state: "armed", trip_id: body.trip_id ?? null,
    return_by: rb, text, details: body.details || {}, lat: body.lat ?? null, lon: body.lon ?? null,
    accuracy_m: body.accuracy_m ?? null, created_at: now, updated_at: now, attempts: 0, last_error: null,
  };
  await putWatch(env, w);
  await setIndex(env, [...(await index(env)), w.id]);
  return json({ ok: true, telegram_configured: configured(env), watch: w });
}

async function update(env, body) {
  const w = await getWatch(env, body.id);
  if (!w) return json({ ok: false, error: "unknown watch id" }, 400);
  if (w.state !== "armed") return json({ ok: false, error: `watch is ${w.state}` }, 400);
  for (const k of ["lat", "lon", "accuracy_m", "text"]) if (body[k] != null) w[k] = body[k];
  w.updated_at = new Date().toISOString();
  await putWatch(env, w);
  return json({ ok: true, telegram_configured: configured(env), watch: w });
}

async function checkin(env, body) {
  const w = await getWatch(env, body.id);
  if (!w) return json({ ok: false, error: "unknown watch id" }, 400);
  if (w.state === "armed") {
    w.state = "cancelled";
    w.updated_at = new Date().toISOString();
    await putWatch(env, w);
    await setIndex(env, (await index(env)).filter((x) => x !== w.id));
  }
  return json({ ok: true, telegram_configured: configured(env), watch: w });
}

export async function runDue(env, now) {
  if (!env.WATCHES) return [];
  const ids = await index(env);
  const keep = [];
  const touched = [];
  for (const id of ids) {
    const w = await getWatch(env, id);
    if (!w || w.state !== "armed") continue;
    if (Date.parse(w.return_by) >= now.getTime()) {
      keep.push(id);
      continue;
    }
    const details = {
      trip: w.trip_id, ...w.details,
      reason: "no check-in by the control time (sent by the SafeTrip relay)",
      "last position update": w.updated_at,
    };
    const r = await deliver(env, { text: w.text, details, lat: w.lat, lon: w.lon, accuracy_m: w.accuracy_m });
    w.attempts += 1;
    w.updated_at = now.toISOString();
    if (r.ok) {
      w.state = "sent";
      w.sent_at = now.toISOString();
      w.message_id = r.message_id;
      w.last_error = null;
    } else {
      w.last_error = r.error;
      keep.push(id); // retried on the next cron run
    }
    await putWatch(env, w);
    touched.push(w);
  }
  if (keep.length !== ids.length) await setIndex(env, keep);
  return touched;
}

async function call(url, payload) {
  try {
    const r = await fetch(url, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(payload) });
    return await r.json();
  } catch (e) {
    return { ok: false, description: String(e) };
  }
}

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), { status, headers: { "Content-Type": "application/json" } });
}
