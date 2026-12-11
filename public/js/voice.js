// Push-to-talk speech recognition using the browser Web Speech API.
// Hold the key: we listen. Release: we wait briefly for the final words, then deliver them.
export class Voice {
  constructor({ onInterim, onFinal, onError }) {
    this.onInterim = onInterim;
    this.onFinal = onFinal;
    this.onError = onError;
    const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
    this.SR = SR;
    this.supported = !!SR;
    this.active = false;   // key is held
    this.rec = null;
    this.finalText = '';
    this.interimText = '';
    this.committed = '';   // text from earlier sessions while key held (Chrome may end early)
    this.deliverTimer = null;
  }

  start() {
    if (!this.supported || this.active) return;
    this.active = true;
    this.finalText = '';
    this.interimText = '';
    this.committed = '';
    clearTimeout(this.deliverTimer);
    this.deliverTimer = null;
    this.spawn();
  }

  spawn() {
    const rec = new this.SR();
    rec.lang = navigator.language || 'en-US';
    rec.continuous = true;
    rec.interimResults = true;
    rec.maxAlternatives = 1;
    rec.onresult = (ev) => {
      let fin = '', interim = '';
      for (let i = 0; i < ev.results.length; i++) {
        const r = ev.results[i];
        if (r.isFinal) fin += r[0].transcript; else interim += r[0].transcript;
      }
      this.finalText = fin;
      this.interimText = interim;
      this.onInterim?.(this.text());
    };
    rec.onerror = (ev) => {
      if (ev.error === 'no-speech' || ev.error === 'aborted') return;
      this.onError?.(ev.error === 'not-allowed' ? 'Microphone permission denied' : `Speech error: ${ev.error}`);
    };
    rec.onend = () => {
      if (rec !== this.rec) return;
      this.committed = this.text();
      this.finalText = ''; this.interimText = '';
      if (this.active) {
        // Chrome stopped by itself while the key is still held: keep listening.
        try { this.spawn(); } catch { /* ignore */ }
      } else this.deliver();
    };
    this.rec = rec;
    try { rec.start(); } catch (e) { this.onError?.(e.message); }
  }

  text() {
    return [this.committed, this.finalText, this.interimText].filter(Boolean).join(' ').replace(/\s+/g, ' ').trim();
  }

  stop() {
    if (!this.active) return;
    this.active = false;
    try { this.rec?.stop(); } catch { /* ignore */ }
    // Safety net: if onend never fires, deliver what we heard.
    this.deliverTimer = setTimeout(() => this.deliver(), 1500);
  }

  deliver() {
    if (this.deliverTimer === 'done') return;
    clearTimeout(this.deliverTimer);
    this.deliverTimer = 'done';
    const t = this.text();
    this.rec = null;
    this.onFinal?.(t);
  }
}
