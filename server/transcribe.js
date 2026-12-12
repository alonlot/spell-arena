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
      // the game keeps the model in its user folder (MODEL_CACHE_DIR), not next to the program
      if (process.env.MODEL_CACHE_DIR) tf.env.cacheDir = process.env.MODEL_CACHE_DIR;
      const t0 = Date.now();
      const files = {};
      const progress_callback = (p) => {
        if (p && p.file && typeof p.total === 'number' && p.total > 0) {
          files[p.file] = [Number(p.loaded) || 0, p.total];
          let a = 0; let b = 0;
          for (const [l, t] of Object.values(files)) { a += l; b += t; }
          progress = { loaded: a, total: b };
        }
      };
      pipe = await tf.pipeline('automatic-speech-recognition', MODEL, { dtype: 'q8', progress_callback });
      progress = null;
      console.log(`  Speech-to-text ready: ${MODEL} (${Date.now() - t0} ms)`);
      return pipe;
    })().catch((e) => { loading = null; throw e; });
  }
  return loading;
}

/** "ready", "loading", "off" (not installed or failed to load) or "idle" (not loaded yet). */
export function speechReady() {
  if (pipe) return 'ready';
  if (loading) return 'loading';
  return failed ? 'off' : 'idle';
}

let failed = false;
let progress = null;   // {loaded, total} bytes while the model downloads

/** Download progress of the speech model: {loaded, total} bytes, or null. */
export function speechProgress() {
  return progress;
}

export function warmup() {
  load().catch((e) => { failed = true; console.log(`  Speech-to-text not available: ${e.message}`); });
}

const MAX_PROMPT_TOKENS = 180;   // Whisper takes at most 223 prompt tokens

// Whisper with a prompt: the spell names come before the audio as "earlier text", so Latin names are
// written as those names and not as English look-alikes ("Alae Phoenicis", not "our life finishes").
// Measured on generated speech: names right 43 of 44 (33 of 44 without), and plain talk still came out
// word for word (no names made up).
async function withHints(p, audio, hints) {
  const tok = p.tokenizer;
  const prompt = [];
  for (const h of hints) {
    const ids = tok.encode(' ' + h + ',', { add_special_tokens: false });
    if (prompt.length + ids.length > MAX_PROMPT_TOKENS) break;
    prompt.push(...ids);
  }
  const id = (t) => tok.convert_tokens_to_ids(t);
  const lang = MODEL.endsWith('.en') ? [] : [id('<|en|>'), id('<|transcribe|>')];
  const init = [id('<|startofprev|>'), ...prompt, id('<|startoftranscript|>'), ...lang, id('<|notimestamps|>')];
  const { input_features } = await p.processor(audio);
  const out = await p.model.generate({ inputs: input_features, decoder_input_ids: [init], max_new_tokens: 48 });
  const seq = (out.tolist ? out.tolist()[0] : out[0]).map(Number);
  return tok.decode(seq.slice(init.length), { skip_special_tokens: true });
}

/**
 * buf: 16 kHz mono s16 PCM. hints: optional words the speaker is likely to say (spell names);
 * used only for clips under 30 s.
 */
export async function transcribe(buf, hints = []) {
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
  let text = null;
  if (hints.length && n < 16000 * 29) {
    try { text = await withHints(p, audio, hints); } catch (e) { console.warn(`  hinted speech-to-text failed: ${e.message}`); }
  }
  if (text === null) {
    const opts = MODEL.endsWith('.en') ? { chunk_length_s: 30 } : { language: 'en', task: 'transcribe', chunk_length_s: 30 };
    text = (await p(audio, opts)).text;
  }
  return String(text || '')
    .replace(/\[[^\]]*\]|\([^)]*\)/g, ' ')          // [BLANK_AUDIO], (wind blowing)
    .replace(/^\s*(and|in|an|en)[ -]chant/i, 'enchant')  // a common mishearing of "enchant"
    .replace(/\s+/g, ' ')
    .trim();
}
