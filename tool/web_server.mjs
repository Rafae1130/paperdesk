// Serves the browser version on this computer the way Cloudflare Pages does, with its sign-in helper (web/_worker.js):
//
//   node tool/web_server.mjs [--port=8090] [--root=build/web] [--google=http://127.0.0.1:8099] [--https=FOLDER]
//                            [--openai=http://127.0.0.1:8097] [--slow=MILLISECONDS, for each file] [--little-room]
//
// --google is a stand-in for Google's sign-in (tool/fake_drive.dart). Without it, signing in says that it is not set up.
// --https is for Safari's engine, which keeps the sign-in cookie only then. FOLDER has key.pem and cert.pem. The stand-in Drive is
// then also reachable with https, on the port 10 higher: a secure page may not ask an insecure one.
import http from 'node:http';
import https from 'node:https';
import { existsSync, readFileSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const option = (name, fallback) =>
  process.argv.find((a) => a.startsWith(`--${name}=`))?.slice(name.length + 3) ?? fallback;
const root = path.resolve(option('root', fileURLToPath(new URL('../build/web', import.meta.url))));
const port = Number(option('port', '8090'));
const google = option('google');
const secure = option('https');
const slow = Number(option('slow', '0'));
// As on an iPad: no memory that may grow to more than 1 GB, if it is of the kind that threads can share.
const room = process.argv.includes('--little-room') ? `{ const M = WebAssembly.Memory; WebAssembly.Memory = function (w) {
  if (w.shared && w.maximum > 16384) throw new RangeError('Out of memory'); return new M(w); }; WebAssembly.Memory.prototype = M.prototype; }
` : '';
const openai = option('openai'); // a stand-in for OpenAI (tool/fake_openai.mjs), for the chat

const TYPES = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json',
  '.wasm': 'application/wasm', '.png': 'image/png', '.ttf': 'font/ttf', '.otf': 'font/otf', '.pdf': 'application/pdf',
};

async function asset(request) {
  let name = decodeURIComponent(new URL(request.url).pathname);
  // A page's address has no ".html" there.
  if (name.endsWith('.html')) {
    return new Response(null, { status: 308, headers: { Location: name.replace(/(index)?\.html$/, '') } });
  }
  if (name.endsWith('/')) name += 'index.html';
  for (const file of [path.join(root, name), path.join(root, `${name}.html`)]) {
    if (!file.startsWith(root + path.sep) || /^_(worker|routes|headers)/.test(path.basename(file))) continue;
    try {
      const body = await readFile(file);
      if (slow && !name.endsWith('sw.js')) await new Promise((done) => setTimeout(done, slow));
      return new Response(name.endsWith('/speech/hear.js') ? room + body : body, { headers: { 'Content-Type': TYPES[path.extname(file)] ?? 'application/octet-stream' } });
    } catch {
      // Try the next name.
    }
  }
  return new Response('Not found', { status: 404 });
}

// Versions before the sign-in helper had none.
const helper = path.join(root, '_worker.js');
const worker = existsSync(helper) ? (await import(pathToFileURL(helper).href)).default : { fetch: asset };
const env = {
  ASSETS: { fetch: asset },
  // Without the stand-in nothing may go to the real one from a test.
  OPENAI_BASE: openai ?? 'http://127.0.0.1:9',
  ...(google && { GOOGLE_BASE: google, GOOGLE_CLIENT_ID: 'stand-in', GOOGLE_CLIENT_SECRET: 'stand-in' }),
};

const serve = (at, answerTo) => {
  const handle = async (req, res) => {
    const parts = [];
    for await (const part of req) parts.push(part);
    const left = new AbortController();
    res.on('close', () => left.abort());
    try {
      const answer = await answerTo(
        new Request(`http${secure ? 's' : ''}://${req.headers.host}${req.url}`, {
          method: req.method,
          headers: Object.entries(req.headers).filter(([k]) => !['connection', 'host'].includes(k)),
          signal: left.signal,
          ...(parts.length && { body: Buffer.concat(parts) }),
        }),
      );
      const headers = Object.fromEntries(answer.headers);
      if (answer.headers.getSetCookie().length) headers['set-cookie'] = answer.headers.getSetCookie();
      delete headers['transfer-encoding'];
      res.writeHead(answer.status, headers);
      // As it comes: an answer of the chat appears word by word.
      if (answer.body) for await (const part of answer.body) res.write(part);
      res.end();
    } catch {
      res.destroy(); // the stand-in is not running
    }
  };
  const server = secure
    ? https.createServer({ key: readFileSync(`${secure}/key.pem`), cert: readFileSync(`${secure}/cert.pem`) }, handle)
    : http.createServer(handle);
  server.keepAliveTimeout = 120_000; // as a real website; Node's 5 seconds end just when the next question is on its way
  return new Promise((ready) => server.listen(at, '127.0.0.1', ready));
};

await serve(port, (request) => worker.fetch(request, env));
if (secure && google) {
  await serve(port + 10, async (r) => {
    const url = new URL(r.url);
    // The upload address it hands out must be the secure one too; it makes that from the name it was asked by.
    const answer = await fetch(`${google}${url.pathname}${url.search}`, {
      method: r.method, headers: r.headers, body: r.body && (await r.arrayBuffer()), redirect: 'manual',
    });
    const headers = new Headers(answer.headers);
    if (headers.has('location')) headers.set('location', headers.get('location').replace(google, url.origin));
    return new Response([204, 308].includes(answer.status) ? null : answer.body, { status: answer.status, headers });
  });
}
console.log(`Paperdesk on http${secure ? 's' : ''}://localhost:${port}`);
