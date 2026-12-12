// Local speech-to-text for the Godot client: Whisper through transformers.js (ONNX, CPU).
// The model downloads once from huggingface.co into the transformers.js cache (~80 MB for base.en).
// Input: raw 16 kHz mono signed 16-bit little-endian PCM. Output: text.

const MODEL = process.env.WHISPER_MODEL || 'Xenova/whisper-base.en';
let pipe = null;
let loading = null;

async function load() {
  if (pipe) return pipe;
  if (!loading) {
    loading = (async () => {
      let tf;
      try {
        tf = await import('@huggingface/transformers');
      } catch {
        throw new Error('speech-to-text is not installed: run "npm install" in the spell-arena folder');
      }
      const t0 = Date.now();
      pipe = await tf.pipeline('automatic-speech-recognition', MODEL, { dtype: 'q8' });
      console.log(`  Speech-to-text ready: ${MODEL} (${Date.now() - t0} ms)`);
      return pipe;
    })().catch((e) => { loading = null; throw e; });
  }
  return loading;
}

export function warmup() {
  load().catch((e) => console.log(`  Speech-to-text not available: ${e.message}`));
}

export async function transcribe(buf) {
  const n = Math.floor(buf.length / 2);
  if (n < 1600) return '';
  const audio = new Float32Array(n);
  let peak = 0;
  for (let i = 0; i < n; i++) {
    const v = buf.readInt16LE(i * 2) / 32768;
    audio[i] = v;
    peak = Math.max(peak, Math.abs(v));
  }
  if (peak < 0.01) return '';
  // normalize quiet microphones
  if (peak < 0.5) for (let i = 0; i < n; i++) audio[i] *= 0.5 / peak;
  const p = await load();
  const opts = MODEL.endsWith('.en') ? { chunk_length_s: 30 } : { language: 'en', task: 'transcribe', chunk_length_s: 30 };
  const out = await p(audio, opts);
  return String(out.text || '')
    .replace(/\[[^\]]*\]|\([^)]*\)/g, ' ')          // [BLANK_AUDIO], (wind blowing)
    .replace(/^\s*(and|in|an|en)[ -]chant/i, 'enchant')  // a common mishearing of "enchant"
    .replace(/\s+/g, ' ')
    .trim();
}
