// Signs the browser version in to Google. Google gives lasting access only to a server that knows the app's secret, so this
// small helper asks on the browser's behalf. It stores nothing: the long-lived token lives in a cookie that only this address
// gets back and that scripts on the page cannot read. PDFs and notes go straight from the browser to Google Drive.
const SCOPE = 'https://www.googleapis.com/auth/drive.file';
const DEVICE = 'urn:ietf:params:oauth:grant-type:device_code';
const COOKIE = '__Secure-paperdesk';

const reply = (status, body, cookie) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
      ...(cookie !== undefined && { 'Set-Cookie': cookie }),
    },
  });

// 400 days is the longest a browser keeps a cookie; every renewal starts the count again.
const keep = (token, seconds = 400 * 24 * 3600) =>
  `${COOKIE}=${token}; Path=/api; Max-Age=${seconds}; HttpOnly; Secure; SameSite=Strict`;

const kept = (request) =>
  (request.headers.get('Cookie') ?? '').split(/; */).find((c) => c.startsWith(`${COOKIE}=`))?.slice(COOKIE.length + 1);

async function google(env, path, fields) {
  let res;
  try {
    res = await fetch(`${env.GOOGLE_BASE ?? 'https://oauth2.googleapis.com'}${path}`, {
      method: 'POST',
      body: new URLSearchParams({ client_id: env.GOOGLE_CLIENT_ID, ...fields }),
    });
    return { ok: res.ok, status: res.status, json: await res.json() };
  } catch {
    return { ok: false, status: 502, json: {} };
  }
}

// Google being busy must not look like being signed out.
const trouble = ({ status, json }) =>
  status >= 500 || status === 429
    ? reply(502, { error: 'Google did not answer' })
    : reply(400, { error: json.error_description ?? json.error ?? `Google answered with ${status}` });

const token = (json) => ({ access_token: json.access_token, expires_in: json.expires_in });

async function api(request, env) {
  const url = new URL(request.url);
  // A page on another address cannot send this header without permission, which it never gets.
  if (request.method !== 'POST' || request.headers.get('X-Paperdesk') !== '1') return reply(403, { error: 'Not allowed' });
  if (!env.GOOGLE_CLIENT_ID || !env.GOOGLE_CLIENT_SECRET) return reply(503, { error: 'Google sign-in is not set up yet' });
  const secret = { client_secret: env.GOOGLE_CLIENT_SECRET };
  switch (url.pathname) {
    case '/api/device': {
      const r = await google(env, '/device/code', { scope: SCOPE });
      if (!r.ok) return trouble(r);
      const { device_code, user_code, verification_url, expires_in, interval } = r.json;
      return reply(200, { device_code, user_code, verification_url, expires_in, interval });
    }
    case '/api/poll': {
      const { device_code } = await request.json();
      const r = await google(env, '/token', { ...secret, device_code: `${device_code}`, grant_type: DEVICE });
      if (r.ok) {
        if (!`${r.json.scope}`.split(' ').includes(SCOPE)) return reply(400, { error: "Access to Drive was not ticked on Google's page" });
        return reply(200, token(r.json), keep(r.json.refresh_token));
      }
      if (['authorization_pending', 'slow_down'].includes(r.json.error)) return reply(202, { wait: r.json.error });
      if (r.json.error === 'access_denied') return reply(400, { error: 'Sign-in was cancelled' });
      if (r.json.error === 'expired_token') return reply(400, { error: 'The code ran out; try again' });
      return trouble(r);
    }
    case '/api/token': {
      const refresh_token = kept(request);
      if (!refresh_token) return reply(401, { error: 'Not signed in to Google' });
      const r = await google(env, '/token', { ...secret, refresh_token, grant_type: 'refresh_token' });
      if (r.ok) return reply(200, token(r.json), keep(refresh_token));
      if (r.json.error === 'invalid_grant') return reply(401, { error: 'Google ended this sign-in; connect again' }, keep('', 0));
      return trouble(r);
    }
    // Only here: taking the access back at Google would sign out the other devices as well.
    case '/api/signout':
      return reply(200, {}, keep('', 0));
  }
  return reply(404, { error: 'Not found' });
}

// The chat's part: GPT through the user's ChatGPT plan. A browser may not read OpenAI's answers itself, so they come through here. Exactly
// five requests, each with one fixed address; nothing is kept, and nothing is written down. The lasting sign-in lies in a cookie that scripts
// cannot read. OpenAI replaces it at every renewal, so the pass it gives for an hour has a cookie too: a page that is loaded again, or a
// second one, gets that one and need not renew. GPT_OFF=1 switches all of it off.
const ISSUER = 'https://auth.openai.com', API = 'https://api.openai.com/v1', PLAN = 'chatgpt.tokens.use.direct';
const SIGNIN = '__Secure-paperdesk-gpt', PASS = '__Secure-paperdesk-gpt-pass';
const MOST = 24 * 1024 * 1024; // a question with its pictures
// How OpenAI says that a sign-in is over. Anything else must not end it.
const OVER = ['invalid_grant', 'invalid_refresh_token', 'token_expired', 'refresh_token_expired', 'refresh_token_invalidated', 'refresh_token_reused', 'invalid_client'];

const cookie = (name, value, seconds) => `${name}=${value}; Path=/api/gpt; Max-Age=${seconds}; HttpOnly; Secure; SameSite=Strict`;
const read = (request, name) =>
  (request.headers.get('Cookie') ?? '').split(/; */).find((c) => c.startsWith(`${name}=`))?.slice(name.length + 1);
const unpack = (s) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
const parts = (jwt) => `${jwt}`.split('.').slice(0, 2).map((p) => JSON.parse(new TextDecoder().decode(unpack(p))));

const say = (status, body, cookies = []) => {
  const r = reply(status, body);
  for (const c of cookies) r.headers.append('Set-Cookie', c);
  return r;
};

async function openai(env, path, fields) {
  try {
    const res = await fetch(`${env.OPENAI_BASE ?? ISSUER}${path}`, { method: 'POST', redirect: 'manual', body: new URLSearchParams(fields) });
    const text = await res.text();
    let json = {};
    try { json = JSON.parse(text); } catch { /* the answer to signing out is empty */ }
    return { status: res.status, json };
  } catch {
    return { status: 502, json: {} };
  }
}

// Who signed in, if the ID token is OpenAI's own, for this app and this very attempt.
async function verified(env, token, client, nonce) {
  const [head, claims] = parts(token);
  if (head.alg !== 'RS256') return null;
  const res = await fetch(`${env.OPENAI_BASE ?? ISSUER}/.well-known/jwks.json`, { redirect: 'manual' });
  if (!res.ok) return null;
  const jwk = (await res.json()).keys.find((k) => k.kty === 'RSA' && k.kid === head.kid && (k.use ?? 'sig') === 'sig');
  if (!jwk) return null;
  const how = { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' };
  const key = await crypto.subtle.importKey('jwk', { kty: 'RSA', n: jwk.n, e: jwk.e, alg: 'RS256', ext: true }, how, false, ['verify']);
  const cut = token.lastIndexOf('.');
  if (!(await crypto.subtle.verify(how, key, unpack(token.slice(cut + 1)), new TextEncoder().encode(token.slice(0, cut))))) return null;
  const aud = [].concat(claims.aud);
  const good = claims.iss === ISSUER && aud.includes(client) && (aud.length === 1 || claims.azp === client) &&
    claims.exp > Date.now() / 1000 - 60 && claims.nonce === nonce && typeof claims.sub === 'string' && claims.sub;
  return good ? claims.sub : null;
}

// What OpenAI gave, as cookies and as the page gets it: only the pass for an hour.
function given(json, client, refresh, more = {}) {
  const seconds = Math.max(0, (Number(json.expires_in) || 3600) - 60), until = Math.floor(Date.now() / 1000) + seconds;
  const pass = `${until}.${json.access_token}`;
  // A browser keeps none of more than 4096 letters. Without it the page renews when it is loaded again.
  const short = pass.length < 3800 ? cookie(PASS, pass, seconds) : cookie(PASS, '', 0);
  return say(200, { access_token: json.access_token, expires_in: seconds, ...more }, [cookie(SIGNIN, `${client}~${refresh}`, 30 * 24 * 3600), short]);
}

const gone = [cookie(SIGNIN, '', 0), cookie(PASS, '', 0)];
const plain = (v, shape = /^[\w.~+/=-]{1,4000}$/) => typeof v === 'string' && shape.test(v);

// The two that go on to OpenAI with the page's own pass. The answer runs through as it comes.
async function through(request, env, path, method) {
  const pass = request.headers.get('Authorization') ?? '';
  if (!/^Bearer [\w.~+/=-]+$/.test(pass)) return say(401, { error: 'Not signed in' });
  const size = Number(request.headers.get('Content-Length') ?? NaN);
  if (method === 'POST') {
    if (!(size > 0)) return say(411, { error: { code: 'no length' } });
    if (size > MOST) return say(413, { error: { code: 'too large' } });
  }
  let res;
  try {
    res = await fetch(`${env.OPENAI_BASE ? `${env.OPENAI_BASE}/v1` : API}${path}`, {
      method,
      redirect: 'manual',
      signal: request.signal,
      headers: { Authorization: pass, ...(method === 'POST' && { 'Content-Type': 'application/json' }) },
      ...(method === 'POST' && { body: request.body, duplex: 'half' }),
    });
  } catch {
    return say(502, { error: { code: 'no connection' } });
  }
  if (res.status >= 300 && res.status < 400 || res.type === 'opaqueredirect') return say(502, { error: { code: 'redirect' } });
  return new Response(res.body, {
    status: res.status,
    headers: {
      'Content-Type': /^text\/event-stream/.test(res.headers.get('Content-Type') ?? '') ? 'text/event-stream' : 'application/json',
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}

async function gpt(request, env) {
  const url = new URL(request.url), origin = request.headers.get('Origin');
  // Only the app itself: another website cannot send this header without permission, which it never gets.
  if (request.method !== 'POST' || request.headers.get('X-Paperdesk') !== '1' || ![null, 'same-origin'].includes(request.headers.get('Sec-Fetch-Site')) ||
    (origin !== null && origin !== url.origin)) return say(403, { error: 'Not allowed' });
  if (env.GPT_OFF) return say(404, { error: 'The chat is switched off' });
  const resource = API;
  switch (url.pathname) {
    case '/api/gpt/models': return through(request, env, '/models', 'GET');
    case '/api/gpt/ask': return through(request, env, '/responses', 'POST');
    case '/api/gpt/signin': {
      const { code, client_id, verifier, nonce, redirect_uri, account } = await request.json();
      if (![code, client_id, verifier, nonce].every((v) => plain(v)) || client_id.includes('~') || client_id === 'dynamic_agent_client' ||
        !plain(redirect_uri, /^http:\/\/127\.0\.0\.1:\d{2,5}\/auth\/callback$/)) return say(400, { error: 'This address is not complete. Copy all of it.' });
      const r = await openai(env, '/api/accounts/oauth/token', { grant_type: 'authorization_code', client_id, code, code_verifier: verifier, redirect_uri, resource });
      if (r.status >= 500 || r.status === 429) return say(502, { error: 'OpenAI did not answer' });
      if (r.status !== 200) return say(400, { error: 'OpenAI did not accept this sign-in. Begin again with step 1.' });
      let sub = null;
      try { sub = await verified(env, r.json.id_token, client_id, nonce); } catch { /* not verified */ }
      if (!sub) return say(400, { error: 'The sign-in could not be verified. Begin again with step 1.' });
      if (!`${r.json.scope}`.split(' ').includes(PLAN)) return say(400, { error: "The use of your ChatGPT plan was not allowed on OpenAI's page. Sign in once more and allow it." });
      if (!plain(r.json.access_token, /^[\w.~+/=-]+$/) || !plain(r.json.refresh_token)) return say(400, { error: 'OpenAI did not allow staying signed in. Try again.' });
      if (account !== undefined && account !== sub) return say(409, { error: 'other account' });
      return given(r.json, client_id, r.json.refresh_token, { account: sub });
    }
    case '/api/gpt/token': {
      const { fresh, again } = await request.json();
      const [until, pass] = [Number.parseInt(read(request, PASS) ?? '0', 10), (read(request, PASS) ?? '').replace(/^\d+\./, '')];
      const left = until - Math.floor(Date.now() / 1000);
      // [fresh]: OpenAI has just turned this one down.
      if (pass && left > 120 && fresh !== true) return say(200, { access_token: pass, expires_in: left });
      const [client_id, ...rest] = (read(request, SIGNIN) ?? '').split('~'), refresh_token = rest.join('~');
      if (!client_id || !refresh_token) return say(401, { error: 'Not signed in' });
      const r = await openai(env, '/api/accounts/oauth/token', { grant_type: 'refresh_token', client_id, refresh_token, resource });
      if (r.status === 200 && plain(r.json.access_token, /^[\w.~+/=-]+$/)) return given(r.json, client_id, plain(r.json.refresh_token) ? r.json.refresh_token : refresh_token);
      const why = r.json.error?.code ?? r.json.error;
      // Another window may have renewed it at the same moment; then its new sign-in is in the browser by now, and must not be deleted.
      if (OVER.includes(why) && why !== 'invalid_client' && again !== true) return say(409, { error: 'again' });
      if (OVER.includes(why)) return say(401, { error: 'This sign-in is over', client: why !== 'invalid_client' }, gone);
      return say(502, { error: 'OpenAI did not answer' });
    }
    case '/api/gpt/signout': {
      const [client_id, ...rest] = (read(request, SIGNIN) ?? '').split('~'), token = rest.join('~');
      let withdrawn = !token;
      for (let i = 0; i < 2 && !withdrawn; i++) {
        const r = await openai(env, '/api/accounts/oauth/revoke', { token, token_type_hint: 'refresh_token', client_id });
        withdrawn = r.status === 200;
        if (r.status < 500) break;
      }
      return say(200, { withdrawn }, gone);
    }
  }
  return say(404, { error: 'Not found' });
}

export default {
  async fetch(request, env) {
    const path = new URL(request.url).pathname;
    if (!path.startsWith('/api/')) return env.ASSETS.fetch(request);
    try {
      return await (path.startsWith('/api/gpt/') ? gpt(request, env) : api(request, env));
    } catch {
      return reply(400, { error: 'Bad request' });
    }
  },
};
