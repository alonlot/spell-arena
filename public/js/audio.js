// Procedural WebAudio sound effects (no asset files) with simple 3D panning.
export class Audio {
  constructor() {
    this.ctx = null;
    this.master = null;
    this.listener = { pos: { x: 0, y: 0, z: 0 }, right: { x: 1, z: 0 } };
    this.tts = true;
    this.voices = [];
  }

  init() {
    if (this.ctx) { this.ctx.resume(); return; }
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    this.ctx = new AC();
    this.master = this.ctx.createGain();
    this.master.gain.value = 0.7;
    const comp = this.ctx.createDynamicsCompressor();
    this.master.connect(comp).connect(this.ctx.destination);
    // noise buffer
    const len = this.ctx.sampleRate * 2;
    this.noise = this.ctx.createBuffer(1, len, this.ctx.sampleRate);
    const d = this.noise.getChannelData(0);
    for (let i = 0; i < len; i++) d[i] = Math.random() * 2 - 1;
    // ambient wind
    const src = this.ctx.createBufferSource();
    src.buffer = this.noise; src.loop = true;
    const f = this.ctx.createBiquadFilter(); f.type = 'lowpass'; f.frequency.value = 400;
    const g = this.ctx.createGain(); g.gain.value = 0.05;
    src.connect(f).connect(g).connect(this.master);
    src.start();
    if (window.speechSynthesis) {
      const load = () => { this.voices = speechSynthesis.getVoices().filter((v) => v.lang.startsWith('en')); };
      load();
      speechSynthesis.onvoiceschanged = load;
    }
  }

  setListener(pos, yaw) {
    this.listener.pos = pos;
    this.listener.right = { x: Math.cos(yaw), z: -Math.sin(yaw) };
  }

  // returns output node with distance attenuation + pan for a world position
  out(pos, vol = 1) {
    const ctx = this.ctx;
    const g = ctx.createGain();
    let gain = vol;
    let pan = 0;
    if (pos) {
      const dx = pos.x - this.listener.pos.x, dy = pos.y - this.listener.pos.y, dz = pos.z - this.listener.pos.z;
      const dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
      gain = vol / (1 + dist * 0.08);
      pan = dist > 0.5 ? Math.max(-1, Math.min(1, (dx * this.listener.right.x + dz * this.listener.right.z) / dist)) : 0;
    }
    g.gain.value = gain;
    if (ctx.createStereoPanner) {
      const p = ctx.createStereoPanner();
      p.pan.value = pan * 0.8;
      g.connect(p).connect(this.master);
    } else g.connect(this.master);
    return g;
  }

  noiseBurst(pos, { dur = 0.4, vol = 0.5, f0 = 2000, f1 = 300, q = 1, type = 'lowpass', attack = 0.005 } = {}) {
    if (!this.ctx) return;
    const t = this.ctx.currentTime;
    const src = this.ctx.createBufferSource();
    src.buffer = this.noise;
    src.playbackRate.value = 0.8 + Math.random() * 0.4;
    const f = this.ctx.createBiquadFilter();
    f.type = type; f.Q.value = q;
    f.frequency.setValueAtTime(f0, t);
    f.frequency.exponentialRampToValueAtTime(Math.max(20, f1), t + dur);
    const g = this.ctx.createGain();
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(vol, t + attack);
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    src.connect(f).connect(g).connect(this.out(pos));
    src.start(t, Math.random());
    src.stop(t + dur + 0.05);
  }

  tone(pos, { type = 'sine', f0 = 440, f1 = 440, dur = 0.3, vol = 0.3, attack = 0.01 } = {}) {
    if (!this.ctx) return;
    const t = this.ctx.currentTime;
    const o = this.ctx.createOscillator();
    o.type = type;
    o.frequency.setValueAtTime(f0, t);
    o.frequency.exponentialRampToValueAtTime(Math.max(20, f1), t + dur);
    const g = this.ctx.createGain();
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(vol, t + attack);
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    o.connect(g).connect(this.out(pos));
    o.start(t);
    o.stop(t + dur + 0.05);
  }

  cast(pos, element) {
    const hi = { ice: 3000, lightning: 5000, holy: 3500, fire: 1500, earth: 700, void: 500, shadow: 600 }[element] || 2200;
    this.noiseBurst(pos, { dur: 0.35, vol: 0.35, f0: hi, f1: hi * 0.3, type: 'bandpass', q: 2, attack: 0.03 });
    this.tone(pos, { type: 'triangle', f0: hi / 4, f1: hi / 8, dur: 0.25, vol: 0.12 });
  }
  explosion(pos, radius = 4) {
    const s = Math.min(1.5, 0.5 + radius / 8);
    this.noiseBurst(pos, { dur: 0.5 + s * 0.5, vol: 0.8 * s, f0: 1800, f1: 60 });
    this.tone(pos, { type: 'sine', f0: 120, f1: 35, dur: 0.6, vol: 0.6 * s });
  }
  zap(pos) {
    this.tone(pos, { type: 'sawtooth', f0: 1800 + Math.random() * 800, f1: 200, dur: 0.18, vol: 0.18 });
    this.noiseBurst(pos, { dur: 0.15, vol: 0.3, f0: 6000, f1: 2000, type: 'highpass' });
  }
  hit(pos) { this.tone(pos, { type: 'square', f0: 220, f1: 90, dur: 0.12, vol: 0.18 }); }
  chime(pos) {
    [660, 880, 1320].forEach((f, i) => setTimeout(() => this.tone(pos, { f0: f, f1: f * 1.01, dur: 0.6, vol: 0.12 }), i * 70));
  }
  freeze(pos) { this.noiseBurst(pos, { dur: 0.4, vol: 0.3, f0: 8000, f1: 3000, type: 'highpass' }); this.tone(pos, { f0: 2400, f1: 1800, dur: 0.4, vol: 0.08 }); }
  rumble(pos) { this.noiseBurst(pos, { dur: 0.8, vol: 0.5, f0: 300, f1: 60, attack: 0.1 }); }
  whoosh(pos) { this.noiseBurst(pos, { dur: 0.3, vol: 0.25, f0: 600, f1: 3000, type: 'bandpass', q: 3, attack: 0.05 }); }
  fizzle(pos) { this.noiseBurst(pos, { dur: 0.6, vol: 0.25, f0: 4000, f1: 200, type: 'bandpass', q: 4 }); }
  blip(up = true) { this.tone(null, { type: 'sine', f0: up ? 600 : 900, f1: up ? 900 : 500, dur: 0.09, vol: 0.12 }); }
  hurt() { this.tone(null, { type: 'sawtooth', f0: 160, f1: 70, dur: 0.2, vol: 0.2 }); }
  forged() { [523, 659, 784, 1046].forEach((f, i) => setTimeout(() => this.tone(null, { type: 'triangle', f0: f, f1: f, dur: 0.35, vol: 0.12 }), i * 60)); }

  // channel hum while waiting for Claude
  swing(style, pos = null) {
    const heavy = style === 'chop';
    if (style === 'bow') {
      this.tone(pos, { type: 'triangle', f0: 180, f1: 90, dur: 0.12, vol: 0.25 });
      this.noiseBurst(pos, { dur: 0.15, vol: 0.2, f0: 3000, f1: 1200, type: 'bandpass', q: 2 });
      return;
    }
    this.noiseBurst(pos, { dur: heavy ? 0.3 : 0.2, vol: 0.28, f0: heavy ? 900 : 2200, f1: heavy ? 300 : 700, type: 'bandpass', q: 1.5, attack: 0.04 });
  }

  clang(pos, heavy = false) {
    this.tone(pos, { type: 'square', f0: heavy ? 160 : 620, f1: heavy ? 90 : 380, dur: 0.18, vol: 0.12 });
    this.tone(pos, { type: 'triangle', f0: heavy ? 240 : 1450, f1: heavy ? 120 : 1200, dur: 0.35, vol: 0.12 });
    this.noiseBurst(pos, { dur: 0.15, vol: 0.4, f0: 4000, f1: 800 });
  }

  thud(pos) {
    this.noiseBurst(pos, { dur: 0.18, vol: 0.35, f0: 600, f1: 80 });
  }

  pickup() {
    this.tone(null, { type: 'triangle', f0: 520, f1: 780, dur: 0.18, vol: 0.18 });
    this.noiseBurst(null, { dur: 0.12, vol: 0.15, f0: 2500, f1: 1500, type: 'highpass' });
  }

  pageTurn() {
    this.noiseBurst(null, { dur: 0.22, vol: 0.18, f0: 5000, f1: 1800, type: 'highpass', attack: 0.03 });
  }

  enchant(pos) {
    [440, 660, 880, 1320].forEach((f, i) => setTimeout(() => this.tone(pos, { type: 'sine', f0: f, f1: f * 1.01, dur: 0.6, vol: 0.12 }), i * 70));
  }

  startHum() {
    if (!this.ctx || this.hum) return;
    const o = this.ctx.createOscillator(); o.type = 'sawtooth'; o.frequency.value = 110;
    const o2 = this.ctx.createOscillator(); o2.type = 'sine'; o2.frequency.value = 165;
    const lfo = this.ctx.createOscillator(); lfo.frequency.value = 5;
    const lg = this.ctx.createGain(); lg.gain.value = 12;
    lfo.connect(lg).connect(o.frequency);
    const f = this.ctx.createBiquadFilter(); f.type = 'lowpass'; f.frequency.value = 700;
    const g = this.ctx.createGain(); g.gain.value = 0.0001;
    g.gain.exponentialRampToValueAtTime(0.06, this.ctx.currentTime + 0.4);
    o.connect(f); o2.connect(f); f.connect(g).connect(this.master);
    o.start(); o2.start(); lfo.start();
    this.hum = { o, o2, lfo, g };
  }
  stopHum() {
    if (!this.hum) return;
    const { o, o2, lfo, g } = this.hum;
    const t = this.ctx.currentTime;
    g.gain.cancelScheduledValues(t);
    g.gain.setValueAtTime(g.gain.value, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.2);
    [o, o2, lfo].forEach((x) => x.stop(t + 0.25));
    this.hum = null;
  }

  shout(text, pitch = 1) {
    if (!this.tts || !window.speechSynthesis || this.mute) return;
    if (speechSynthesis.speaking) return;
    const u = new SpeechSynthesisUtterance(text);
    u.pitch = pitch; u.rate = 1.15; u.volume = 0.6;
    if (this.voices.length) u.voice = this.voices[Math.floor(Math.random() * this.voices.length)];
    speechSynthesis.speak(u);
  }
  silence() { if (window.speechSynthesis) speechSynthesis.cancel(); }
}
