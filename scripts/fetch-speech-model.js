// Downloads the speech-to-text model into the transformers.js cache (the Docker build runs this,
// so a new server does not download it at the first spoken word). Env WHISPER_MODEL picks the model.
import { warmup, speechReady } from '../server/transcribe.js';

warmup();
const t0 = Date.now();
while (speechReady() === 'loading' || speechReady() === 'idle') {
  await new Promise((r) => setTimeout(r, 250));
  if (Date.now() - t0 > 15 * 60 * 1000) break;
}
if (speechReady() !== 'ready') {
  console.error('speech model download failed');
  process.exit(1);
}
console.log('speech model ready');
