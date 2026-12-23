// Runs the relay on this machine, over Node's built-in SQLite instead of D1.
//
//   node dev.js            your keys from the environment (NEBIUS_API_KEY, ...)
//   FAKE=1 node dev.js     no keys and no internet: a stand-in for Nebius and
//                          Tavily, and one for Apple at POST /dev/attest
//
// For development and the end-to-end test only. It speaks plain HTTP and, with
// FAKE=1, lets anyone in. None of this is part of what is deployed.

import http from 'node:http';
import { FakeApple } from './test/fake-apple.js';
import { openDatabase } from './src/d1-sqlite.js';
import { handle } from './src/worker.js';

const APP_ID = 'TEAM123456.com.example.nllens';

export function startRelay({ port = 0, env = {}, fake = false, fetch: upstream } = {}) {
  const apple = fake ? new FakeApple() : undefined;
  const bindings = {
    DB: openDatabase(':memory:'),
    ...(fake ? { NEBIUS_API_KEY: 'fake', TAVILY_API_KEY: 'fake', RELAY_SECRET: 'fake', APP_IDS: APP_ID } : {}),
    ...env,
  };
  const deps = { fetch: upstream ?? (fake ? pretend : undefined), attestRoot: apple?.root };

  const server = http.createServer(async (incoming, outgoing) => {
    try {
      const chunks = [];
      for await (const chunk of incoming) chunks.push(chunk);
      const body = Buffer.concat(chunks);

      if (apple && incoming.url === '/dev/attest') {
        const { clientDataHash, ...options } = JSON.parse(body.toString());
        const made = apple.attest({ appID: APP_ID, clientDataHash: Buffer.from(clientDataHash, 'base64'), ...options });
        outgoing.writeHead(200, { 'content-type': 'application/json' });
        outgoing.end(JSON.stringify({ keyID: made.keyID.toString('base64'), attestation: made.attestation.toString('base64') }));
        return;
      }

      const headers = new Headers();
      for (const [name, value] of Object.entries(incoming.headers)) {
        if (typeof value === 'string' && (name.startsWith('x-nllens-') || name.startsWith('content-'))) headers.set(name, value);
      }
      const bodyless = incoming.method === 'GET' || incoming.method === 'HEAD';
      const response = await handle(new Request(`http://${incoming.headers.host ?? 'localhost'}${incoming.url}`, {
        method: incoming.method, headers, body: bodyless ? undefined : body,
      }), bindings, deps);
      outgoing.writeHead(response.status, Object.fromEntries(response.headers));
      outgoing.end(response.body ? Buffer.from(await response.arrayBuffer()) : undefined);
    } catch (error) {
      console.error(error);
      outgoing.writeHead(500, { 'content-type': 'application/json' });
      outgoing.end('{"code":"internal","detail":"dev server error"}');
    }
  });

  return new Promise((resolve) => {
    server.listen(port, '127.0.0.1', () => resolve({ server, port: server.address().port, env: bindings }));
  });
}

/** Answers like Nebius and Tavily, in the shapes the app reads. */
async function pretend(url, init) {
  const reply = (value) => new Response(JSON.stringify(value), { headers: { 'content-type': 'application/json' } });
  if (String(url).endsWith('/search')) {
    return reply({ answer: 'A stand-in answer.', results: [{ title: 'Stand-in', url: 'https://example.com', content: 'Nothing real.' }] });
  }
  const { messages, model } = JSON.parse(init.body);
  const last = messages.at(-1).content;
  const said = typeof last === 'string' ? last : last.filter((part) => part.type === 'text').map((part) => part.text).join('\n');
  // A translation request lists its runs as JSON; give each one back in English.
  const runs = [...said.matchAll(/"id"\s*:\s*(\d+)[^}]*?"(?:text|nl)"\s*:\s*"((?:[^"\\]|\\.)*)"/g)];
  const picture = Array.isArray(last) ? last.find((part) => part.type === 'image_url')?.image_url.url : undefined;
  const content = runs.length ? JSON.stringify(runs.map(([, id, nl]) => ({ id: Number(id), nl, en: `EN ${nl}` })))
    : picture ? JSON.stringify({ summary: `A picture of ${picture.split(',')[1].length} characters.`, actions: [], warnings: [] })
      : 'A stand-in reply.';
  return reply({
    model,
    choices: [{ message: { role: 'assistant', content }, finish_reason: 'stop' }],
    usage: { prompt_tokens: 1000, completion_tokens: 500 },
  });
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const { port } = await startRelay({ port: Number(process.env.PORT ?? 8787), env: process.env.FAKE ? {} : { ...process.env }, fake: Boolean(process.env.FAKE) });
  console.log(`NL Lens relay on http://127.0.0.1:${port}${process.env.FAKE ? ' (stand-ins for Nebius, Tavily and Apple)' : ''}`);
}
