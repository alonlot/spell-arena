// Offline fallback: builds a spell from keywords when `claude -p` is not available.
// It is intentionally simple. The real magic is the Claude forge.

const RULES = [
  { k: ['fire', 'flame', 'burn', 'inferno', 'blaze', 'ember', 'lava', 'magma'], element: 'fire',
    fx: () => ({ type: 'projectile', speed: 36, size: 0.5, damage: 14, status: { type: 'burn', duration: 2 },
      onHit: [{ type: 'explosion', radius: 3.5, damage: 12, knockback: 8 }] }) },
  { k: ['ice', 'frost', 'freeze', 'snow', 'cold', 'glacier', 'blizzard'], element: 'ice',
    fx: () => ({ type: 'projectile', count: 3, spread: 12, speed: 45, size: 0.3, damage: 9, shape: 'shard',
      status: { type: 'freeze', duration: 1 } }) },
  { k: ['lightning', 'thunder', 'shock', 'zap', 'storm', 'electric', 'bolt'], element: 'lightning',
    fx: () => ({ type: 'chain', jumps: 4, range: 12, damage: 16, status: { type: 'stun', duration: 0.5 } }) },
  { k: ['heal', 'cure', 'mend', 'restore', 'life'], element: 'holy',
    fx: () => ({ type: 'heal', amount: 30, duration: 2 }) },
  { k: ['shield', 'protect', 'barrier', 'ward', 'armor'], element: 'arcane',
    fx: () => ({ type: 'shield', amount: 35, duration: 6 }) },
  { k: ['wall', 'castle', 'fort', 'rock', 'stone', 'earth'], element: 'earth',
    fx: () => ({ type: 'wall', length: 8, height: 3.5, duration: 7 }) },
  { k: ['teleport', 'blink', 'jump', 'dash', 'escape'], element: 'arcane',
    fx: () => ({ type: 'blink', distance: 12, direction: 'aim' }) },
  { k: ['meteor', 'rain', 'hail', 'sky', 'comet'], element: 'fire',
    fx: () => ({ type: 'rain', count: 10, radius: 5, damage: 8, size: 0.6, onHit: [{ type: 'explosion', radius: 2, damage: 6 }] }) },
  { k: ['black hole', 'vortex', 'gravity', 'void', 'pull'], element: 'void',
    fx: () => ({ type: 'zone', radius: 6, duration: 3, dps: 10, pull: 25 }) },
  { k: ['poison', 'toxic', 'acid', 'venom', 'plague'], element: 'nature',
    fx: () => ({ type: 'zone', radius: 4, duration: 5, dps: 6, status: { type: 'poison', duration: 3 } }) },
  { k: ['beam', 'laser', 'ray'], element: 'arcane',
    fx: () => ({ type: 'beam', duration: 1.5, dps: 35, width: 0.3 }) },
  { k: ['wind', 'gust', 'push', 'tornado'], element: 'wind',
    fx: () => ({ type: 'explosion', at: 'self', radius: 7, damage: 4, knockback: 35 }) },
];

// Latin names like the forged spells: a noun for what the spell does + the element in the genitive
// ("Pila Ignis" = ball of fire). The holy keyword rule uses light (Lucis).
const ELEMENT_GENITIVE = {
  fire: 'Ignis', ice: 'Glaciei', lightning: 'Fulguris', arcane: 'Arcani', nature: 'Naturae', shadow: 'Umbrae',
  holy: 'Lucis', water: 'Aquae', earth: 'Terrae', wind: 'Venti', void: 'Vacui', blood: 'Sanguinis', chaos: 'Chai',
};
const EFFECT_NOUN = {
  projectile: 'Pila', beam: 'Radius', explosion: 'Ictus', zone: 'Circulus', chain: 'Catena', rain: 'Imber',
  wall: 'Murus', summon: 'Custos', heal: 'Medela', shield: 'Scutum', blink: 'Saltus', buff: 'Vigor', light: 'Lumen',
};

export function latinName(element, effect) {
  let noun = EFFECT_NOUN[effect && effect.type] || 'Pila';
  if (effect && effect.type === 'projectile' && ['shard', 'spear', 'bolt'].includes(effect.shape)) noun = 'Hasta';
  if (effect && effect.type === 'projectile' && (effect.count || 1) > 1) noun = 'Sagittae';
  return `${noun} ${ELEMENT_GENITIVE[element] || 'Arcani'}`;
}

export function fallbackSpell(incantation) {
  const text = incantation.toLowerCase();
  const hits = RULES.filter((r) => r.k.some((k) => text.includes(k)));
  const chosen = hits.length ? hits.slice(0, 3) : [{ element: 'arcane', fx: () => ({ type: 'projectile', count: 3, spread: 10, speed: 40, damage: 8, homing: 0.4 }) }];
  const effects = chosen.map((r) => r.fx());
  return {
    name: latinName(chosen[0].element, effects[0]),
    flavor: 'Forged offline from raw keywords. Start claude to unlock real spellcraft.',
    element: chosen[0].element,
    effects,
  };
}
