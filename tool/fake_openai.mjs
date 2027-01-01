// A stand-in for OpenAI's sign-in and for GPT, for testing the chat without an account and without using up anybody's allowance:
//
//   node tool/fake_openai.mjs [--port=8097]
//
// It signs its tokens with a key made at the start, as OpenAI does, and replaces the renewal token at every renewal; one used twice ends the
// sign-in. Everything is kept in memory.
//
//   GET  /debug                what was asked: questions (with their pictures as sizes), sign-ins, renewals
//   POST /debug/mode/NAME      how the next questions are answered: ok, slow, long, limit, limitlater, refuse, break, down, empty, evil
//   POST /debug/signin/NAME    how the next sign-in goes: ok, badkey, badnonce, badaud, expired, noplan, other (another account)
//   POST /debug/expire         ends all passes, as after an hour;  /debug/revoke  ends the sign-ins;  /debug/lose  the next renewal's answer is lost
//   GET  /api/accounts/authorize?...   agrees at once and sends the browser back to 127.0.0.1, where on an iPad nobody listens.
//                              With &show=1 it only says the address, to paste.
//
// The answer quotes the paper: a true passage from the page that the question names ("page 3"; otherwise the first), and a made-up one.
import http from 'node:http';
import { createHash, generateKeyPairSync, randomUUID, sign } from 'node:crypto';

const port = Number(process.argv.find((a) => a.startsWith('--port='))?.slice(7) ?? 8097);
const keys = generateKeyPairSync('rsa', { modulusLength: 2048 }), others = generateKeyPairSync('rsa', { modulusLength: 2048 });
const jwk = { ...keys.publicKey.export({ format: 'jwk' }), kid: 'k1', use: 'sig', alg: 'RS256' };
const b64 = (v) => Buffer.from(typeof v === 'string' ? v : JSON.stringify(v)).toString('base64url');
const jwt = (claims, key = keys) => {
  const body = `${b64({ alg: 'RS256', kid: 'k1' })}.${b64(claims)}`;
  return `${body}.${sign('sha256', Buffer.from(body), key.privateKey).toString('base64url')}`;
};

let mode = 'ok', signin = 'ok', lose = false;
const codes = new Map(), passes = new Set(), renewals = new Map(), used = new Set();
const log = { questions: [], signins: 0, renewals: 0, revoked: 0, models: 0, stopped: 0, problems: [] };
const PLAN = 'chatgpt.tokens.use.direct';

const tokens = (client) => {
  const access_token = `pass.${randomUUID()}.${'x'.repeat(900)}`, refresh_token = `renew-${randomUUID()}`;
  passes.add(access_token);
  renewals.set(refresh_token, client);
  return { access_token, refresh_token, token_type: 'Bearer', expires_in: 3600, scope: `${signin === 'noplan' ? '' : PLAN} openid offline_access` };
};

const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));

function answer(input, instructions = '') {
  if (instructions.includes('Return only JSON')) return JSON.stringify({words:['latency','hardware']});
  const text = input.flatMap((m) => (typeof m.content === 'string' ? [m.content] : m.content.map((c) => c.text ?? ''))).join('\n');
  const asked = input.at(-1).content.map((c) => c.text ?? '').join(' '), question = asked.split('The reader asks: ').at(-1);
  const n = Number(/page (\d+)/.exec(question)?.[1] ?? 1), page = text.split(`[Page ${n}]\n`)[1]?.split('\n\n[Page ')[0] ?? '';
  const words = page.split(/\s+/).filter(Boolean).slice(12, 21).join(' ');
  const paperNumber = /\[Paper (\d+)\]/.exec(text)?.[1];
  const cite = paperNumber ? `${paperNumber} p${n}` : `p${n}`;
  const earlier = input.filter((m) => m.role === 'assistant').length, pictures = input.at(-1).content.filter((c) => c.type === 'input_image').length;
  return [
    `You asked: **${question.slice(0, 80)}** This is answer ${earlier + 1} of the chat.`,
    pictures ? `I see ${pictures} picture.` : '',
    asked.includes('Words the reader selected') ? 'It is about selected words.' : '',
    words ? `- The paper says it here. [[${cite}|${words}]]` : 'No text of the paper came along.',
    `- And this is not in it. [[${cite}|purple elephants negotiate the thermal budget of integrated circuits]]`,
  ].filter(Boolean).join('\n');
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${req.headers.host}`), parts = [];
  for await (const p of req) parts.push(p);
  const body = Buffer.concat(parts).toString();
  // What the installed app and the page that the sign-in opens need; the helper does not.
  const json = (status, v) => res.writeHead(status, { 'Content-Type': 'application/json', 'Access-Control-Allow-Origin': '*' }).end(JSON.stringify(v));
  const path = url.pathname;
  if (path === '/debug') return json(200, log);
  if (path.startsWith('/debug/')) {
    const [, , what, name] = path.split('/');
    if (what === 'mode') mode = name;
    if (what === 'signin') signin = name;
    if (what === 'expire') passes.clear();
    if (what === 'revoke') renewals.clear(), passes.clear();
    if (what === 'lose') lose = true;
    return json(200, { mode, signin });
  }
  if (path === '/.well-known/jwks.json') return json(200, { keys: [jwk] });
  if (path === '/api/accounts/authorize') {
    const q = url.searchParams, client = q.get('client_id') === 'dynamic_agent_client' ? `oaiapp_${randomUUID().replaceAll('-', '')}` : q.get('client_id');
    const good = q.get('response_type') === 'code' && q.get('code_challenge_method') === 'S256' && q.get('state') && q.get('nonce') &&
      /^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(q.get('ext_agent_host_id')) &&
      /^http:\/\/127\.0\.0\.1:\d+\/auth\/callback$/.test(q.get('redirect_uri')) && q.get('scope').includes(PLAN) &&
      (q.get('client_id') === 'dynamic_agent_client') === q.has('agent_name_hint');
    if (!good) return json(400, { error: 'bad sign-in request' });
    const code = `ac_${randomUUID()}`;
    codes.set(code, { client, nonce: q.get('nonce'), challenge: q.get('code_challenge'), back: q.get('redirect_uri') });
    const back = `${q.get('redirect_uri')}?${new URLSearchParams({ code, scope: PLAN, state: q.get('state'), client_id: client })}`;
    if (q.has('show')) return json(200, { back });
    return res.writeHead(302, { Location: back }).end();
  }
  if (path === '/api/accounts/oauth/token' && req.method === 'POST') {
    const f = new URLSearchParams(body);
    if (f.get('grant_type') === 'authorization_code') {
      const c = codes.get(f.get('code'));
      codes.delete(f.get('code'));
      const good = c && c.client === f.get('client_id') && c.back === f.get('redirect_uri') && c.challenge === createHash('sha256').update(f.get('code_verifier')).digest('base64url');
      if (!good) return json(400, { error: 'invalid_grant' });
      log.signins++;
      const now = Math.floor(Date.now() / 1000);
      const id_token = jwt({
        iss: 'https://auth.openai.com', aud: signin === 'badaud' ? 'oaiapp_else' : [c.client], sub: signin === 'other' ? 'user-2' : 'user-1', iat: now,
        exp: signin === 'expired' ? now - 4000 : now + 3600, nonce: signin === 'badnonce' ? 'x' : c.nonce,
      }, signin === 'badkey' ? others : keys);
      return json(200, { ...tokens(c.client), id_token });
    }
    const old = f.get('refresh_token'), client = renewals.get(old);
    if (used.has(old)) return renewals.clear(), json(400, { error: { code: 'refresh_token_reused' } });
    if (!client || client !== f.get('client_id')) return json(400, { error: 'invalid_grant' });
    renewals.delete(old);
    used.add(old);
    log.renewals++;
    const t = tokens(client);
    if (lose) return (lose = false), res.destroy();
    return json(200, t);
  }
  if (path === '/api/accounts/oauth/revoke') {
    if (mode === 'down') return json(503, {});
    renewals.delete(new URLSearchParams(body).get('token'));
    log.revoked++;
    return res.writeHead(200).end();
  }
  if (!path.startsWith('/v1/')) return json(404, {});
  if (!passes.has((req.headers.authorization ?? '').replace('Bearer ', ''))) return json(401, { error: { code: 'subscription_sharing_invalid_user' } });
  if (path === '/v1/models' && req.method === 'GET') {
    log.models++;
    const levels = (...all) => all.map((effort) => ({ effort, description: 'x' }));
    return json(200, { models: [{ slug: 'gpt-6.2-mini', display_name: 'GPT-6.2 Mini', visibility: 'list', supported_reasoning_levels: levels('low', 'medium') }, { slug: 'gpt-6.2-sol', display_name: 'GPT-6.2 Sol', visibility: 'list', supported_reasoning_levels: levels('low', 'medium', 'high', 'xhigh', 'max', 'ultra') }, { slug: 'hidden', display_name: 'Hidden', visibility: 'hide' }] });
  }
  if (path !== '/v1/responses' || req.method !== 'POST') return json(404, {});
  const q = JSON.parse(body);
  const allowed = ['model', 'instructions', 'input', 'reasoning', 'store', 'stream'];
  if (q.store !== false || q.stream !== true || !Array.isArray(q.input) || Object.keys(q).some((k) => !allowed.includes(k))) {
    log.problems.push(Object.keys(q));
    return json(400, { error: { code: 'subscription_sharing_unsupported_capability' } });
  }
  log.questions.push({
    model: q.model, strength: q.reasoning?.effort ?? null, letters: body.length,
    input: q.input.map((m) => ({ role: m.role, text: (typeof m.content === 'string' ? m.content : m.content.map((c) => c.text ?? '').join('\n')), pictures: typeof m.content === 'string' ? [] : m.content.filter((c) => c.type === 'input_image').map((c) => c.image_url.length) })),
  });
  // As OpenAI says it for a strength that a model does not have.
  if (q.model === 'gpt-6.2-mini' && !['low', 'medium', undefined].includes(q.reasoning?.effort)) return json(400, { error: { code: 'unsupported_value', param: 'reasoning.effort', message: 'x' } });
  if (mode === 'limit') return json(429, { error: { code: 'subscription_sharing_usage_limit_exceeded', message: 'x' } });
  if (mode === 'down') return json(503, { detail: 'x' });
  res.writeHead(200, { 'Content-Type': 'text/event-stream' });
  const send = (e) => res.write(`event: ${e.type}\ndata: ${JSON.stringify(e)}\n\n`);
  let gone = false;
  res.on('close', () => { if (!res.writableFinished) { gone = true; log.stopped++; } });
  send({ type: 'response.created', response: {} });
  if (mode === 'refuse') { send({ type: 'response.incomplete', response: { incomplete_details: { reason: 'content_filter' } } }); return res.end(); }
  let text = mode === 'empty' ? '' : answer(q.input, q.instructions);
  if (mode === 'long') text += `\n${Array.from({ length: 400 }, (_, i) => `Sentence ${i} goes on for a while.`).join(' ')}`;
  if (mode === 'evil') text = '<img src="https://evil.example/x.png"> ![x](https://evil.example/y.png) [click](https://evil.example/z) <script>alert(1)</script>';
  const bits = text.match(/[\s\S]{1,12}/g) ?? [];
  for (const [i, delta] of bits.entries()) {
    if (gone) return;
    if (i === Math.floor(bits.length / 2)) {
      if (mode === 'break') return res.destroy();
      if (mode === 'limitlater') { send({ type: 'response.failed', response: { error: { code: 'subscription_sharing_usage_limit_exceeded' } } }); return res.end(); }
    }
    send({ type: 'response.output_text.delta', delta });
    await wait(mode === 'slow' || mode === 'long' ? 60 : 8);
  }
  send({ type: 'response.completed', response: { usage: {} } });
  res.end();
});
server.listen(port, '127.0.0.1', () => console.log(`Stand-in for OpenAI on http://127.0.0.1:${port}`));
