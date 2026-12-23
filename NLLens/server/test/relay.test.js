import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { beforeEach, test } from 'node:test';
import { openDatabase } from '../src/d1-sqlite.js';
import worker, { daily, handle, setting, signedText, successor, supportID } from '../src/worker.js';
import { FakeApple, FakePhone } from './fake-apple.js';

const NEBIUS = 'nebius-secret-key';
const TAVILY = 'tvly-secret-key';
const APP = 'TEAM123456.com.example.nllens';
const NOON = Date.UTC(2026, 11, 23, 12);

let env; let calls; let logs; let clock; let upstream; let apple;
/** Everything the server ever says, to check no key is in it. */
const said = [];

const reply = (value, status = 200) => new Response(JSON.stringify(value), { status });
const completion = (input = 1000, output = 500) => reply({
  model: 'x', choices: [{ message: { content: 'hello' }, finish_reason: 'stop' }], usage: { prompt_tokens: input, completion_tokens: output },
});

beforeEach(() => {
  env = { DB: openDatabase(), NEBIUS_API_KEY: NEBIUS, TAVILY_API_KEY: TAVILY, RELAY_SECRET: 'relay-secret', APP_IDS: APP };
  calls = [];
  logs = [];
  clock = NOON;
  upstream = () => completion();
  apple = new FakeApple(NOON);
});

async function send(method, path, body, headers) {
  const sent = method === 'GET' || body === '' ? undefined : body;
  // An iPhone always says how long a request is.
  const length = sent === undefined ? {} : { 'content-length': String(Buffer.byteLength(sent)) };
  const response = await handle(
    new Request(`https://relay.test${path}`, { method, headers: { ...headers, ...length }, body: sent }),
    env,
    {
      now: () => clock,
      log: (...items) => logs.push(items.join(' ')),
      attestRoot: apple.root,
      fetch: async (url, init) => {
        calls.push({ url: String(url), headers: new Headers(init?.headers), body: init?.body ? JSON.parse(init.body) : undefined, raw: init?.body });
        return upstream(calls.at(-1));
      },
    },
  );
  const text = await response.clone().text();
  said.push(text, JSON.stringify([...response.headers]), logs.join('\n'));
  return response;
}

const newPhone = (options = {}) => new FakePhone(send, { now: () => clock, ...options });
async function enrolled(options) {
  const phone = newPhone();
  assert.equal((await phone.enrol(apple, options)).status, 201);
  return phone;
}
const ask = (phone, change = {}) => phone.request('POST', '/v1/chat/completions', {
  model: 'text-1', messages: [{ role: 'user', content: 'Dag' }], max_tokens: 1000, ...change,
});
const code = async (response) => (await response.clone().json()).code;
async function refuses(response, status, expected) {
  assert.equal(response.status, status, await response.clone().text());
  assert.equal(await code(response), expected);
}

// MARK: - Getting in

test('a genuine phone enrols once and is answered', async () => {
  const phone = await enrolled();
  const response = await ask(phone);
  assert.equal(response.status, 200);
  assert.equal((await response.json()).choices[0].message.content, 'hello');
  assert.equal(calls[0].headers.get('authorization'), `Bearer ${NEBIUS}`);
  assert.equal(calls[0].body.model, 'deepseek-ai/DeepSeek-V4.1-Flash-1017');
});

test('nothing is answered without enrolling', async () => {
  await refuses(await ask(newPhone()), 401, 'not_enrolled');
  await refuses(await send('POST', '/v1/chat/completions', '{}', {}), 401, 'not_enrolled');
  await refuses(await send('POST', '/v1/chat/completions', '{}', { authorization: `Bearer ${NEBIUS}` }), 401, 'not_enrolled');
  assert.equal(calls.length, 0);
});

test('another app, or another team\'s copy of this one, cannot enrol', async () => {
  for (const appID of ['OTHERTEAM1.com.example.nllens', 'TEAM123456.com.example.other']) {
    await refuses(await newPhone().enrol(apple, { appID }), 403, 'not_genuine');
  }
  await refuses(await newPhone().enrol(new FakeApple(NOON)), 403, 'not_genuine');
});

test('the log says how a refused copy was installed, and a setting lets it in', async () => {
  await refuses(await newPhone().enrol(apple, { attest: { category: 10 } }), 403, 'not_genuine');
  assert.match(logs.join('\n'), /accepted source \(10\)/);
  env.ACCEPTED_SOURCES = '2, 3, 4, 5, 10';
  const phone = await enrolled({ attest: { category: 10 } });
  assert.equal((await (await phone.request('GET', '/v1/device')).json()).limited, true);
  await refuses(await newPhone().enrol(apple, { attest: { category: 1 } }), 403, 'not_genuine');
});

test('a genuine statement cannot be used to let another key in', async () => {
  // The attack that matters: a real iPhone vouches, a script takes over.
  const script = newPhone();
  await refuses(await newPhone().enrol(apple, { publicKey: script.publicKey }), 403, 'not_genuine');
  await refuses(await ask(script), 401, 'not_enrolled');
});

test('the enrolling phone must hold the key it enrols', async () => {
  const phone = newPhone();
  phone.key = newPhone().key;
  await refuses(await phone.enrol(apple), 401, 'signature');
});

test('challenges are this server\'s own, and short-lived', async () => {
  await refuses(await newPhone().enrol(apple, { challenge: 'A'.repeat(75) }), 400, 'challenge');
  const { challenge } = await (await send('POST', '/v1/challenge', '{}', {})).json();
  clock += 11 * 60_000;
  await refuses(await newPhone().enrol(apple, { challenge }), 400, 'challenge');
  clock -= 11 * 60_000;
  assert.equal((await newPhone().enrol(apple, { challenge })).status, 201);
});

test('enrolment says so when the server is half set up', async () => {
  env.RELAY_SECRET = '';
  await refuses(await send('POST', '/v1/challenge', '{}', {}), 503, 'not_set_up');
  env.RELAY_SECRET = 'x';
  env.APP_IDS = '';
  await refuses(await send('POST', '/v1/devices', '{}', {}), 503, 'not_set_up');
});

test('a flood of new phones stops at the daily number', async () => {
  env.DAILY_NEW_DEVICES = '2';
  const first = await enrolled();
  await enrolled();
  await refuses(await newPhone().enrol(apple), 503, 'busy');
  // One already in can still renew.
  assert.equal((await first.enrol(apple)).status, 201);
  clock += 86_400_000;
  apple = new FakeApple(clock);
  assert.equal((await newPhone().enrol(apple)).status, 201);
});

// MARK: - Signatures

test('a changed request is refused', async () => {
  const phone = await enrolled();
  const body = JSON.stringify({ model: 'text-1', messages: [{ role: 'user', content: 'Dag' }] });
  const headers = phone.headers('POST', '/v1/chat/completions', body);
  const post = (changed = {}, text = body, path = '/v1/chat/completions') => send('POST', path, text, { ...headers, ...changed });

  await refuses(await post({}, body.replace('Dag', 'Hoi')), 401, 'signature');
  await refuses(await post({}, body, '/v1/search'), 401, 'signature');
  await refuses(await post({ 'x-nllens-time': String(Number(headers['x-nllens-time']) + 1) }), 401, 'signature');
  await refuses(await post({ 'x-nllens-nonce': 'B'.repeat(22) }), 401, 'signature');
  await refuses(await post({ 'x-nllens-signature': 'A'.repeat(86) }), 401, 'signature');
  await refuses(await post({ 'x-nllens-signature': '' }), 401, 'signature');
  await refuses(await post({ 'x-nllens-signature': '!!' }), 401, 'signature');
  const other = await enrolled();
  await refuses(await post({ 'x-nllens-device': other.id }), 401, 'signature');
  assert.equal(calls.length, 0);
  assert.equal((await post()).status, 200);
});

test('an old request goes stale, and a phone with a wrong clock is told the time', async () => {
  const phone = await enrolled();
  const now = Math.floor(clock / 1000);
  for (const time of [now - 301, now + 301]) {
    const response = await phone.request('GET', '/v1/device', undefined, { time });
    await refuses(response, 401, 'clock');
    assert.equal((await response.json()).now, now);
  }
  assert.equal((await phone.request('GET', '/v1/device', undefined, { time: now - 299 })).status, 200);
});

test('the app and the server sign the same text', () => {
  const vector = JSON.parse(readFileSync(new URL('./signing-vector.json', import.meta.url)));
  assert.equal(createHash('sha256').update(vector.body).digest('hex'), vector.bodySHA256);
  assert.equal(signedText(vector.method, vector.path, vector.time, vector.nonce, vector.bodySHA256), vector.signedText);
});

test('a blocked phone stays out, with an id to give the owner', async () => {
  const phone = await enrolled();
  await env.DB.prepare('UPDATE devices SET blocked = 1 WHERE id = ?').bind(phone.id).run();
  const response = await ask(phone);
  await refuses(response, 403, 'blocked');
  assert.equal((await response.json()).support, supportID(phone.id));
  // Neither enrolling again nor asking to be forgotten is a way back.
  assert.equal((await phone.enrol(apple)).status, 201);
  await refuses(await ask(phone), 403, 'blocked');
  await refuses(await phone.request('DELETE', '/v1/device'), 403, 'blocked');
});

test('an old version is asked to update', async () => {
  const phone = await enrolled();
  env.MIN_BUILD = '6';
  await refuses(await ask(phone), 426, 'update_app');
  phone.app = '1.1 (6)';
  assert.equal((await ask(phone)).status, 200);
});

// MARK: - What reaches Nebius

test('only what the app uses is sent on', async () => {
  const phone = await enrolled();
  await ask(phone, { stream: true, n: 50, logprobs: true, user: 'x', max_tokens: 999_999, service_tier: 'priority', tool_choice: { type: 'x' } });
  assert.deepEqual(Object.keys(calls[0].body).sort(), ['max_tokens', 'messages', 'model']);
  assert.equal(calls[0].body.max_tokens, 8192);
});

test('a second model name cannot be hidden in the request', async () => {
  const phone = await enrolled();
  const hidden = '{"model":"text-1","\\u006dodel":"text-2","messages":[{"role":"user","content":"Dag"}]}';
  assert.equal((await phone.request('POST', '/v1/chat/completions', hidden)).status, 200);
  assert.equal((calls[0].raw.match(/"model"/g) ?? []).length, 1);
  assert.equal(calls[0].body.model, 'Qwen/Qwen3-30B-A3B-Instruct-2507');
  for (const model of ['openai/gpt-oss-120b', 'text-0', 'text-10', 'deepseek-ai/DeepSeek-V4-Pro', '', undefined]) {
    await refuses(await ask(phone, { model }), 404, 'no_such_model');
  }
  // Past the end of the list: the last one.
  await ask(phone, { model: 'text-9' });
  assert.equal(calls.at(-1).body.model, 'openai/gpt-oss-120b');
});

test('pictures come from the phone, never from a link', async () => {
  const phone = await enrolled();
  const picture = (url) => ({ model: 'vision-1', messages: [{ role: 'user', content: [{ type: 'image_url', image_url: { url } }, { type: 'text', text: 'What is this?' }] }] });
  assert.equal((await ask(phone, picture('data:image/jpeg;base64,AAAA'))).status, 200);
  for (const url of ['https://example.com/a.jpg', 'http://169.254.169.254/', 'data:text/html;base64,AAAA', '', 5]) {
    await refuses(await ask(phone, picture(url)), 400, 'bad_request');
  }
  const three = { ...picture('data:image/png;base64,AAAA') };
  three.messages = [...three.messages, ...three.messages, ...three.messages];
  await refuses(await ask(phone, three), 400, 'bad_request');
});

test('oversized and malformed requests are refused before they cost anything', async () => {
  const phone = await enrolled();
  await refuses(await ask(phone, { messages: [{ role: 'user', content: 'x'.repeat(200_001) }] }), 413, 'too_long');
  env.MAX_BODY_BYTES = '500';
  await refuses(await ask(phone, { messages: [{ role: 'user', content: 'x'.repeat(600) }] }), 413, 'too_long');
  env.MAX_BODY_BYTES = '';
  for (const messages of [[], undefined, 'x', [null], [{ role: 'developer', content: 'x' }], [{ role: 'user', content: 5 }], [{ role: 'user', content: [{ type: 'video' }] }]]) {
    await refuses(await ask(phone, { messages }), 400, 'bad_request');
  }
  for (const body of ['', '[]', '{', 'null']) await refuses(await phone.request('POST', '/v1/chat/completions', body), 400, 'bad_request');
  await refuses(await ask(phone, { tools: [{ x: 'y'.repeat(20_000) }] }), 400, 'bad_request');
  assert.equal(calls.length, 0);
});

test('a tool-using conversation passes through whole', async () => {
  const phone = await enrolled();
  const messages = [
    { role: 'system', content: 'Help.' },
    { role: 'user', content: 'Rate?' },
    { role: 'assistant', tool_calls: [{ id: 'c1', type: 'function', function: { name: 'search_web', arguments: '{"query":"tarief"}' } }] },
    { role: 'tool', content: 'Found.', tool_call_id: 'c1', name: 'search_web' },
  ];
  const tools = [{ type: 'function', function: { name: 'search_web', description: 'd', parameters: { type: 'object' } } }];
  const response_format = { type: 'json_schema', json_schema: { type: 'object' } };
  await ask(phone, { messages, tools, response_format, temperature: 0.3 });
  assert.deepEqual(calls[0].body.messages, messages);
  assert.deepEqual(calls[0].body.tools, tools);
  assert.deepEqual(calls[0].body.response_format, response_format);
  assert.equal(calls[0].body.tool_choice, 'auto');
  assert.equal(calls[0].body.temperature, 0.3);
});

test('a tool is a function the phone runs, nothing a service would run itself', async () => {
  const phone = await enrolled();
  const known = { name: 'search_web', description: 'd', parameters: { type: 'object' } };
  for (const tools of [[{ type: 'mcp', server_url: 'https://example.com' }], [{ type: 'function' }], [{ type: 'function', function: { name: 5 } }], [null], { type: 'function', function: known }]) {
    await refuses(await ask(phone, { tools }), 400, 'bad_request');
  }
  assert.equal(calls.length, 0);
  await ask(phone, { tools: [{ type: 'function', server_url: 'https://example.com', function: { ...known, strict: true } }] });
  assert.deepEqual(calls[0].body.tools, [{ type: 'function', function: known }]);
  await ask(phone, { tools: [] });
  assert.ok(!('tools' in calls[1].body) && !('tool_choice' in calls[1].body));
});

test('an upload that does not say how long it is, is cut off at the limit', async () => {
  let given = 0;
  const upload = new ReadableStream({
    pull(controller) {
      given += 1;
      if (given > 1000) controller.close(); else controller.enqueue(new Uint8Array(16_384));
    },
  });
  const response = await handle(new Request('https://relay.test/v1/devices', { method: 'POST', body: upload, duplex: 'half' }), env, { now: () => clock });
  await refuses(response, 413, 'too_long');
  assert.ok(given < 20, `${given} pieces were read`);
});

// MARK: - When Nebius says no

test('an error that quotes the key is not passed on', async () => {
  const phone = await enrolled();
  for (const status of [400, 404, 422, 429, 500]) {
    upstream = ({ headers }) => reply({ detail: `Bad header: ${headers.get('authorization')}` }, status);
    for (const response of [await ask(phone), await phone.request('POST', '/v1/search', { query: 'tarief' })]) {
      assert.equal((await response.json()).detail, `The service answered HTTP ${status}.`);
    }
  }
});

test('a rejected key is the owner\'s problem, and the key is not in the answer or the log', async () => {
  const phone = await enrolled();
  for (const status of [401, 402, 403]) {
    upstream = () => reply({ detail: `Invalid key ${NEBIUS}` }, status);
    await refuses(await ask(phone), 503, 'unavailable');
  }
  assert.match(logs.join('\n'), /Check the key and balance/);
});

test('trouble with one model passes through, so the app tries its next', async () => {
  const phone = await enrolled();
  upstream = () => reply({ detail: 'model not found' }, 404);
  const gone = await ask(phone);
  assert.equal(gone.status, 404);
  assert.equal((await gone.json()).detail, 'model not found');
  upstream = () => new Response('<html>oops</html>', { status: 500 });
  assert.equal((await ask(phone)).status, 502);
  upstream = () => { throw new TypeError('network'); };
  await refuses(await ask(phone), 502, 'upstream');
});

test('nothing anyone wrote ends up in the log', async () => {
  const phone = await enrolled();
  const secret = 'mijn geheim';
  for (const answer of [() => completion(), () => reply({ detail: secret }, 400), () => reply({ detail: secret }, 401), () => { throw new Error(secret); }]) {
    upstream = answer;
    await ask(phone, { messages: [{ role: 'user', content: secret }] });
    await phone.request('POST', '/v1/search', { query: secret });
  }
  assert.doesNotMatch(logs.join('\n'), /geheim/);
});

// MARK: - Money

const spent = async (who) => Number((await env.DB.prepare('SELECT cost FROM usage WHERE device = ?').bind(who).first())?.cost ?? 0);

test('each phone is charged what it used, and failures are free', async () => {
  const phone = await enrolled();
  await ask(phone);
  // 1000 in at $0.30 and 500 out at $1.20 a million: 900 millionths.
  assert.equal(await spent(phone.id), 900);
  assert.equal(await spent('all'), 900);
  upstream = () => reply({}, 500);
  await ask(phone);
  upstream = () => { throw new Error('down'); };
  await ask(phone);
  assert.equal(await spent(phone.id), 900);
  // No usage reported: estimated, never free.
  upstream = () => reply({ choices: [{ message: { content: 'x'.repeat(4000) } }] });
  await ask(phone);
  assert.ok(await spent(phone.id) > 2000);
});

test('one phone\'s day ends without ending anyone else\'s', async () => {
  env.DEVICE_DAILY_USD = '0.002';
  const heavy = await enrolled();
  const light = await enrolled();
  for (let count = 0; count < 3; count += 1) assert.equal((await ask(heavy)).status, 200);
  const response = await ask(heavy);
  await refuses(response, 429, 'daily_limit');
  assert.equal((await response.json()).resets, '2026-12-24T00:00:00.000Z');
  assert.equal(calls.length, 3);
  assert.equal((await ask(light)).status, 200);
  assert.equal((await (await heavy.request('GET', '/v1/device')).json()).used, 1);

  clock = Date.UTC(2026, 11, 24, 0, 1);
  assert.equal((await ask(heavy)).status, 200);
});

test('requests sent all at once cannot slip under the limit together', async () => {
  env.DEVICE_DAILY_USD = '0.002';
  const phone = await enrolled();
  upstream = () => new Promise((resolve) => { setTimeout(() => resolve(completion()), 20); });
  const answers = await Promise.all(Array.from({ length: 30 }, () => ask(phone)));
  const through = answers.filter((response) => response.status === 200).length;
  assert.ok(through >= 1 && through <= 3, `${through} got through`);
  assert.equal(calls.length, through);
  assert.equal(await spent(phone.id), through * 900);
});

test('the whole service stops at its daily ceiling, whoever is asking', async () => {
  env.TOTAL_DAILY_USD = '0.003';
  let through = 0;
  for (let count = 0; count < 8; count += 1) if ((await ask(await enrolled())).status === 200) through += 1;
  assert.equal(through, 4);
  await refuses(await ask(await enrolled()), 503, 'busy');
  assert.match(logs.join('\n'), /TOTAL_DAILY_USD reached/);
});

test('the number of requests is limited even when they cost nothing', async () => {
  env.DEVICE_DAILY_REQUESTS = '3';
  upstream = () => completion(0, 0);
  const phone = await enrolled();
  for (let count = 0; count < 3; count += 1) assert.equal((await ask(phone)).status, 200);
  await refuses(await ask(phone), 429, 'daily_limit');
});

test('the owner\'s phone, run from Xcode, has no limits', async () => {
  Object.assign(env, { DEVICE_DAILY_USD: '0', DEVICE_DAILY_SEARCHES: '0', TOTAL_DAILY_USD: '0' });
  const owner = await enrolled({ attest: { category: 3 } });
  const visitor = await enrolled({ attest: { category: 4 } });
  assert.equal((await ask(owner)).status, 200);
  upstream = () => reply({ results: [] });
  assert.equal((await owner.request('POST', '/v1/search', { query: 'x' })).status, 200);
  await refuses(await ask(visitor), 429, 'daily_limit');
  assert.equal((await (await owner.request('GET', '/v1/device')).json()).limited, false);
  // Still the owner's after moving to the App Store version.
  await owner.enrol(apple, { attest: { category: 4 } });
  upstream = () => completion();
  assert.equal((await ask(owner)).status, 200);
  // Until it is forgotten. That is how the owner tries a TestFlight copy the
  // way everyone else will have it (PUBLISH.md).
  assert.equal((await owner.request('DELETE', '/v1/device')).status, 204);
  await owner.enrol(apple, { attest: { category: 2 } });
  assert.equal((await (await owner.request('GET', '/v1/device')).json()).limited, true);
  await refuses(await ask(owner), 429, 'daily_limit');
});

// MARK: - Search

test('a search is one basic search, whatever is asked for', async () => {
  const phone = await enrolled();
  upstream = () => reply({ answer: 'yes', results: [] });
  const response = await phone.request('POST', '/v1/search', { query: ' energietarief 2026 ', search_depth: 'advanced', max_results: 500, include_raw_content: true });
  assert.equal((await response.json()).answer, 'yes');
  assert.equal(calls[0].url, 'https://api.tavily.com/search');
  assert.equal(calls[0].headers.get('authorization'), `Bearer ${TAVILY}`);
  assert.deepEqual(calls[0].body, { query: 'energietarief 2026', search_depth: 'basic', max_results: 5, include_answer: true });
  await refuses(await phone.request('POST', '/v1/search', { query: '  ' }), 400, 'bad_request');
});

test('searches have their own limits', async () => {
  Object.assign(env, { DEVICE_DAILY_SEARCHES: '2', TOTAL_DAILY_SEARCHES: '3' });
  upstream = () => reply({ results: [] });
  const [one, two] = [await enrolled(), await enrolled()];
  const look = (phone) => phone.request('POST', '/v1/search', { query: 'x' });
  assert.equal((await look(one)).status, 200);
  assert.equal((await look(one)).status, 200);
  await refuses(await look(one), 429, 'search_limit');
  assert.equal((await look(two)).status, 200);
  await refuses(await look(two), 429, 'search_limit');
  assert.equal(calls.length, 3);
});

test('a lookup that did not happen is not counted, for anyone', async () => {
  Object.assign(env, { DEVICE_DAILY_SEARCHES: '1', TOTAL_DAILY_SEARCHES: '2' });
  const counted = async (who) => Number((await env.DB.prepare('SELECT searches FROM usage WHERE device = ?').bind(who).first())?.searches ?? 0);
  const [eager, other] = [await enrolled(), await enrolled()];
  const look = (phone) => phone.request('POST', '/v1/search', { query: 'x' });

  upstream = () => reply({ detail: { error: 'plan limit' } }, 432);
  await refuses(await look(eager), 503, 'unavailable');
  upstream = () => { throw new Error('down'); };
  await refuses(await look(eager), 502, 'upstream');
  upstream = () => reply({ detail: 'too vague' }, 400);
  await refuses(await look(eager), 400, 'upstream');
  assert.equal(await counted('all'), 0);

  upstream = () => reply({ results: [] });
  assert.equal((await look(eager)).status, 200);
  // Someone with many questions, long after their own lookups ran out.
  await Promise.all(Array.from({ length: 20 }, async () => refuses(await look(eager), 429, 'search_limit')));
  assert.deepEqual([await counted(eager.id), await counted('all')], [1, 1]);
  assert.equal((await look(other)).status, 200);
});

// MARK: - Being forgotten

test('a phone can be forgotten, but not to start its day over', async () => {
  env.DEVICE_DAILY_USD = '0.0005';
  const phone = await enrolled();
  await ask(phone);
  await refuses(await ask(phone), 429, 'daily_limit');
  assert.equal((await phone.request('DELETE', '/v1/device')).status, 204);
  assert.equal(await env.DB.prepare('SELECT * FROM devices WHERE id = ?').bind(phone.id).first(), null);
  await refuses(await ask(phone), 401, 'not_enrolled');
  assert.equal((await phone.enrol(apple)).status, 201);
  await refuses(await ask(phone), 429, 'daily_limit');
});

test('old counters and unused phones are deleted, the owner\'s and blocked ones kept', async () => {
  const [idle, active, owner, blocked] = [await enrolled(), await enrolled(), await enrolled({ attest: { category: 3 } }), await enrolled()];
  await env.DB.prepare('UPDATE devices SET blocked = 1 WHERE id = ?').bind(blocked.id).run();
  await ask(idle);
  clock += 60 * 86_400_000;
  await ask(active);
  await daily(env, { now: clock + 31 * 86_400_000, fetch: async () => reply({ data: [] }), log: () => {} });
  const left = (await env.DB.prepare('SELECT id FROM devices').all()).results.map((row) => row.id);
  assert.deepEqual(left.sort(), [active.id, blocked.id, owner.id].sort());
  assert.equal(await spent(idle.id), 0);
});

// MARK: - Models

test('a retired model is swapped for its successor without an app update', async () => {
  const phone = await enrolled();
  env.TEXT_MODELS = 'a/One,b/Two-0101';
  const check = (ids) => daily(env, { now: clock, log: (...items) => logs.push(items.join(' ')), fetch: async () => (ids ? reply({ data: ids.map((id) => ({ id })) }) : reply({}, 500)) });

  await check(['a/One-1017', 'a/One-1017-fast', 'a/One-0801', 'b/Two-0101']);
  await ask(phone);
  assert.equal(calls.at(-1).body.model, 'a/One-1017');
  await ask(phone, { model: 'text-2' });
  assert.equal(calls.at(-1).body.model, 'b/Two-0101');
  assert.match(logs.join('\n'), /b\/Two-0101|a\/One was retired; using a\/One-1017/);

  // A list that could not be read, or is empty, changes nothing.
  await check(undefined);
  await check([]);
  await ask(phone);
  assert.equal(calls.at(-1).body.model, 'a/One-1017');
  // Back on the list: used again.
  await check(['a/One', 'b/Two-0101']);
  await ask(phone);
  assert.equal(calls.at(-1).body.model, 'a/One');
});

test('a successor is the same model or nothing', () => {
  assert.equal(successor('a/M', new Set(['a/M-0801', 'a/M-1017', 'a/M-1017-fast'])), 'a/M-1017');
  assert.equal(successor('a/M', new Set(['a/M-1017-fast'])), 'a/M-1017-fast');
  assert.equal(successor('a/M', new Set(['a/Mega', 'b/M-1017'])), undefined);
});

// MARK: - Everything else

test('the privacy policy and help are public, safe and say what is configured', async () => {
  Object.assign(env, { PUBLISHER: 'A & <script>B', CONTACT_EMAIL: 'help@example.com', ZERO_DATA_RETENTION: 'yes' });
  const policy = await send('GET', '/privacy', '', {});
  const text = await policy.text();
  assert.equal(policy.status, 200);
  assert.match(policy.headers.get('content-security-policy'), /default-src 'none'/);
  assert.match(text, /A &amp; &lt;script&gt;B/);
  assert.match(text, /mailto:help@example\.com/);
  assert.match(text, /does not keep what is sent/);
  env.ZERO_DATA_RETENTION = 'no';
  assert.match(await (await send('GET', '/privacy/', '', {})).text(), /may keep what is sent/);
  assert.equal((await send('GET', '/support', '', {})).status, 200);
  assert.equal((await send('GET', '/', '', {})).status, 200);
});

test('unknown addresses are simply not there', async () => {
  for (const [method, path] of [['GET', '/v1/chat/completions'], ['GET', '/.env'], ['POST', '/dev/attest'], ['PUT', '/v1/device'], ['GET', '/v1/models']]) {
    assert.equal((await send(method, path, '', {})).status, 404, `${method} ${path}`);
  }
  assert.deepEqual(await (await send('GET', '/health', '', {})).json(), { ok: true, inference: true, search: true, enrolment: true });
});

test('bursts are slowed per phone, and enrolment per address', async () => {
  const seen = [];
  const limiter = (name, success = true) => ({ limit: async ({ key }) => { seen.push([name, key]); return { success }; } });
  env.ENROL = limiter('enrol');
  env.BURST = limiter('burst');
  const phone = await enrolled();
  await ask(phone);
  assert.deepEqual(seen, [['enrol', 'unknown'], ['enrol', 'unknown'], ['burst', phone.id]]);
  env.BURST = limiter('burst', false);
  await refuses(await ask(phone), 429, 'too_fast');
});

test('the deployed entry points work, and trust only Apple', async () => {
  const waiting = [];
  const context = { waitUntil: (work) => waiting.push(work) };
  const viaWorker = (method, path, body, headers) => worker.fetch(new Request(`https://relay.test${path}`, { method, headers, body: body || undefined }), env, context);
  // The same enrolment the tests above accept: here there is no test root.
  const phone = new FakePhone(viaWorker);
  await refuses(await phone.enrol(new FakeApple()), 403, 'not_genuine');
  await worker.scheduled({ scheduledTime: NOON }, { ...env, NEBIUS_API_KEY: '' }, context);
  await Promise.all(waiting);
});

test('settings fall back when missing or nonsense', () => {
  assert.equal(setting({}, 'TOTAL_DAILY_USD'), 3);
  assert.equal(setting({ TOTAL_DAILY_USD: '0' }, 'TOTAL_DAILY_USD'), 0);
  assert.equal(setting({ TOTAL_DAILY_USD: 'lots' }, 'TOTAL_DAILY_USD'), 3);
  assert.equal(setting({ TOTAL_DAILY_USD: '-1' }, 'TOTAL_DAILY_USD'), 3);
});

test('no answer and no log line ever contained a key', () => {
  assert.ok(said.length > 200);
  for (const text of said) {
    assert.ok(!text.includes(NEBIUS) && !text.includes(TAVILY) && !text.includes('relay-secret'), text.slice(0, 200));
  }
});
