import * as THREE from 'three';
import { heightAt, normalAt, PLAY_HALF, MAP_HALF, WATER_Y } from './terrain.js';

// Collision world: terrain heightfield + oriented boxes (yaw only) + vertical cylinders,
// stored in a uniform grid so thousands of trees and stones stay cheap.
export const GRAVITY = 24;
const GRID = 8;
const GN = Math.ceil((MAP_HALF * 2) / GRID);

export class Physics {
  constructor() {
    this.colliders = new Set();
    this.cells = Array.from({ length: GN * GN }, () => []);
    this.stamp = 0;
  }

  cellRange(x0, z0, x1, z1) {
    const cx0 = Math.max(0, Math.floor((x0 + MAP_HALF) / GRID)), cx1 = Math.min(GN - 1, Math.floor((x1 + MAP_HALF) / GRID));
    const cz0 = Math.max(0, Math.floor((z0 + MAP_HALF) / GRID)), cz1 = Math.min(GN - 1, Math.floor((z1 + MAP_HALF) / GRID));
    return [cx0, cz0, cx1, cz1];
  }

  insert(c) {
    let r;
    if (c.kind === 'cyl') r = c.r;
    else r = Math.abs(c.hx * c.cos) + Math.abs(c.hz * c.sin) + Math.abs(c.hx * c.sin) + Math.abs(c.hz * c.cos);
    const [a, b, cc, d] = this.cellRange(c.x - r, c.z - r, c.x + r, c.z + r);
    c.cellKeys = [];
    for (let iz = b; iz <= d; iz++) for (let ix = a; ix <= cc; ix++) { this.cells[iz * GN + ix].push(c); c.cellKeys.push(iz * GN + ix); }
    this.colliders.add(c);
    return c;
  }

  addBox({ x, z, y0 = 0, y1, hx, hz, yaw = 0, ...rest }) {
    return this.insert({ kind: 'box', x, z, y0, y1, hx, hz, yaw, cos: Math.cos(yaw), sin: Math.sin(yaw), ...rest });
  }

  addCyl({ x, z, r, y0 = 0, y1, ...rest }) {
    return this.insert({ kind: 'cyl', x, z, r, y0, y1, ...rest });
  }

  remove(c) {
    if (!this.colliders.has(c)) return;
    this.colliders.delete(c);
    for (const k of c.cellKeys) { const cell = this.cells[k]; const i = cell.indexOf(c); if (i >= 0) cell.splice(i, 1); }
  }

  query(x0, z0, x1, z1, out = []) {
    const s = ++this.stamp;
    const [a, b, c, d] = this.cellRange(x0, z0, x1, z1);
    for (let iz = b; iz <= d; iz++) for (let ix = a; ix <= c; ix++) {
      for (const col of this.cells[iz * GN + ix]) if (col._s !== s) { col._s = s; out.push(col); }
    }
    return out;
  }

  // Horizontal closest-point info between (px,pz) and a collider footprint.
  footprint(c, px, pz) {
    if (c.kind === 'cyl') {
      const dx = px - c.x, dz = pz - c.z;
      const d = Math.hypot(dx, dz);
      return { nx: d > 1e-6 ? dx / d : 1, nz: d > 1e-6 ? dz / d : 0, dist: d - c.r, inside: d < c.r };
    }
    const wx = px - c.x, wz = pz - c.z;
    const lx = c.cos * wx - c.sin * wz;
    const lz = c.sin * wx + c.cos * wz;
    const cx = Math.max(-c.hx, Math.min(c.hx, lx));
    const cz = Math.max(-c.hz, Math.min(c.hz, lz));
    let ddx = lx - cx, ddz = lz - cz;
    let d = Math.hypot(ddx, ddz);
    if (d < 1e-6) {
      const px1 = c.hx - Math.abs(lx), pz1 = c.hz - Math.abs(lz);
      if (px1 < pz1) { ddx = Math.sign(lx) || 1; ddz = 0; d = -px1; } else { ddx = 0; ddz = Math.sign(lz) || 1; d = -pz1; }
      return { nx: c.cos * ddx + c.sin * ddz, nz: -c.sin * ddx + c.cos * ddz, dist: d, inside: true };
    }
    return { nx: (c.cos * ddx + c.sin * ddz) / d, nz: (-c.sin * ddx + c.cos * ddz) / d, dist: d, inside: false };
  }

  ground(x, z) { return heightAt(x, z); }

  // Move an actor (feet position) out of colliders and onto surfaces. Returns support height.
  resolveActor(a) {
    const p = a.pos;
    const r = a.radius;
    for (let pass = 0; pass < 2; pass++) {
      for (const c of this.query(p.x - r - 0.5, p.z - r - 0.5, p.x + r + 0.5, p.z + r + 0.5)) {
        if (c.noActor) continue;
        const f = this.footprint(c, p.x, p.z);
        if (f.dist >= r) continue;
        if (p.y >= c.y1 - 0.45 && f.dist < r * 0.6) continue; // standing on top
        if (p.y + a.height <= c.y0 || p.y >= c.y1) continue;
        const push = r - f.dist;
        p.x += f.nx * push;
        p.z += f.nz * push;
        const vn = a.vel.x * f.nx + a.vel.z * f.nz;
        if (vn < 0) { a.vel.x -= vn * f.nx; a.vel.z -= vn * f.nz; }
      }
    }
    p.x = Math.max(-PLAY_HALF, Math.min(PLAY_HALF, p.x));
    p.z = Math.max(-PLAY_HALF, Math.min(PLAY_HALF, p.z));
    return this.groundAt(p.x, p.z, p.y + 0.45, r * 0.6);
  }

  // Highest walkable surface under (x,z) not above maxY.
  groundAt(x, z, maxY = 1000, r = 0) {
    let y = heightAt(x, z);
    for (const c of this.query(x - r - 0.1, z - r - 0.1, x + r + 0.1, z + r + 0.1)) {
      if (c.noActor || c.y1 > maxY + 0.01 || c.y1 <= y) continue;
      const f = this.footprint(c, x, z);
      if (f.dist <= r) y = c.y1;
    }
    return y;
  }

  inWater(x, z, y) { return y < WATER_Y - 0.2 && heightAt(x, z) < WATER_Y; }

  // Sphere vs world. Returns { normal, collider } or null.
  sphereHit(pos, radius) {
    const g = heightAt(pos.x, pos.z);
    if (pos.y - radius <= g) { const n = normalAt(pos.x, pos.z); return { normal: new THREE.Vector3(n.x, n.y, n.z), collider: null, ground: true }; }
    for (const c of this.query(pos.x - radius, pos.z - radius, pos.x + radius, pos.z + radius)) {
      if (c.noProjectile) continue;
      if (pos.y - radius > c.y1 || pos.y + radius < c.y0) continue;
      const f = this.footprint(c, pos.x, pos.z);
      if (f.dist >= radius) continue;
      if (pos.y > c.y1 - 0.2 && (f.inside || f.dist < radius * 0.5)) return { normal: new THREE.Vector3(0, 1, 0), collider: c };
      return { normal: new THREE.Vector3(f.nx, 0, f.nz), collider: c };
    }
    if (Math.abs(pos.x) > MAP_HALF || Math.abs(pos.z) > MAP_HALF) return { normal: new THREE.Vector3(0, 1, 0), collider: null };
    return null;
  }

  // March a ray through the world. Returns distance to the first solid hit (<= max).
  rayDistance(origin, dir, max, step = 0.25) {
    const p = new THREE.Vector3();
    const CH = 6;
    let cands = [];
    for (let t0 = 0; t0 < max; t0 += CH) {
      const t1 = Math.min(max, t0 + CH);
      const ax = origin.x + dir.x * t0, az = origin.z + dir.z * t0, bx = origin.x + dir.x * t1, bz = origin.z + dir.z * t1;
      cands.length = 0;
      this.query(Math.min(ax, bx) - 0.5, Math.min(az, bz) - 0.5, Math.max(ax, bx) + 0.5, Math.max(az, bz) + 0.5, cands);
      for (let t = Math.max(step, t0); t <= t1; t += step) {
        p.copy(origin).addScaledVector(dir, t);
        if (p.y <= heightAt(p.x, p.z)) return t;
        for (const c of cands) {
          if (c.noProjectile || p.y > c.y1 || p.y < c.y0) continue;
          const f = this.footprint(c, p.x, p.z);
          if (f.dist <= 0) return t;
        }
      }
    }
    return max;
  }

  lineOfSight(a, b) {
    const dir = new THREE.Vector3().subVectors(b, a);
    const len = dir.length();
    if (len < 0.01) return true;
    dir.divideScalar(len);
    return this.rayDistance(a, dir, len, 0.5) >= len - 0.01;
  }

  // Is a standing spot free of colliders?
  freeSpot(x, z, r = 0.6) {
    for (const c of this.query(x - r, z - r, x + r, z + r)) {
      if (c.noActor) continue;
      if (this.footprint(c, x, z).dist < r) return false;
    }
    return true;
  }
}

export function inBounds(p, margin = 1) {
  return Math.abs(p.x) < PLAY_HALF - margin && Math.abs(p.z) < PLAY_HALF - margin;
}

export function clampToBounds(p, margin = 1) {
  p.x = Math.max(-PLAY_HALF + margin, Math.min(PLAY_HALF - margin, p.x));
  p.z = Math.max(-PLAY_HALF + margin, Math.min(PLAY_HALF - margin, p.z));
  return p;
}

// Distance from point p to an actor's body (vertical segment).
export function distToActor(p, a) {
  const y = Math.max(a.pos.y + 0.3 * a.scale, Math.min(a.pos.y + (a.height - 0.3) * a.scale, p.y));
  const dx = p.x - a.pos.x, dy = p.y - y, dz = p.z - a.pos.z;
  return Math.sqrt(dx * dx + dy * dy + dz * dz);
}
