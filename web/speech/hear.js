// Turns speech into text on this device, in a worker, so that the app does not wait for it. It gets sound, 16000 values a second, finds
// out when somebody speaks (Silero VAD), and writes down what was said (Moonshine, English). Nothing of it leaves the device.
//   in:  { sound: Float32Array } or { on: bool }
//   out: { got, of }, { ready }, { speaks: bool }, { text } or { error }
const RATE = 16000, STEP = 512, LAYERS = 8, HEADS = 8, WIDE = 52;
// In seconds: after so much quiet it begins to write, and after so much somebody has finished; the least and the most of speech, and how
// much is kept from before it.
const PAUSE = 0.4, QUIET = 1.1, LEAST = 0.25, MOST = 40, BEFORE = 0.3;
let ort, vad, encoder, decoder, words;

// ONNX Runtime asks for memory that may grow to 4 GB. An iPad keeps room for all of it at once, and says "Out of memory". It takes about 260 MB
// for a long question, so it gets as much room as there is, from 1 GB down.
WebAssembly.Memory = new Proxy(WebAssembly.Memory, {
  construct(Memory, [wanted]) {
    if (!wanted.shared) return new Memory(wanted);
    for (const pages of [16384, 12288, 8192, 6144]) {
      try { return new Memory({ ...wanted, maximum: Math.min(wanted.maximum, pages) }); } catch (e) { if (pages === 6144) throw e; }
    }
  },
});

const tensor = (type, data, dims) => new ort.Tensor(type, data, dims);

async function start() {
  const list = await (await fetch('model/files.json')).json();
  let got = 0, told = -1;
  const load = async (names) => {
    const all = [];
    for (const name of names) {
      const res = await fetch(`model/${name}`);
      if (!res.ok) throw new Error(`${name}: ${res.status}`);
      for (const reader = res.body.getReader(); ;) {
        const { done, value } = await reader.read();
        if (done) break;
        all.push(value);
        got += value.length;
        if (Math.floor(got / list.size * 100) !== told) postMessage({ got, of: list.size, part: told = Math.floor(got / list.size * 100) });
      }
    }
    return new Uint8Array(await new Blob(all).arrayBuffer());
  };
  ort = await import('./model/ort.wasm.min.mjs');
  ort.env.wasm.numThreads = 1;
  const make = async (names) => ort.InferenceSession.create(await load(names), { executionProviders: ['wasm'] });
  words = JSON.parse(new TextDecoder().decode(await load(list.words)));
  vad = await make(list.vad);
  encoder = await make(list.encoder);
  decoder = await make(list.decoder);
  forget();
  await write(new Float32Array(RATE), () => true); // the first time takes longer
  postMessage({ ready: true });
}

// What was said

/// Null if [wanted] says in between that there is more to come.
async function write(sound, wanted) {
  const { last_hidden_state: heard } = await encoder.run({ input_values: tensor('float32', sound, [1, sound.length]) });
  const past = {}, out = [], most = Math.ceil(sound.length / RATE * 6.5) + 2;
  for (let i = 0; i < LAYERS; i++) for (const side of ['decoder', 'encoder']) for (const what of ['key', 'value'])
    past[`past_key_values.${i}.${side}.${what}`] = tensor('float32', new Float32Array(0), [0, HEADS, 1, WIDE]);
  for (let next = 1; out.length < most;) {
    if (!await wanted()) return null;
    const r = await decoder.run({
      input_ids: tensor('int64', BigInt64Array.from([BigInt(next)]), [1, 1]),
      encoder_hidden_states: heard,
      use_cache_branch: tensor('bool', [out.length > 0], [1]),
      ...past,
    });
    const likely = r.logits.data;
    next = 0;
    for (let i = 1; i < likely.length; i++) if (likely[i] > likely[next]) next = i;
    if (next === 2) break;
    // Those of the encoder stay as they were after the first word.
    for (const key in r) if (key.startsWith('present.') && (out.length === 0 || key.includes('.decoder.')))
      past[key.replace('present', 'past_key_values')] = r[key];
    out.push(next);
  }
  return read(out);
}

function read(tokens) {
  const bytes = [], letters = new TextEncoder();
  for (const t of tokens) {
    const one = /^<0x([0-9A-F]{2})>$/.exec(words[t] ?? '');
    one ? bytes.push(parseInt(one[1], 16)) : bytes.push(...letters.encode((words[t] ?? '').replaceAll('\u2581', ' ')));
  }
  return new TextDecoder().decode(new Uint8Array(bytes)).trim();
}

// Who speaks when. All in steps of 32 ms.

const steps = (seconds) => Math.round(seconds * RATE / STEP);
let on = false, waiting = [], rest, context, state, kept, speaks, quiet, spoken, draft, finished = false;

function forget() {
  state = tensor('float32', new Float32Array(256), [2, 1, 128]);
  [rest, context, kept, speaks, quiet, spoken, draft] = [new Float32Array(0), new Float32Array(64), [], false, 0, 0, null];
  finished = false;
}

async function listen() {
  while (on && waiting.length) {
    const more = waiting.shift(), all = new Float32Array(rest.length + more.length);
    all.set(rest);
    all.set(more, rest.length);
    let at = 0;
    for (; at + STEP <= all.length; at += STEP) {
      const step = all.slice(at, at + STEP), input = new Float32Array(64 + STEP);
      input.set(context);
      input.set(step, 64);
      context = step.slice(STEP - 64);
      const r = await vad.run({ input: tensor('float32', input, [1, 64 + STEP]), state, sr: tensor('int64', BigInt64Array.from([BigInt(RATE)]), []) });
      if (!on) return;
      state = r.stateN;
      kept.push(step);
      if (r.output.data[0] > (speaks ? 0.35 : 0.5)) {
        if (!speaks) postMessage({ speaks: speaks = true });
        spoken++;
        quiet = 0;
      } else if (speaks) {
        quiet++;
      } else if (kept.length > steps(BEFORE)) {
        kept.shift();
      }
    }
    rest = all.slice(at);
  }
}

const turn = new MessageChannel();
let go;
turn.port1.onmessage = () => go();
const breathe = () => new Promise((done) => { go = done; turn.port2.postMessage(0); });
let wake;

async function work() {
  for (;;) {
    await listen();
    const full = finished || kept.length >= steps(MOST);
    if (on && speaks && (quiet >= steps(PAUSE) || full) && draft?.at !== spoken) {
      const at = spoken, sound = new Float32Array(kept.length * STEP);
      kept.forEach((k, i) => sound.set(k, i * STEP));
      const text = spoken < steps(LEAST) && !finished ? '' : await write(sound, async () => {
        await breathe();
        if (!full) await listen();
        return on && spoken === at;
      });
      if (on && text !== null && spoken === at) draft = { at, text };
    } else if (on && speaks && draft?.at === spoken && (quiet >= steps(QUIET) || full)) {
      const { text } = draft;
      forget();
      postMessage({ speaks: false });
      if (text) postMessage({ text });
    } else if (!waiting.length || !on) {
      waiting = [];
      finished = false;
      await new Promise((done) => wake = done);
    }
  }
}

onmessage = ({ data }) => {
  if ('on' in data && data.on !== on) {
    on = data.on;
    waiting = [];
    if (state) forget();
  }
  if (data.sound && on && !finished) waiting.push(data.sound);
  // The user does not wait for the pause: what was said so far becomes text at once, however short it is.
  if (data.done && on && !finished) {
    finished = true;
    if (spoken < steps(LEAST)) draft = null;
  }
  wake?.();
};

start().then(work).catch((e) => postMessage({ error: `${e.message ?? e}` }));
