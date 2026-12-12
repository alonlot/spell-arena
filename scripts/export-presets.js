// Writes the enemy spell kits as JSON for the Godot game (game/data/presets.json).
// "defensive" lists spell names (the game's enemies match their kit spells by name).
// Run: node scripts/export-presets.js
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { PRESETS, KITS, DEFENSIVE } from '../public/js/presets.js';
import { ELEMENT_COLORS, ENCHANT_COST } from '../public/js/spell-schema.js';

const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const out = path.join(ROOT, 'game', 'data', 'presets.json');
fs.mkdirSync(path.dirname(out), { recursive: true });
fs.writeFileSync(out, JSON.stringify({ presets: PRESETS, kits: KITS, defensive: [...DEFENSIVE].map((id) => PRESETS[id].name), elementColors: ELEMENT_COLORS, enchantCost: ENCHANT_COST }, null, 1));
console.log('wrote', path.relative(ROOT, out), Object.keys(PRESETS).length, 'presets');
