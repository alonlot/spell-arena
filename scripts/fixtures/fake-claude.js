#!/usr/bin/env node
// A stand-in for `claude -p --output-format json` in the tests. FAKE_CLAUDE_MODE picks the answer:
// ok | prose (JSON inside text) | badjson_once (bad JSON, then good; state in FAKE_CLAUDE_STATE) |
// badjson | error (is_error) | crash (exit 1) | slow (never answers in time)
import fs from 'node:fs';

const mode = process.env.FAKE_CLAUDE_MODE || 'ok';
let input = '';
process.stdin.on('data', (d) => { input += d; });
process.stdin.on('end', () => {
  const spell = { name: 'Pila Ignis', meaning: 'Ball of Fire', element: 'fire', colors: ['#ff6020', '#ffd060'],
    manaCost: 20, cooldown: 1.5, effects: [{ type: 'projectile', speed: 40, damage: 12 }] };
  const reply = (text) => process.stdout.write(JSON.stringify({ type: 'result', is_error: false, result: text, total_cost_usd: 0.001 }));
  if (/Reply with exactly the word/.test(input)) { reply('ready'); return; }
  if (mode === 'ok') reply(JSON.stringify(spell));
  else if (mode === 'prose') reply('Here:\n```json\n' + JSON.stringify(spell) + '\n```');
  else if (mode === 'badjson') reply('{ not json');
  else if (mode === 'badjson_once') {
    const f = process.env.FAKE_CLAUDE_STATE;
    if (f && !fs.existsSync(f)) { fs.writeFileSync(f, '1'); reply('{ not: json'); } else reply(JSON.stringify(spell));
  } else if (mode === 'error') process.stdout.write(JSON.stringify({ type: 'result', is_error: true, result: 'Not logged in' }));
  else if (mode === 'crash') { process.stderr.write('boom'); process.exit(1); }
  else if (mode === 'slow') setTimeout(() => reply(JSON.stringify(spell)), 60000);
});
