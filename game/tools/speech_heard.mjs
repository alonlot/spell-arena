// Step 2 of tools/speech_test.gd: transcribe every cut_*.pcm in a folder with the server's speech-to-text.
// Run from the repository folder: node game/tools/speech_heard.mjs DIR [--hints]
// --hints gives Whisper the preset spell names, as a spell page does in the game.
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { transcribe } from '../../server/transcribe.js';

const dir = process.argv[2];
const presets = JSON.parse(readFileSync(new URL('../data/presets.json', import.meta.url))).presets;
const hints = process.argv.includes('--hints') ? Object.values(presets).map((s) => s.name) : [];
const out = {};
for (const f of readdirSync(dir).filter((f) => f.startsWith('cut_'))) {
  out[f] = await transcribe(readFileSync(`${dir}/${f}`), hints);
}
writeFileSync(`${dir}/heard.json`, JSON.stringify(out, null, 1));
console.log('transcribed', Object.keys(out).length, hints.length ? 'with hints' : 'without hints');
