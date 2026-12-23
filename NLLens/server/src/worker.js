// NL Lens relay.
//
// Holds the Nebius and Tavily keys so they are never inside the app, and
// answers only genuine copies of it. Three things stand between a stranger
// and the keys' credit:
//
//   1. Apple vouches for the phone once (App Attest): a real iPhone, running
//      this app, signed by this team. See attest.js.
//   2. The phone signs every request with a key that never leaves its Secure
//      Enclave, so a request cannot be made or altered anywhere else.
//   3. Every phone has a daily allowance, and all phones together a daily
//      ceiling, both in money. The worst day has a known price.
//
// It keeps no screenshot, question or answer, and writes none to its logs.
//
// Runs on Cloudflare Workers with D1, and under Node for tests and local
// development (dev.js), so nothing here needs a Workers-only API.

import {
  AttestationError, CATEGORY, base64ToBytes, bytesToBase64URL, bytesToHex, concat, equal, sha256, utf8, verifyAttestation,
} from './attest.js';
import { page } from './pages.js';

const DAY_MS = 86_400_000;
const EVERYONE = 'all';

/** Every number can be changed in wrangler.toml without touching this file. */
const DEFAULTS = {
  // Dollars per UTC day: one phone, and all phones together.
  DEVICE_DAILY_USD: 0.1,
  TOTAL_DAILY_USD: 3,
  // Nebius's price per million tokens, of the dearest model below. The others
  // are counted at the same price, so no day costs more than it says.
  PRICE_INPUT_USD: 0.3,
  PRICE_OUTPUT_USD: 1.2,
  DEVICE_DAILY_REQUESTS: 300,
  DEVICE_DAILY_SEARCHES: 10,
  // Tavily's free plan is 1,000 searches a month.
  TOTAL_DAILY_SEARCHES: 30,
  DAILY_NEW_DEVICES: 500,
  // How a copy may have been installed: see CATEGORY in attest.js.
  ACCEPTED_SOURCES: Object.values(CATEGORY).join(','),
  MAX_TOKENS: 8192,
  // Characters of text in one request. The longest the app sends is a
  // research answer with several web pages in it.
  MAX_TEXT_CHARS: 200_000,
  MAX_BODY_BYTES: 8_000_000,
  TEXT_MODELS: 'deepseek-ai/DeepSeek-V4.1-Flash-1017,Qwen/Qwen3-30B-A3B-Instruct-2507,openai/gpt-oss-120b',
  VISION_MODELS: 'deepseek-ai/DeepSeek-V4.1-Flash-1017,google/gemma-3-27b-it,nvidia/Nemotron-3.5-Super-VL',
  NEBIUS_BASE_URL: 'https://api.tokenfactory.nebius.com/v1',
  TAVILY_BASE_URL: 'https://api.tavily.com',
};

/** How far a phone's clock may be off before it is told the time. */
const CLOCK_SLACK_S = 300;
const CHALLENGE_TTL_MS = 10 * 60_000;
/** What one picture costs, roughly, when Nebius does not report usage. */
const IMAGE_TOKENS = 1500;
const MAX_IMAGES = 2;

/** `code` is what the app acts on; `detail` is for a person reading a log. */
class Refusal extends Error {
  constructor(status, code, detail, extra = {}) {
    super(detail);
    this.status = status;
    this.body = { code, detail, ...extra };
  }
}

export default {
  async fetch(request, env, context) {
    return handle(request, env, { waitUntil: (work) => context.waitUntil(work) });
  },
  async scheduled(event, env, context) {
    context.waitUntil(daily(env, { now: event.scheduledTime }));
  },
};

/**
 * @param {Request} request
 * @param {object} env bindings (DB, BURST, ENROL), secrets and vars
 * @param {{fetch?: typeof fetch, now?: () => number, log?: (...e: unknown[]) => void,
 *   attestRoot?: Uint8Array, waitUntil?: (p: Promise<unknown>) => void}} deps
 *   `attestRoot` exists for tests: the Worker above never passes it.
 */
export async function handle(request, env, deps = {}) {
  const ctx = {
    fetch: deps.fetch ?? ((...args) => fetch(...args)),
    now: deps.now ? deps.now() : Date.now(),
    log: deps.log ?? ((...items) => console.error(...items)),
    attestRoot: deps.attestRoot,
    waitUntil: deps.waitUntil,
  };
  try {
    return await route(request, env, ctx);
  } catch (error) {
    if (error instanceof Refusal) return json(error.body, error.status);
    // The message only. A stack or a cause could quote what someone sent.
    ctx.log('internal error:', error?.name, error?.message);
    return json({ code: 'internal', detail: 'The server hit an internal error.' }, 500);
  }
}

async function route(request, env, ctx) {
  const { pathname } = new URL(request.url);
  const method = request.method.toUpperCase();

  if (method === 'GET' || method === 'HEAD') {
    const html = page(pathname, env);
    if (html) return html;
    if (pathname === '/health') {
      return json({
        ok: true,
        inference: Boolean(env.NEBIUS_API_KEY),
        search: Boolean(env.TAVILY_API_KEY),
        enrolment: Boolean(env.RELAY_SECRET && list(env.APP_IDS).length),
      });
    }
  }

  switch (`${method} ${pathname}`) {
    case 'POST /v1/challenge': return challenge(request, env, ctx);
    case 'POST /v1/devices': return enrol(request, env, ctx);
    case 'GET /v1/device': return signed(request, env, ctx, account);
    case 'DELETE /v1/device': return signed(request, env, ctx, forget);
    case 'POST /v1/chat/completions': return signed(request, env, ctx, chat);
    case 'POST /v1/search': return signed(request, env, ctx, search);
    default: throw new Refusal(404, 'not_found', 'Not found.');
  }
}

// MARK: - Enrolment

/**
 * Something fresh for Apple to sign, so an old statement cannot be used again.
 * It carries its own time and seal, so nothing is stored for callers nobody
 * has vouched for yet.
 */
async function challenge(request, env, ctx) {
  await slowDown(env.ENROL, request);
  const time = new Uint8Array(8);
  new DataView(time.buffer).setFloat64(0, ctx.now);
  const body = concat(time, crypto.getRandomValues(new Uint8Array(16)));
  return json({ challenge: bytesToBase64URL(concat(body, await seal(env, body))) });
}

async function checkChallenge(text, env, now) {
  let bytes;
  try { bytes = base64ToBytes(text); } catch { bytes = new Uint8Array(); }
  const body = bytes.subarray(0, 24);
  if (bytes.length !== 56 || !equal(bytes.subarray(24), await seal(env, body))) {
    throw new Refusal(400, 'challenge', 'That challenge is not from this server.');
  }
  const age = now - new DataView(body.buffer, body.byteOffset, 8).getFloat64(0);
  if (!(age >= -60_000 && age <= CHALLENGE_TTL_MS)) throw new Refusal(400, 'challenge', 'That challenge has expired.');
}

async function seal(env, bytes) {
  if (!env.RELAY_SECRET) throw new Refusal(503, 'not_set_up', 'Enrolment is not set up on this server.');
  const key = await crypto.subtle.importKey('raw', utf8(env.RELAY_SECRET), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return new Uint8Array(await crypto.subtle.sign('HMAC', key, bytes));
}

async function enrol(request, env, ctx) {
  await slowDown(env.ENROL, request);
  const appIDs = list(env.APP_IDS);
  if (!appIDs.length) throw new Refusal(503, 'not_set_up', 'Enrolment is not set up on this server.');

  const raw = await readBody(request, 64_000);
  const input = parseObject(raw);
  await checkChallenge(String(input.challenge ?? ''), env, ctx.now);

  let publicKey; let keyID; let attestation;
  try {
    publicKey = base64ToBytes(input.publicKey);
    keyID = base64ToBytes(input.keyID);
    attestation = base64ToBytes(input.attestation);
  } catch {
    throw new Refusal(400, 'bad_request', 'Malformed request.');
  }
  if (publicKey.length !== 65 || publicKey[0] !== 4) throw new Refusal(400, 'bad_request', 'Malformed request.');

  // Apple's statement names the phone's own key, so the two cannot be split:
  // a genuine attestation cannot be used to let some other key in.
  const spoken = bytesToBase64URL(publicKey);
  const clientDataHash = await sha256(utf8(`nllens-enrol-v1\n${input.challenge}\n${spoken}`));
  let proof;
  try {
    proof = await verifyAttestation({
      attestation,
      keyID,
      clientDataHash,
      appIDs,
      now: ctx.now,
      allowDevelopment: env.ALLOW_DEVELOPMENT_ATTEST === 'yes',
      categories: new Set(list(setting(env, 'ACCEPTED_SOURCES')).map(Number)),
      ...(ctx.attestRoot ? { root: ctx.attestRoot } : {}),
    });
  } catch (error) {
    if (!(error instanceof AttestationError)) throw error;
    ctx.log('attestation refused:', error.message);
    throw new Refusal(403, 'not_genuine', 'This copy of NL Lens could not be verified.');
  }

  const id = bytesToBase64URL(await sha256(publicKey));
  await checkSignature(request, raw, { id, publicKey }, ctx);

  const today = day(ctx.now);
  const known = await env.DB.prepare('SELECT plan FROM devices WHERE id = ?').bind(id).first();
  if (!known) {
    const fresh = await env.DB.prepare('SELECT COUNT(*) AS n FROM devices WHERE created_on = ?').bind(today).first();
    if (Number(fresh?.n ?? 0) >= setting(env, 'DAILY_NEW_DEVICES')) {
      throw new Refusal(503, 'busy', 'NL Lens has too many new phones today.', { resets: midnight(ctx.now) });
    }
  }

  // Only someone holding this team's developer certificate can install a
  // development build, and that is the owner. So the owner's own phone, run
  // from Xcode once, has no limits, with no code or password to leak.
  const owner = proof.category === CATEGORY.development;
  await env.DB.prepare(
    `INSERT INTO devices (id, public_key, source, plan, created_on, seen_on) VALUES (?, ?, ?, ?, ?, ?)
     ON CONFLICT (id) DO UPDATE SET source = excluded.source, seen_on = excluded.seen_on,
       plan = CASE WHEN excluded.plan = 'owner' THEN 'owner' ELSE plan END`,
  ).bind(id, spoken, proof.category ?? null, owner ? 'owner' : 'free', today, today).run();

  return json({ device: id, support: supportID(id) }, 201);
}

/** Forgets the phone. Today's count stays until it ages out, or forgetting
 * and enrolling again would be a way to start the day over. */
async function forget(env, ctx, device) {
  await env.DB.prepare('DELETE FROM devices WHERE id = ?').bind(device.id).run();
  return new Response(null, { status: 204 });
}

async function account(env, ctx, device) {
  const row = await env.DB.prepare('SELECT requests, searches, cost FROM usage WHERE device = ? AND day = ?')
    .bind(device.id, day(ctx.now)).first();
  const limited = device.plan !== 'owner';
  const share = Math.max(
    Number(row?.cost ?? 0) / micros(setting(env, 'DEVICE_DAILY_USD')),
    Number(row?.requests ?? 0) / setting(env, 'DEVICE_DAILY_REQUESTS'),
  );
  return json({
    support: supportID(device.id),
    limited,
    // 0 to 1. The app shows a share of the day, not a count of something.
    used: limited ? Math.min(1, Math.round(share * 1000) / 1000) : 0,
    resets: midnight(ctx.now),
  });
}

// MARK: - Signed requests

/** Runs `work` for a request signed by a phone this server knows. */
async function signed(request, env, ctx, work) {
  const id = request.headers.get('x-nllens-device') ?? '';
  if (!/^[A-Za-z0-9_-]{43}$/.test(id)) throw new Refusal(401, 'not_enrolled', 'This phone is not enrolled.');

  const minimum = Number(env.MIN_BUILD ?? 0);
  if (minimum > 0) {
    const build = Number(/\((\d+)/.exec(request.headers.get('x-nllens-app') ?? '')?.[1] ?? 0);
    if (build < minimum) throw new Refusal(426, 'update_app', 'This version of NL Lens is too old.');
  }

  const row = await env.DB.prepare('SELECT public_key, plan, blocked, seen_on FROM devices WHERE id = ?').bind(id).first();
  if (!row) throw new Refusal(401, 'not_enrolled', 'This phone is not enrolled.');

  const body = request.method === 'GET' ? new Uint8Array() : await readBody(request, setting(env, 'MAX_BODY_BYTES'));
  await checkSignature(request, body, { id, publicKey: base64ToBytes(row.public_key) }, ctx);

  if (Number(row.blocked)) throw new Refusal(403, 'blocked', 'This phone has been blocked.', { support: supportID(id) });
  await slowDown(env.BURST, request, id);

  const today = day(ctx.now);
  if (row.seen_on !== today) {
    await env.DB.prepare('UPDATE devices SET seen_on = ? WHERE id = ?').bind(today, id).run();
  }
  return work(env, ctx, { id, plan: row.plan }, body);
}

/**
 * The signature covers the method, the path, the time and a hash of the body,
 * so nothing can be changed on the way and an old request goes stale. Sending
 * the same request twice within that window is possible, and pointless: it
 * spends the sender's own allowance.
 */
async function checkSignature(request, body, { id, publicKey }, ctx) {
  const time = request.headers.get('x-nllens-time') ?? '';
  const nonce = request.headers.get('x-nllens-nonce') ?? '';
  const claimed = request.headers.get('x-nllens-device') ?? '';
  let signature;
  try { signature = base64ToBytes(request.headers.get('x-nllens-signature') ?? ''); } catch { signature = new Uint8Array(); }
  if (claimed !== id || !/^\d{9,12}$/.test(time) || !/^[A-Za-z0-9_-]{16,64}$/.test(nonce) || signature.length !== 64) {
    throw new Refusal(401, 'signature', 'Missing or malformed signature.');
  }

  const message = signedText(request.method, new URL(request.url).pathname, time, nonce, bytesToHex(await sha256(body)));
  let valid = false;
  try {
    const key = await crypto.subtle.importKey('raw', publicKey, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']);
    valid = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, key, signature, utf8(message));
  } catch {
    // A point that is not on the curve cannot have signed anything.
  }
  if (!valid) throw new Refusal(401, 'signature', 'The signature does not match.');

  // After the signature, so only a genuine phone is told the time.
  const now = Math.floor(ctx.now / 1000);
  if (Math.abs(now - Number(time)) > CLOCK_SLACK_S) throw new Refusal(401, 'clock', 'The phone\'s clock is off.', { now });
}

export function signedText(method, path, time, nonce, bodyHash) {
  return ['nllens-v1', method.toUpperCase(), path, time, nonce, bodyHash].join('\n');
}

// MARK: - The model

async function chat(env, ctx, device, body) {
  if (!env.NEBIUS_API_KEY) throw new Refusal(503, 'not_set_up', 'Translation is not set up on this server.');

  const { payload, textLength, images } = checkedChat(parseObject(body), env);
  const model = await resolveModel(payload.model, env);

  // Set aside what this could cost before asking, so requests sent side by
  // side cannot all slip under the limit together. Corrected afterwards.
  const reserved = price(env, textLength / 4 + images * IMAGE_TOKENS, payload.max_tokens);
  await reserve(env, ctx, device, reserved);

  let spent = 0;
  try {
    const upstream = await ctx.fetch(`${trimSlash(setting(env, 'NEBIUS_BASE_URL'))}/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${env.NEBIUS_API_KEY}` },
      body: JSON.stringify({ ...payload, model }),
    });
    const answer = await upstream.text();
    if (!upstream.ok) return refusedUpstream(upstream.status, answer, 'Nebius', env.NEBIUS_API_KEY, ctx, model);

    const usage = usageIn(answer);
    spent = price(
      env,
      usage?.prompt_tokens ?? textLength / 4 + images * IMAGE_TOKENS,
      usage?.completion_tokens ?? answer.length / 4,
    );
    return new Response(answer, { headers: JSON_HEADERS });
  } catch (error) {
    if (error instanceof Refusal) throw error;
    ctx.log('Nebius unreachable:', error?.name);
    throw new Refusal(502, 'upstream', 'The translation service did not answer.');
  } finally {
    await settle(env, ctx, device, spent - reserved);
  }
}

/**
 * The request as it will be sent, rebuilt from its parts.
 *
 * Only what the app uses is copied across. A field nobody thought about, a
 * duplicate key or a link where a picture should be never reaches Nebius, so
 * none of them can be a way round the limits.
 */
function checkedChat(input, env) {
  const refuse = (detail) => { throw new Refusal(400, 'bad_request', detail); };
  let textLength = 0;
  let images = 0;
  const text = (value) => {
    if (typeof value !== 'string') refuse('Malformed message.');
    textLength += value.length;
    return value;
  };

  if (!Array.isArray(input.messages) || input.messages.length === 0 || input.messages.length > 80) refuse('Malformed messages.');
  const messages = input.messages.map((message) => {
    if (!message || typeof message !== 'object') refuse('Malformed message.');
    if (!['system', 'user', 'assistant', 'tool'].includes(message.role)) refuse('Malformed message.');
    const out = { role: message.role };

    if (Array.isArray(message.content)) {
      out.content = message.content.map((part) => {
        if (part?.type === 'text') return { type: 'text', text: text(part.text) };
        const url = part?.type === 'image_url' ? part.image_url?.url : undefined;
        // Never a link: Nebius would go and fetch it. Only the start is
        // looked at; checking a megabyte of base64 costs time and proves
        // nothing, since it is sent on as plain text either way.
        if (typeof url !== 'string' || !/^data:image\/(jpeg|png|webp|heic);base64,/.test(url)) refuse('Malformed message.');
        images += 1;
        return { type: 'image_url', image_url: { url } };
      });
    } else if (message.content !== undefined && message.content !== null) {
      out.content = text(message.content);
    }
    if (Array.isArray(message.tool_calls)) {
      out.tool_calls = message.tool_calls.slice(0, 8).map((call) => ({
        id: text(String(call?.id ?? '')),
        type: 'function',
        function: { name: text(String(call?.function?.name ?? '')), arguments: text(String(call?.function?.arguments ?? '')) },
      }));
    }
    if (message.tool_call_id !== undefined) out.tool_call_id = text(String(message.tool_call_id));
    if (message.name !== undefined) out.name = text(String(message.name));
    return out;
  });
  if (images > MAX_IMAGES) refuse('Too many pictures in one request.');

  const payload = { model: String(input.model ?? ''), messages };
  if (Number.isFinite(input.temperature)) payload.temperature = clamp(input.temperature, 0, 1.5);
  const cap = setting(env, 'MAX_TOKENS');
  payload.max_tokens = clamp(Math.floor(Number(input.max_tokens) || 2048), 1, cap);
  if (input.response_format !== undefined) payload.response_format = input.response_format;
  if (input.tools !== undefined) {
    if (!Array.isArray(input.tools)) refuse('Malformed tools.');
    // Functions the phone runs. Some services have tools they run themselves,
    // on the account's bill, and those are asked for in the same field.
    const tools = input.tools.map((tool) => {
      const { name, description = '', parameters = {} } = tool?.function ?? {};
      if (tool?.type !== 'function' || typeof name !== 'string' || typeof description !== 'string') refuse('Malformed tools.');
      return { type: 'function', function: { name, description, parameters } };
    });
    if (tools.length) Object.assign(payload, { tools, tool_choice: 'auto' });
  }
  for (const field of ['response_format', 'tools']) {
    const size = JSON.stringify(payload[field])?.length ?? 0;
    if (size > 20_000) refuse(`Malformed ${field}.`);
    textLength += size;
  }

  if (textLength > setting(env, 'MAX_TEXT_CHARS')) throw new Refusal(413, 'too_long', 'That is too much text for one request.');
  return { payload, textLength, images };
}

/**
 * "text-1" is the first text model, "vision-2" the second vision model.
 *
 * The app never names a model itself: which ones are used is decided here, so
 * a retired model is replaced for every phone at once, without an update.
 */
async function resolveModel(name, env) {
  const match = /^(text|vision)-([1-9])$/.exec(name);
  const models = match ? list(setting(env, match[1] === 'text' ? 'TEXT_MODELS' : 'VISION_MODELS')) : [];
  // Asked for more models than there are, the last one answers again. An
  // error here would hide the reason the others failed.
  const chosen = models[Math.min(Number(match?.[2]), models.length) - 1];
  if (!chosen) throw new Refusal(404, 'no_such_model', `No model called ${name.slice(0, 40)}.`);
  const swap = await env.DB.prepare('SELECT successor FROM swaps WHERE model = ?').bind(chosen).first();
  return swap?.successor ?? chosen;
}

function usageIn(answer) {
  try {
    const usage = JSON.parse(answer)?.usage;
    if (Number.isFinite(usage?.prompt_tokens) && Number.isFinite(usage?.completion_tokens)) return usage;
  } catch {
    // Estimated instead.
  }
  return undefined;
}

// MARK: - Search

async function search(env, ctx, device, body) {
  if (!env.TAVILY_API_KEY) throw new Refusal(503, 'not_set_up', 'Search is not set up on this server.');
  const input = parseObject(body);
  const query = String(input.query ?? '').trim().slice(0, 400);
  if (!query) throw new Refusal(400, 'bad_request', 'Nothing to search for.');

  await countSearch(env, ctx, device);
  let answered = false;
  try {
    const upstream = await ctx.fetch(`${trimSlash(setting(env, 'TAVILY_BASE_URL'))}/search`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${env.TAVILY_API_KEY}` },
      // Fixed here, not taken from the request: a deeper search costs double.
      body: JSON.stringify({ query, search_depth: 'basic', max_results: clamp(Number(input.max_results) || 5, 1, 5), include_answer: true }),
    });
    const answer = await upstream.text();
    if (!upstream.ok) return refusedUpstream(upstream.status, answer, 'Tavily', env.TAVILY_API_KEY, ctx);
    answered = true;
    return new Response(answer, { headers: JSON_HEADERS });
  } catch (error) {
    if (error instanceof Refusal) throw error;
    ctx.log('Tavily unreachable:', error?.name);
    throw new Refusal(502, 'upstream', 'Search did not answer.');
  } finally {
    if (!answered) await uncountSearch(env, ctx, device);
  }
}

/**
 * What the app hears when Nebius or Tavily says no.
 *
 * A rejected key or an empty account is the owner's to fix, so the app hears
 * "unavailable" and the owner sees the reason in the log. Everything else is
 * about this request or this model, and passes through: the app then tries
 * its next model.
 */
function refusedUpstream(status, answer, name, key, ctx, model = '') {
  if ([401, 402, 403, 432, 433].includes(status)) {
    ctx.log(`${name} refused the server's key or credit (HTTP ${status}). Check the key and balance.`);
    throw new Refusal(503, 'unavailable', `The ${name === 'Tavily' ? 'search' : 'translation'} service is not available right now.`);
  }
  ctx.log(`${name} answered HTTP ${status}${model ? ` for ${model}` : ''}`);
  let detail = `The service answered HTTP ${status}.`;
  try {
    const parsed = JSON.parse(answer);
    const said = parsed?.detail ?? parsed?.error?.message ?? parsed?.message;
    // Some gateways quote the header they did not like, key and all.
    if (typeof said === 'string' && !said.includes(key)) detail = said.slice(0, 300);
  } catch {
    // The status says enough.
  }
  return json({ code: 'upstream', detail }, status >= 500 ? 502 : status);
}

// MARK: - The allowance

async function reserve(env, ctx, device, cost) {
  const today = day(ctx.now);
  const add = env.DB.prepare(
    `INSERT INTO usage (device, day, requests, cost) VALUES (?, ?, 1, ?)
     ON CONFLICT (device, day) DO UPDATE SET requests = requests + 1, cost = cost + excluded.cost
     RETURNING requests, cost`,
  );
  const [mine, everyone] = await env.DB.batch([add.bind(device.id, today, cost), add.bind(EVERYONE, today, cost)]);
  if (device.plan === 'owner') return;

  // Compared without this request's own share: the last one of the day is
  // allowed to finish.
  const own = mine.results[0];
  const total = everyone.results[0];
  const over = Number(own.cost) - cost >= micros(setting(env, 'DEVICE_DAILY_USD'))
    || Number(own.requests) > setting(env, 'DEVICE_DAILY_REQUESTS') ? 'daily_limit'
    : Number(total.cost) - cost >= micros(setting(env, 'TOTAL_DAILY_USD')) ? 'busy' : null;
  if (!over) return;

  await env.DB.batch([device.id, EVERYONE].map((who) =>
    env.DB.prepare('UPDATE usage SET requests = requests - 1, cost = cost - ? WHERE device = ? AND day = ?').bind(cost, who, today)));
  if (over === 'busy') {
    ctx.log('TOTAL_DAILY_USD reached: everyone is refused until midnight UTC.');
    throw new Refusal(503, 'busy', 'NL Lens has reached its limit for today.', { resets: midnight(ctx.now) });
  }
  throw new Refusal(429, 'daily_limit', 'Today\'s allowance is used up.', { resets: midnight(ctx.now) });
}

async function settle(env, ctx, device, difference) {
  const today = day(ctx.now);
  await env.DB.batch([device.id, EVERYONE].map((who) =>
    env.DB.prepare('UPDATE usage SET cost = MAX(0, cost + ?) WHERE device = ? AND day = ?').bind(Math.round(difference), who, today)));
}

async function countSearch(env, ctx, device) {
  const today = day(ctx.now);
  const add = env.DB.prepare(
    `INSERT INTO usage (device, day, searches) VALUES (?, ?, 1)
     ON CONFLICT (device, day) DO UPDATE SET searches = searches + 1
     RETURNING searches`,
  );
  const [mine, everyone] = await env.DB.batch([add.bind(device.id, today), add.bind(EVERYONE, today)]);
  if (device.plan === 'owner') return;
  if (Number(mine.results[0].searches) > setting(env, 'DEVICE_DAILY_SEARCHES')
    || Number(everyone.results[0].searches) > setting(env, 'TOTAL_DAILY_SEARCHES')) {
    await uncountSearch(env, ctx, device);
    throw new Refusal(429, 'search_limit', 'No web lookups left today.', { resets: midnight(ctx.now) });
  }
}

/** Nothing was looked up, so nothing is counted. Otherwise one person with many
 * questions, all of them refused, would use up everyone's lookups. */
async function uncountSearch(env, ctx, device) {
  await env.DB.batch([device.id, EVERYONE].map((who) =>
    env.DB.prepare('UPDATE usage SET searches = searches - 1 WHERE device = ? AND day = ?').bind(who, day(ctx.now))));
}

/** Millionths of a dollar for this many tokens. */
function price(env, input, output) {
  return Math.ceil(input * setting(env, 'PRICE_INPUT_USD') + output * setting(env, 'PRICE_OUTPUT_USD'));
}

function micros(dollars) {
  return Math.round(dollars * 1_000_000);
}

async function slowDown(limiter, request, key) {
  if (!limiter) return;
  const who = key ?? request.headers.get('cf-connecting-ip') ?? 'unknown';
  const { success } = await limiter.limit({ key: who });
  if (!success) throw new Refusal(429, 'too_fast', 'Too many requests at once. Try again in a minute.');
}

// MARK: - Once a day

/**
 * Forgets what is no longer needed, and mends models.
 *
 * Nebius retires models every month or two and does not reroute them. This
 * reads its list once a day, and a configured model that has vanished is
 * swapped for its successor before anyone meets the error.
 */
export async function daily(env, deps = {}) {
  const now = deps.now ?? Date.now();
  const log = deps.log ?? ((...items) => console.error(...items));
  await env.DB.batch([
    env.DB.prepare('DELETE FROM usage WHERE day < ?').bind(day(now - 7 * DAY_MS)),
    env.DB.prepare('DELETE FROM devices WHERE seen_on < ? AND plan <> \'owner\' AND blocked = 0').bind(day(now - 90 * DAY_MS)),
  ]);

  if (!env.NEBIUS_API_KEY) return;
  let available;
  try {
    const answer = await (deps.fetch ?? fetch)(`${trimSlash(setting(env, 'NEBIUS_BASE_URL'))}/models`, {
      headers: { authorization: `Bearer ${env.NEBIUS_API_KEY}` },
    });
    if (!answer.ok) { log(`Nebius would not list its models (HTTP ${answer.status}). Check the key and balance.`); return; }
    available = new Set((await answer.json()).data.map((model) => model.id));
  } catch (error) {
    log('Could not read the model list:', error?.name);
    return;
  }
  // An empty list says nothing about any model.
  if (available.size === 0) return;

  const configured = new Set([...list(setting(env, 'TEXT_MODELS')), ...list(setting(env, 'VISION_MODELS'))]);
  for (const model of configured) {
    if (available.has(model)) {
      await env.DB.prepare('DELETE FROM swaps WHERE model = ?').bind(model).run();
      continue;
    }
    const next = successor(model, available);
    if (next) {
      await env.DB.prepare('INSERT INTO swaps (model, successor, found_on) VALUES (?, ?, ?) ON CONFLICT (model) DO UPDATE SET successor = excluded.successor')
        .bind(model, next, day(now)).run();
      log(`${model} was retired; using ${next}.`);
    } else {
      log(`${model} was retired and has no clear successor. Choose another in wrangler.toml.`);
    }
  }
}

/** The newest dated release of the same model ("Model-1017" for "Model").
 * Nothing else: a guessed model is one that always fails. */
export function successor(model, available) {
  const prefix = `${model}-`;
  const candidates = [...available].filter((id) => id.startsWith(prefix));
  const dated = candidates.filter((id) => !id.slice(prefix.length).includes('-'));
  return (dated.length ? dated : candidates).sort().at(-1);
}

// MARK: - Plumbing

const JSON_HEADERS = {
  'content-type': 'application/json; charset=utf-8',
  'cache-control': 'no-store',
  'x-content-type-options': 'nosniff',
};

async function readBody(request, limit) {
  const tooLarge = () => new Refusal(413, 'too_long', 'The request is too large.');
  const length = request.headers.get('content-length');
  if (Number(length ?? 0) > limit) throw tooLarge();
  if (length !== null || !request.body) {
    const bytes = new Uint8Array(await request.arrayBuffer());
    if (bytes.length > limit) throw tooLarge();
    return bytes;
  }

  // Sent without saying how long it is. The app never does; read in pieces, so
  // that nobody can fill the server's memory.
  const reader = request.body.getReader();
  const pieces = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) return concat(...pieces);
    size += value.length;
    if (size > limit) {
      reader.cancel().catch(() => {});
      throw tooLarge();
    }
    pieces.push(value);
  }
}

function parseObject(bytes) {
  try {
    const value = JSON.parse(new TextDecoder().decode(bytes));
    if (value && typeof value === 'object' && !Array.isArray(value)) return value;
  } catch {
    // Same answer as something that is not an object.
  }
  throw new Refusal(400, 'bad_request', 'Expected a JSON object.');
}

/** Short enough to read over the phone; useless to anyone else. */
export function supportID(id) {
  const letters = id.replace(/[^A-Za-z0-9]/g, '').toUpperCase();
  return `${letters.slice(0, 4)}-${letters.slice(4, 8)}`;
}

function day(ms) {
  return new Date(ms).toISOString().slice(0, 10);
}

function midnight(ms) {
  return new Date((Math.floor(ms / DAY_MS) + 1) * DAY_MS).toISOString();
}

export function setting(env, name) {
  const fallback = DEFAULTS[name];
  const raw = env[name];
  if (raw === undefined || raw === null || raw === '') return fallback;
  if (typeof fallback !== 'number') return String(raw);
  const value = Number(raw);
  return Number.isFinite(value) && value >= 0 ? value : fallback;
}

function list(raw) {
  return String(raw ?? '').split(',').map((item) => item.trim()).filter(Boolean);
}

function trimSlash(text) {
  return String(text).replace(/\/+$/, '');
}

function clamp(value, low, high) {
  return Math.min(high, Math.max(low, value));
}

function json(value, status = 200) {
  return new Response(JSON.stringify(value), { status, headers: JSON_HEADERS });
}
