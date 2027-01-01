// The website's helper for GPT (web/_worker.js) against the stand-in for OpenAI. Run: node --test test/gpt_worker_test.mjs
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { after, before, beforeEach, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import worker from '../web/_worker.js';

const PORT = 8071 + Number(process.env.PORTS ?? 0), BASE = `http://127.0.0.1:${PORT}`, SITE = 'https://paperdesk.example';
const env = { OPENAI_BASE: BASE, ASSETS: { fetch: () => new Response('asset') } };
let server, jar;

before(async () => {
  server = spawn(process.execPath, [fileURLToPath(new URL('../tool/fake_openai.mjs', import.meta.url)), `--port=${PORT}`]);
  await new Promise((ok) => server.stdout.once('data', ok));
});
after(() => server.kill());
beforeEach(async () => {
  jar = new Map();
  await debug('mode/ok');
  await debug('signin/ok');
});

const debug = (what) => fetch(`${BASE}/debug/${what}`, { method: 'POST' });
const log = async () => (await fetch(`${BASE}/debug`)).json();

// As a browser does it: keeps the cookies, and shows the page only what it may see.
async function ask(what, { body = {}, headers = {}, method = 'POST', e = env, raw = false } = {}) {
  const text = typeof body === 'string' ? body : JSON.stringify(body);
  const res = await worker.fetch(
    new Request(`${SITE}/api/gpt/${what}`, {
      method,
      headers: {
        'X-Paperdesk': '1', Origin: SITE, 'Sec-Fetch-Site': 'same-origin', 'Content-Type': 'application/json', 'Content-Length': `${text.length}`,
        ...(jar.size && { Cookie: [...jar].map(([k, v]) => `${k}=${v}`).join('; ') }),
        ...headers,
      },
      ...(method === 'POST' && { body: text }),
    }),
    e,
  );
  for (const c of res.headers.getSetCookie()) {
    for (const part of ['HttpOnly', 'Secure', 'SameSite=Strict', 'Path=/api/gpt']) assert.ok(c.includes(part), part);
    const [name, value] = [c.slice(0, c.indexOf('=')), c.slice(c.indexOf('=') + 1).split(';')[0]];
    value ? jar.set(name, value) : jar.delete(name);
  }
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
  if (raw) return res;
  const answer = await res.text();
  assert.ok(!answer.includes('renew-'), 'the lasting sign-in must never reach the page');
  return { status: res.status, json: answer.startsWith('{') ? JSON.parse(answer) : null, text: answer };
}

async function attempt(client = 'dynamic_agent_client') {
  const verifier = randomBytes(32).toString('base64url'), nonce = randomBytes(16).toString('base64url'), redirect_uri = 'http://127.0.0.1:1455/auth/callback';
  const q = new URLSearchParams({
    client_id: client, ...(client === 'dynamic_agent_client' && { agent_name_hint: 'Paperdesk' }), ext_agent_host_id: 'urn:uuid:0f8fad5b-d9cb-469f-a165-70867728950e',
    response_type: 'code', redirect_uri, scope: 'openid chatgpt.tokens.use.direct', state: 's', nonce, code_challenge: createHash('sha256').update(verifier).digest('base64url'),
    code_challenge_method: 'S256', show: '1',
  });
  const { back } = await (await fetch(`${BASE}/api/accounts/authorize?${q}`)).json(), got = new URL(back).searchParams;
  return { code: got.get('code'), client_id: got.get('client_id'), verifier, nonce, redirect_uri };
}
const signIn = async (more = {}) => ask('signin', { body: { ...(await attempt()), ...more } });

test('signs in, keeps the lasting part from the page, and asks', async () => {
  const r = await signIn();
  assert.deepEqual([r.status, r.json.account, r.json.expires_in], [200, 'user-1', 3540]);
  assert.match(jar.get('__Secure-paperdesk-gpt'), /^oaiapp_\w+~renew-/);
  const pass = { Authorization: `Bearer ${r.json.access_token}` };
  assert.equal((await ask('models', { headers: pass })).json.models.length, 3);
  const q = await ask('ask', { headers: pass, body: { model: 'gpt-6.2-sol', input: [{ role: 'user', content: [{ type: 'input_text', text: 'Hello' }] }], store: false, stream: true } });
  assert.ok(q.text.includes('response.completed'));
});

test('a sign-in that is not verified changes nothing', async () => {
  await signIn();
  const old = jar.get('__Secure-paperdesk-gpt');
  for (const how of ['badkey', 'badnonce', 'badaud', 'expired', 'noplan']) {
    await debug(`signin/${how}`);
    const r = await signIn();
    assert.deepEqual([how, r.status, r.json.access_token, jar.get('__Secure-paperdesk-gpt')], [how, 400, undefined, old]);
  }
  await debug('signin/other');
  assert.deepEqual([(await signIn({ account: 'user-1' })).status, jar.get('__Secure-paperdesk-gpt')], [409, old]);
});

test('a code works once, and only with its own secret', async () => {
  const a = await attempt();
  assert.equal((await ask('signin', { body: { ...a, verifier: 'wrong' } })).status, 400);
  assert.equal((await ask('signin', { body: a })).status, 400);
  assert.equal((await signIn({ redirect_uri: 'https://evil.example/auth/callback' })).status, 400);
});

test('a page that is loaded again gets the same pass; after an hour it is renewed', async () => {
  const first = (await signIn()).json.access_token, before = (await log()).renewals;
  assert.equal((await ask('token')).json.access_token, first);
  assert.equal((await log()).renewals, before);
  jar.delete('__Secure-paperdesk-gpt-pass');
  const old = jar.get('__Secure-paperdesk-gpt'), r = await ask('token');
  assert.deepEqual([r.status, r.json.access_token === first, jar.get('__Secure-paperdesk-gpt') === old], [200, false, false]);
  assert.notEqual((await ask('token', { body: { fresh: true } })).json.access_token, r.json.access_token);
});

test('trouble at OpenAI does not end the sign-in', async () => {
  await signIn();
  const had = jar.get('__Secure-paperdesk-gpt');
  const r = await ask('token', { body: { fresh: true }, e: { ...env, OPENAI_BASE: 'http://127.0.0.1:9' } });
  assert.deepEqual([r.status, jar.get('__Secure-paperdesk-gpt')], [502, had]);
});

test('two windows that renew at once: the later answer does not delete the new sign-in', async () => {
  await signIn();
  jar.delete('__Secure-paperdesk-gpt-pass');
  const old = new Map(jar);
  assert.equal((await ask('token')).status, 200);
  const now = jar;
  jar = old;
  assert.deepEqual([(await ask('token')).status, jar.size], [409, 1]);
  jar = now;
  assert.equal((await ask('token', { body: { again: true } })).status, 200);
});

test('a sign-in that is over is deleted', async () => {
  await signIn();
  await debug('revoke');
  assert.equal((await ask('token', { body: { fresh: true } })).status, 409);
  assert.deepEqual([(await ask('token', { body: { fresh: true, again: true } })).status, jar.size], [401, 0]);
  assert.equal((await ask('token')).status, 401);
});

test('signing out withdraws the access; if OpenAI does not confirm it, it says so', async () => {
  await signIn();
  const before = (await log()).revoked;
  assert.deepEqual([(await ask('signout')).json, jar.size, (await log()).revoked], [{ withdrawn: true }, 0, before + 1]);
  await signIn();
  await debug('mode/down');
  assert.deepEqual([(await ask('signout')).json, jar.size], [{ withdrawn: false }, 0]);
});

test('is no relay: only the app, only these requests, only so much', async () => {
  const pass = { Authorization: `Bearer ${(await signIn()).json.access_token}` };
  const asked = (await log()).questions.length;
  for (const headers of [{ 'X-Paperdesk': '' }, { 'Sec-Fetch-Site': 'cross-site' }, { 'Sec-Fetch-Site': 'same-site' }, { Origin: 'https://evil.example' }]) {
    assert.equal((await ask('ask', { headers: { ...pass, ...headers } })).status, 403);
  }
  assert.equal((await ask('ask', { headers: pass, method: 'GET' })).status, 403);
  assert.equal((await ask('files', { headers: pass })).status, 404);
  assert.equal((await ask('ask%2F..%2Ffiles', { headers: pass })).status, 404);
  assert.equal((await ask('ask')).status, 401);
  assert.equal((await ask('ask', { headers: { ...pass, 'Content-Length': `${25 * 1024 * 1024}` } })).status, 413);
  assert.equal((await ask('ask', { headers: { ...pass, 'Content-Length': '' } })).status, 411);
  assert.equal((await ask('ask', { headers: pass, e: { ...env, GPT_OFF: '1' } })).status, 404);
  assert.equal((await log()).questions.length, asked);
});

test('follows no redirect', async () => {
  const pass = { Authorization: `Bearer ${(await signIn()).json.access_token}` }, real = globalThis.fetch;
  let how;
  globalThis.fetch = async (url, init) => ((how = init.redirect), new Response(null, { status: 302, headers: { Location: 'https://evil.example' } }));
  try {
    assert.deepEqual([(await ask('models', { headers: pass })).status, how], [502, 'manual']);
  } finally {
    globalThis.fetch = real;
  }
});

test('the answer comes through word by word', async () => {
  await debug('mode/slow');
  const pass = { Authorization: `Bearer ${(await signIn()).json.access_token}` };
  const res = await ask('ask', { raw: true, headers: pass, body: { model: 'm', input: [{ role: 'user', content: [{ type: 'input_text', text: 'Hi' }] }], store: false, stream: true } });
  const reader = res.body.getReader(), from = Date.now();
  await reader.read();
  const first = Date.now() - from;
  while (!(await reader.read()).done);
  assert.ok(Date.now() - from > first + 300, 'not all at once');
});
