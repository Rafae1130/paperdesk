// The sound of the microphone as 16000 values a second, whatever the device records, and how loud it is.
const OUT = 16000, REACH = 24;

class Mic extends AudioWorkletProcessor {
  constructor() {
    super();
    this.step = sampleRate / OUT;
    this.kept = new Float32Array(0);
    this.at = REACH; // of the next value, in what is kept
    this.out = new Float32Array(1600);
    this.n = 0;
    this.turn = 0;
    this.port.onmessage = ({ data }) => {
      // Leave no part of the answer in the next question.
      this.turn = data;
      this.kept = new Float32Array(0);
      this.at = REACH;
      this.n = 0;
    };
    // What is higher than the new rate can carry would come back as another tone: a low-pass, as a windowed sinc.
    const cut = Math.min(1, OUT / sampleRate) * 0.92;
    this.weight = (d) => Math.abs(d) >= REACH ? 0
      : cut * (d === 0 ? 1 : Math.sin(Math.PI * cut * d) / (Math.PI * cut * d)) * (0.5 + 0.5 * Math.cos(Math.PI * d / REACH));
  }

  process([input]) {
    const sound = input[0];
    if (!this.turn || !sound) return true;
    const all = new Float32Array(this.kept.length + sound.length);
    all.set(this.kept);
    all.set(sound, this.kept.length);
    for (; this.at + REACH < all.length; this.at += this.step) {
      let sum = 0;
      for (let i = Math.ceil(this.at - REACH); i <= this.at + REACH; i++) sum += all[i] * this.weight(i - this.at);
      this.out[this.n++] = sum;
      if (this.n === this.out.length) {
        const loud = Math.sqrt(this.out.reduce((s, v) => s + v * v, 0) / this.n);
        this.port.postMessage({ sound: this.out, loud, turn: this.turn }, [this.out.buffer]);
        this.out = new Float32Array(1600);
        this.n = 0;
      }
    }
    const from = Math.max(0, Math.floor(this.at) - REACH);
    this.kept = all.slice(from);
    this.at -= from;
    return true;
  }
}
registerProcessor('mic', Mic);
