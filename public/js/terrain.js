// The map: a medieval valley with a castle on a plateau, a village, a river, a lake,
// woods, an old watchtower on a hill and mountains around the edge.
// Height is a pure function of (x, z) so physics, rendering and the minimap agree.

export const MAP_HALF = 130;   // terrain extent
export const PLAY_HALF = 112;  // actors are kept inside this square
export const CELL = 2;         // terrain grid size in meters
export const WATER_Y = -0.8;

export const CASTLE = { x: 0, z: -55, hw: 26, hd: 22, ground: 7 };
export const VILLAGE = { x: 46, z: -12, r: 20, ground: 1.2 };
export const RUINS = { x: 60, z: 64, r: 9, top: 10 };
export const LAKE = { x: -62, z: 56, r: 19 };
export const BRIDGE_X = -4;
export const SHRINE = { x: -72, z: -38 };
export const WINDMILL = { x: 82, z: -32 };
export const FORESTS = [
  { x: -72, z: -30, r: 36, name: 'Whispering Woods' },
  { x: 5, z: 80, r: 32, name: 'Southfold Forest' },
  { x: 86, z: -78, r: 26, name: 'Thornwood' },
  { x: -88, z: 18, r: 22 },
  { x: 92, z: 40, r: 18 },
];
export const LABELS = [
  { x: CASTLE.x, z: CASTLE.z - 4, name: 'Castle Greywatch' },
  { x: VILLAGE.x, z: VILLAGE.z + 4, name: 'Millbrook' },
  { x: RUINS.x, z: RUINS.z, name: 'Old Watchtower' },
  { x: LAKE.x, z: LAKE.z, name: 'Mirror Lake' },
  { x: -72, z: -30, name: 'Whispering Woods' },
  { x: 5, z: 82, name: 'Southfold Forest' },
  { x: 86, z: -78, name: 'Thornwood' },
];

export function riverZ(x) { return 18 + 10 * Math.sin(x * 0.035) + 4 * Math.sin(x * 0.09 + 1); }
export const BRIDGE_Z = riverZ(BRIDGE_X);

export const ROADS = [
  [[0, -31], [0, -18], [-3, -4], [-4, 6], [-4, 32], [-12, 44], [-40, 46]],
  [[0, -18], [20, -16], [36, -13], [46, -12]],
  [[46, -12], [55, 0], [57, 22], [59, 40], [60, 54]],
  [[46, -12], [66, -22], [80, -30]],
  [[-3, -4], [-30, -14], [-55, -28], [-70, -36]],
];

// ---------- noise ----------
function hash2(x, z) {
  let h = Math.imul(x | 0, 374761393) ^ Math.imul(z | 0, 668265263);
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  h ^= h >>> 16;
  return (h >>> 0) / 4294967296;
}
function vnoise(x, z) {
  const xi = Math.floor(x), zi = Math.floor(z);
  const xf = x - xi, zf = z - zi;
  const u = xf * xf * (3 - 2 * xf), v = zf * zf * (3 - 2 * zf);
  const a = hash2(xi, zi), b = hash2(xi + 1, zi), c = hash2(xi, zi + 1), d = hash2(xi + 1, zi + 1);
  return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v;
}
export function fbm(x, z, oct = 4) {
  let s = 0, a = 0.5, f = 1, n = 0;
  for (let i = 0; i < oct; i++) { s += a * vnoise(x * f + i * 17.3, z * f - i * 9.1); n += a; a *= 0.5; f *= 2.03; }
  return s / n;
}
export function rand2(x, z) { return hash2(Math.floor(x * 7.31) + 1000, Math.floor(z * 5.17) - 1000); }

const smooth = (e0, e1, x) => { const t = Math.min(1, Math.max(0, (x - e0) / (e1 - e0))); return t * t * (3 - 2 * t); };
const lerp = (a, b, t) => a + (b - a) * t;
export function rectDist(x, z, cx, cz, hw, hd) {
  const dx = Math.max(0, Math.abs(x - cx) - hw), dz = Math.max(0, Math.abs(z - cz) - hd);
  return Math.hypot(dx, dz);
}

function segDist(px, pz, ax, az, bx, bz) {
  const vx = bx - ax, vz = bz - az;
  const t = Math.max(0, Math.min(1, ((px - ax) * vx + (pz - az) * vz) / (vx * vx + vz * vz)));
  return Math.hypot(px - ax - vx * t, pz - az - vz * t);
}
export function roadDist(x, z) {
  let d = Infinity;
  for (const r of ROADS) for (let i = 0; i + 1 < r.length; i++) d = Math.min(d, segDist(x, z, r[i][0], r[i][1], r[i + 1][0], r[i + 1][1]));
  return d;
}

export function lakeDist(x, z) {
  const dx = x - LAKE.x, dz = z - LAKE.z;
  const a = Math.atan2(dz, dx);
  return Math.hypot(dx, dz) / (LAKE.r * (1 + 0.14 * Math.sin(a * 3 + 1) + 0.08 * Math.sin(a * 5)));
}

export function forestMask(x, z) {
  let m = 0;
  for (const f of FORESTS) m = Math.max(m, 1 - smooth(f.r * 0.55, f.r, Math.hypot(x - f.x, z - f.z)));
  const n = fbm(x * 0.035 + 40, z * 0.035 + 9, 3);
  if (n > 0.6) m = Math.max(m, Math.min(1, (n - 0.6) * 4));
  return m;
}

// ---------- height ----------
export function rawHeight(x, z) {
  let h = 1.2 + fbm(x * 0.016 + 3.1, z * 0.016 - 7.3) * 9 - 2.5 + (fbm(x * 0.07, z * 0.07, 2) - 0.5) * 1.4;
  const d = Math.max(Math.abs(x), Math.abs(z));
  if (d > 92) h += Math.pow((d - 92) / 38, 1.6) * 52 * (0.6 + 0.6 * fbm(x * 0.04 + 11, z * 0.04, 3));
  // castle plateau
  h = lerp(CASTLE.ground, h, smooth(0, 24, rectDist(x, z, CASTLE.x, CASTLE.z, CASTLE.hw + 6, CASTLE.hd + 6)));
  // village
  h = lerp(VILLAGE.ground, h, smooth(VILLAGE.r * 0.7, VILLAGE.r + 12, Math.hypot(x - VILLAGE.x, z - VILLAGE.z)));
  // windmill knoll
  h = Math.max(h, 4.5 * (1 - smooth(5, 18, Math.hypot(x - WINDMILL.x, z - WINDMILL.z))));
  // watchtower hill
  const rd = Math.hypot(x - RUINS.x, z - RUINS.z);
  h = Math.max(h, RUINS.top * (1 - smooth(RUINS.r, RUINS.r + 24, rd)));
  // gentle roads
  const road = roadDist(x, z);
  if (road < 5 && d < 92) h = lerp(h, h * 0.92 + 0.1, 1 - smooth(1, 5, road));
  // bridge approaches
  for (const s of [-1, 1]) {
    const bd = Math.hypot(x - BRIDGE_X, z - (BRIDGE_Z + s * 10));
    h = lerp(1.0, h, smooth(2.5, 9, bd));
  }
  // river
  const dr = Math.abs(z - riverZ(x));
  h = Math.min(h, lerp(-2.6, h, smooth(3, 10, dr)));
  // lake
  h = Math.min(h, lerp(-3.4, h, smooth(0.72, 1.35, lakeDist(x, z))));
  return h;
}

// ---------- grid ----------
export const N = Math.round((MAP_HALF * 2) / CELL);
const heights = new Float32Array((N + 1) * (N + 1));
for (let iz = 0; iz <= N; iz++) {
  for (let ix = 0; ix <= N; ix++) heights[iz * (N + 1) + ix] = rawHeight(-MAP_HALF + ix * CELL, -MAP_HALF + iz * CELL);
}
export function gridHeight(ix, iz) { return heights[iz * (N + 1) + ix]; }

// Same triangulation as the rendered mesh: diagonal from (ix+1,iz) to (ix,iz+1).
export function heightAt(x, z) {
  const fx = Math.min(N - 1e-4, Math.max(0, (x + MAP_HALF) / CELL));
  const fz = Math.min(N - 1e-4, Math.max(0, (z + MAP_HALF) / CELL));
  const ix = Math.floor(fx), iz = Math.floor(fz);
  const u = fx - ix, v = fz - iz;
  const h00 = gridHeight(ix, iz), h10 = gridHeight(ix + 1, iz), h01 = gridHeight(ix, iz + 1), h11 = gridHeight(ix + 1, iz + 1);
  if (u + v <= 1) return h00 + (h10 - h00) * u + (h01 - h00) * v;
  return h11 + (h01 - h11) * (1 - u) + (h10 - h11) * (1 - v);
}

export function normalAt(x, z) {
  const e = 0.6;
  const dx = heightAt(x + e, z) - heightAt(x - e, z);
  const dz = heightAt(x, z + e) - heightAt(x, z - e);
  const nx = -dx / (2 * e), nz = -dz / (2 * e);
  const l = Math.hypot(nx, 1, nz);
  return { x: nx / l, y: 1 / l, z: nz / l };
}

export function slopeAt(x, z) { return 1 - normalAt(x, z).y; }

// ---------- colors ----------
const hex = (s) => [parseInt(s.slice(1, 3), 16) / 255, parseInt(s.slice(3, 5), 16) / 255, parseInt(s.slice(5, 7), 16) / 255];
const mix = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
const C = {
  grass1: hex('#6c9a3a'), grass2: hex('#8aa944'), grass3: hex('#5a8a33'), meadow: hex('#a9b04c'),
  forest: hex('#4a7329'), dirt: hex('#a2845a'), sand: hex('#d2bd8a'), bed: hex('#5f6a4c'),
  rock: hex('#86807a'), rock2: hex('#6f6a66'), snow: hex('#eef0f6'), cobble: hex('#958b7a'), plateau: hex('#7d8a4a'),
};

export function colorAt(x, z, h, slope) {
  let c;
  const n = fbm(x * 0.05 + 100, z * 0.05, 3);
  const n2 = fbm(x * 0.15, z * 0.15 + 50, 2);
  c = mix(C.grass1, C.grass2, Math.min(1, Math.max(0, (n - 0.35) * 2.2)));
  c = mix(c, C.grass3, Math.max(0, (n2 - 0.55) * 2));
  if (n > 0.66) c = mix(c, C.meadow, Math.min(1, (n - 0.66) * 4));
  const fm = forestMask(x, z);
  if (fm > 0.3) c = mix(c, C.forest, Math.min(1, (fm - 0.3) * 2));
  const road = roadDist(x, z);
  if (road < 3.2) c = mix(C.dirt, c, Math.max(0, (road - 1.6) / 1.6) + (n2 - 0.5) * 0.3);
  if (Math.hypot(x - VILLAGE.x, z - VILLAGE.z) < 9) c = mix(c, C.cobble, 0.85);
  if (h < WATER_Y + 0.7) c = mix(C.sand, c, Math.max(0, (h - WATER_Y) / 0.7));
  if (h < WATER_Y - 0.4) c = C.bed;
  if (slope > 0.22) c = mix(c, n2 > 0.5 ? C.rock : C.rock2, Math.min(1, (slope - 0.22) * 4));
  if (h > 24) c = mix(c, C.rock, Math.min(1, (h - 24) / 6));
  if (h > 38) c = mix(c, C.snow, Math.min(1, (h - 38) / 4));
  return c;
}
