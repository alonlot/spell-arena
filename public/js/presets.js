import { normalizeSpell } from './spell-schema.js';

// Enemy wizard spell kits. Same JSON format Claude produces (Latin names like the forged spells; ids stay English).
const RAW = {
  emberBolt: { name: 'Telum Ignis', incantation: 'ember bolt', element: 'fire', effects: [
    { type: 'projectile', speed: 30, size: 0.4, damage: 9, status: { type: 'burn', duration: 1.5, strength: 0.3 },
      onHit: [{ type: 'explosion', radius: 2, damage: 4, knockback: 5 }] }] },
  frostShards: { name: 'Fragmenta Gelu', incantation: 'frost shards', element: 'ice', effects: [
    { type: 'projectile', count: 3, spread: 14, speed: 38, size: 0.22, damage: 5, shape: 'shard', status: { type: 'slow', duration: 1.5, strength: 0.5 } }] },
  arcMissiles: { name: 'Sagittae Arcanae', incantation: 'arcane missiles', element: 'arcane', effects: [
    { type: 'projectile', repeat: 3, interval: 0.18, speed: 26, size: 0.25, damage: 4, homing: 0.55, path: 'wave', shape: 'star' }] },
  zap: { name: 'Ictus Fulminis', incantation: 'zap', element: 'lightning', effects: [
    { type: 'chain', jumps: 2, range: 8, damage: 9, status: { type: 'stun', duration: 0.3, strength: 0.4 } }] },
  boulder: { name: 'Saxum Volans', incantation: 'boulder toss', element: 'earth', effects: [
    { type: 'projectile', speed: 24, size: 0.9, damage: 14, gravity: 0.8, shape: 'cube', knockback: 14, bounces: 1 }] },
  meteor: { name: 'Casus Stellae', incantation: 'meteor', element: 'fire', effects: [
    { type: 'rain', count: 5, radius: 3.5, duration: 1.2, damage: 6, size: 0.7, speed: 32, shape: 'orb',
      onHit: [{ type: 'explosion', radius: 2.2, damage: 5, knockback: 6, status: { type: 'burn', duration: 1.5, strength: 0.3 } }] }] },
  stoneWall: { name: 'Murus Lapideus', incantation: 'stone wall', element: 'earth', effects: [
    { type: 'wall', at: 'self', length: 6, height: 2.6, thickness: 0.8, duration: 5, hp: 60 }] },
  ward: { name: 'Scutum Lucis', incantation: 'ward', element: 'holy', effects: [
    { type: 'shield', amount: 25, duration: 5 }, { type: 'heal', amount: 10, duration: 2 }] },
  blinkAway: { name: 'Saltus Arcanus', incantation: 'blink', element: 'arcane', effects: [
    { type: 'blink', distance: 9, direction: 'random' }] },
  voidOrb: { name: 'Orbis Vacui', incantation: 'void orb', element: 'void', effects: [
    { type: 'projectile', speed: 14, size: 0.8, damage: 6, lifetime: 2.2,
      onHit: [{ type: 'zone', radius: 4, duration: 2, dps: 6, pull: 18 }],
      onExpire: [{ type: 'zone', radius: 4, duration: 2, dps: 6, pull: 18 }] }] },
  toxicCloud: { name: 'Nubes Venenata', incantation: 'toxic cloud', element: 'nature', effects: [
    { type: 'projectile', speed: 20, size: 0.5, damage: 3, gravity: 0.6, shape: 'orb',
      onHit: [{ type: 'zone', radius: 3.5, duration: 4, dps: 4, status: { type: 'poison', duration: 2, strength: 0.4 } }] }] },
  sunLance: { name: 'Lancea Solis', incantation: 'sun lance', element: 'holy', effects: [
    { type: 'beam', duration: 1.2, range: 35, width: 0.2, dps: 14 }] },
  bubble: { name: 'Bulla Captiva', incantation: 'bubble trap', element: 'water', effects: [
    { type: 'projectile', speed: 16, size: 0.6, damage: 3, homing: 0.3, status: { type: 'levitate', duration: 1.5, strength: 0.6 } }] },
  stormCrown: { name: 'Corona Tempestatis', incantation: 'storm crown', element: 'lightning', effects: [
    { type: 'summon', kind: 'turret', at: 'self', count: 1, duration: 6, interval: 1.4,
      fire: [{ type: 'chain', jumps: 1, range: 6, damage: 6 }] }] },
  // the newer kinds (not in enemy kits; the spell book and the tests use them)
  holyDome: { name: 'Tholus Sanctus', incantation: 'holy dome', element: 'holy', effects: [
    { type: 'barrier', shape: 'dome', at: 'self', radius: 4, duration: 8, hp: 160, blocks: 'enemy' }] },
  mendingCircle: { name: 'Circulus Medicus', incantation: 'mending circle', element: 'nature', effects: [
    { type: 'support', kind: 'aura', target: 'allies', radius: 7, amount: 10, duration: 8, stat: 'regen' }] },
  boneCall: { name: 'Ossa Surgite', incantation: 'raise the dead', element: 'shadow', effects: [
    { type: 'summon', kind: 'creature', creature: 'skeleton', count: 3, duration: 15, level: 1 }] },
  falseSelf: { name: 'Imago Fallax', incantation: 'false self', element: 'arcane', effects: [
    { type: 'illusion', kind: 'decoy', count: 2, duration: 8 }, { type: 'illusion', kind: 'invisible', duration: 4 }] },
  phoenixWings: { name: 'Alae Phoenicis', incantation: 'phoenix wings', element: 'fire', effects: [
    { type: 'morph', parts: ['wings', 'scorpion_tail'], duration: 20 }] },
};

export const PRESETS = Object.fromEntries(Object.entries(RAW).map(([k, v]) => [k, normalizeSpell(v, v.incantation)]));

// Kits get nastier with each tier.
export const KITS = [
  [['emberBolt', 'frostShards'], ['arcMissiles', 'zap'], ['boulder', 'emberBolt'], ['frostShards', 'bubble']],
  [['emberBolt', 'meteor', 'ward'], ['zap', 'stoneWall', 'frostShards'], ['arcMissiles', 'toxicCloud', 'blinkAway'], ['boulder', 'sunLance', 'ward']],
  [['meteor', 'voidOrb', 'ward', 'emberBolt'], ['stormCrown', 'zap', 'blinkAway', 'frostShards'], ['sunLance', 'toxicCloud', 'stoneWall', 'arcMissiles'], ['voidOrb', 'bubble', 'boulder', 'ward']],
];

export const DEFENSIVE = new Set(['ward', 'stoneWall', 'blinkAway']);

const SYL1 = ['Grim', 'Mor', 'Zal', 'Fen', 'Quib', 'Bal', 'Thra', 'Nim', 'Ozz', 'Vor', 'Dun', 'Pel', 'Ash', 'Wick', 'Gor'];
const SYL2 = ['ble', 'zar', 'dred', 'wick', 'nus', 'gar', 'thos', 'mir', 'bottom', 'wort', 'fizz', 'rick', 'dor', 'kin'];
const TITLES = ['the Grey', 'the Unwashed', 'of the Bog', 'the Loud', 'the Damp', 'Half-Beard', 'the Mildly Cursed', 'Spellsnort', 'the Tall', 'of Many Socks'];
export function wizardName() {
  const r = (a) => a[Math.floor(Math.random() * a.length)];
  return `${r(SYL1)}${r(SYL2)} ${r(TITLES)}`;
}

const KN = ['Aldric', 'Bertram', 'Cedric', 'Gawain', 'Osric', 'Roderick', 'Tristan', 'Wulfric', 'Edmund', 'Godfrey', 'Leofric', 'Percival'];
const KT = ['the Rusty', 'of Greywatch', 'the Bold', 'Ironshins', 'the Late', 'of the Mud', 'the Squeaky', 'Dragonsnack', 'the Stern', 'Oathbreaker'];
export function knightName() {
  const r = (a) => a[Math.floor(Math.random() * a.length)];
  return `Sir ${r(KN)} ${r(KT)}`;
}
