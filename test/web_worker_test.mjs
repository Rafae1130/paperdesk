// The website's sign-in helper against a pretend Google. Run: node --test test/web_worker_test.mjs
import assert from 'node:assert/strict';
import { test } from 'node:test';
import worker from '../web/_worker.js';

const SCOPE = 'https://www.googleapis.com/auth/drive.file';
const env = { GOOGLE_CLIENT_ID: 'id', GOOGLE_CLIENT_SECRET: 'top-secret', ASSETS: { fetch: () => new Response('asset') } };

// Answers with what Google documents for this step, and keeps what it was asked.
let sent;
const google = (status, body) => {
  globalThis.fetch = async (url, init) => {
    sent = { url: `${url}`, ...Object.fromEntries(init.body) };
    if (status === 0) throw new TypeError('no connection');
    return new Response(typeof body === 'string' ? body : JSON.stringify(body), { status });
  };
};
const ask = async (path, { body = {}, cookie, headers = { 'X-Paperdesk': '1' }, method = 'POST', e = env } = {}) => {
  const res = await worker.fetch(
    new Request(`https://paperdesk.example${path}`, {
      method,
      headers: { ...headers, ...(cookie && { Cookie: cookie }) },
      ...(method === 'POST' && { body: JSON.stringify(body) }),
    }),
    e,
  );
  const text = await res.text();
  assert.ok(!text.includes('top-secret'), 'the secret must never leave the helper');
  return { status: res.status, cookie: res.headers.get('Set-Cookie'), text, json: text.startsWith('{') && JSON.parse(text) };
};

test('hands out a code to enter at Google', async () => {
  google(200, { device_code: 'd', user_code: 'ABCD', verification_url: 'https://www.google.com/device', expires_in: 1800, interval: 5 });
  const r = await ask('/api/device');
  assert.equal(r.status, 200);
  assert.equal(r.json.user_code, 'ABCD');
  assert.deepEqual(sent, { url: 'https://oauth2.googleapis.com/device/code', client_id: 'id', scope: SCOPE });
});

test('says to wait until the user has entered it', async () => {
  google(428, { error: 'authorization_pending' });
  assert.deepEqual([(await ask('/api/poll', { body: { device_code: 'd' } })).status, sent.device_code], [202, 'd']);
  google(403, { error: 'slow_down' });
  assert.deepEqual((await ask('/api/poll')).json, { wait: 'slow_down' });
});

test('keeps the lasting sign-in in a cookie that scripts cannot read, and does not show it', async () => {
  google(200, { access_token: 'a', expires_in: 3599, refresh_token: 'r//long', scope: SCOPE });
  const r = await ask('/api/poll', { body: { device_code: 'd' } });
  assert.deepEqual(r.json, { access_token: 'a', expires_in: 3599 });
  for (const part of ['=r//long;', 'HttpOnly', 'Secure', 'SameSite=Strict', 'Path=/api']) assert.ok(r.cookie.includes(part), part);
});

test('without access to Drive nothing is kept', async () => {
  google(200, { access_token: 'a', expires_in: 3599, refresh_token: 'r', scope: 'openid' });
  const r = await ask('/api/poll', { body: { device_code: 'd' } });
  assert.deepEqual([r.status, r.cookie], [400, null]);
});

test('renews access with the cookie, among other cookies', async () => {
  google(200, { access_token: 'a2', expires_in: 3599 });
  const r = await ask('/api/token', { cookie: 'x=1; __Secure-paperdesk=r//long; y=2' });
  assert.deepEqual([r.status, r.json.access_token, sent.refresh_token], [200, 'a2', 'r//long']);
  assert.match(r.cookie, /=r\/\/long;/);
});

test('signed out: without a cookie, or when Google has ended the sign-in', async () => {
  assert.equal((await ask('/api/token')).status, 401);
  google(400, { error: 'invalid_grant' });
  const r = await ask('/api/token', { cookie: '__Secure-paperdesk=old' });
  assert.equal(r.status, 401);
  assert.match(r.cookie, /=; .*Max-Age=0/);
});

test('trouble at Google is not taken for being signed out', async () => {
  for (const [status, body] of [[500, {}], [429, { error: 'rate' }], [0], [503, '<html>busy</html>']]) {
    google(status, body);
    const r = await ask('/api/token', { cookie: '__Secure-paperdesk=r' });
    assert.deepEqual([r.status, r.cookie], [502, null]);
  }
});

test('answers only the app itself', async () => {
  google(200, { access_token: 'a', expires_in: 1 });
  const cookie = '__Secure-paperdesk=r';
  assert.equal((await ask('/api/token', { cookie, headers: {} })).status, 403);
  assert.equal((await ask('/api/token', { cookie, method: 'GET' })).status, 403);
  assert.equal((await ask('/api/other')).status, 404);
});

test('says when the website has no Google client yet', async () => {
  const r = await ask('/api/device', { e: {} });
  assert.deepEqual([r.status, r.json.error], [503, 'Google sign-in is not set up yet']);
});

test('everything else is the app', async () => {
  assert.equal((await ask('/', { method: 'GET' })).text, 'asset');
});
