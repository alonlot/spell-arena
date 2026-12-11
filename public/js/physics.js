import * as THREE from 'three';

// Simple collision world: oriented boxes (yaw only) and vertical cylinders.
// Actors are vertical cylinders; projectiles are spheres.
export const ARENA_RADIUS = 46;
export const GRAVITY = 24;

export class Physics {
  constructor() {
    this.colliders = [];
  }

  addBox({ x, z, y0 = 0, y1, hx, hz, yaw = 0, ...rest }) {
    const c = { kind: 'box', x, z, y0, y1, hx, hz, yaw, cos: Math.cos(yaw), sin: Math.sin(yaw), ...rest };
    this.colliders.push(c);
    return c;
  }

  addCyl({ x, z, r, y0 = 0, y1, ...rest }) {
    const c = { kind: 'cyl', x, z, r, y0, y1, ...rest };
    this.colliders.push(c);
    return c;
  }

  remove(c) {
    const i = this.colliders.indexOf(c);
    if (i >= 0) this.colliders.splice(i, 1);
  }

  // Horizontal closest-point info between (px,pz) and collider footprint.
  // Returns { dx, dz, dist } where (dx,dz) points from collider surface to point (world space).
  footprint(c, px, pz) {
    if (c.kind === 'cyl') {
      const dx = px - c.x, dz = pz - c.z;
      const d = Math.hypot(dx, dz);
      const inside = d < c.r;
      const nx = d > 1e-6 ? dx / d : 1, nz = d > 1e-6 ? dz / d : 0;
      return { nx, nz, dist: d - c.r, inside };
    }
    const wx = px - c.x, wz = pz - c.z;
    const lx = c.cos * wx - c.sin * wz;
    const lz = c.sin * wx + c.cos * wz;
    const cx = Math.max(-c.hx, Math.min(c.hx, lx));
    const cz = Math.max(-c.hz, Math.min(c.hz, lz));
    let ddx = lx - cx, ddz = lz - cz;
    let d = Math.hypot(ddx, ddz);
    let inside = false;
    if (d < 1e-6) {
      inside = true;
      const px1 = c.hx - Math.abs(lx), pz1 = c.hz - Math.abs(lz);
      if (px1 < pz1) { ddx = Math.sign(lx) || 1; ddz = 0; d = -px1; } else { ddx = 0; ddz = Math.sign(lz) || 1; d = -pz1; }
      const nx = c.cos * ddx + c.sin * ddz, nz = -c.sin * ddx + c.cos * ddz;
      return { nx, nz, dist: d, inside };
    }
    const nx = (c.cos * ddx + c.sin * ddz) / d, nz = (-c.sin * ddx + c.cos * ddz) / d;
    return { nx, nz, dist: d, inside };
  }

  // Move an actor (feet position) out of colliders and onto surfaces.
  resolveActor(a) {
    const p = a.pos;
    let support = 0;
    const r = a.radius;
    for (const c of this.colliders) {
      if (c.noActor) continue;
      const f = this.footprint(c, p.x, p.z);
      if (f.dist >= r) continue;
      const headY = p.y + a.height;
      if (p.y >= c.y1 - 0.45 && f.dist < r * 0.6) {
        support = Math.max(support, c.y1);
        continue;
      }
      if (headY <= c.y0 || p.y >= c.y1) continue;
      const push = r - f.dist;
      p.x += f.nx * push;
      p.z += f.nz * push;
      const vn = a.vel.x * f.nx + a.vel.z * f.nz;
      if (vn < 0) { a.vel.x -= vn * f.nx; a.vel.z -= vn * f.nz; }
      if (c.onTouch) c.onTouch(a);
    }
    // arena boundary
    const d = Math.hypot(p.x, p.z);
    if (d > ARENA_RADIUS - r) {
      p.x *= (ARENA_RADIUS - r) / d;
      p.z *= (ARENA_RADIUS - r) / d;
    }
    return support;
  }

  // Sphere vs world. Returns { normal, collider } or null.
  sphereHit(pos, radius) {
    if (pos.y - radius <= 0) return { normal: new THREE.Vector3(0, 1, 0), collider: null, ground: true };
    for (const c of this.colliders) {
      if (c.noProjectile) continue;
      if (pos.y - radius > c.y1 || pos.y + radius < c.y0) continue;
      const f = this.footprint(c, pos.x, pos.z);
      if (f.dist >= radius) continue;
      // top face or side?
      if (pos.y > c.y1 - 0.2 && (f.inside || f.dist < radius * 0.5)) return { normal: new THREE.Vector3(0, 1, 0), collider: c };
      return { normal: new THREE.Vector3(f.nx, 0, f.nz), collider: c };
    }
    const d = Math.hypot(pos.x, pos.z);
    if (d > ARENA_RADIUS + 1 && pos.y < 7) return { normal: new THREE.Vector3(-pos.x / d, 0, -pos.z / d), collider: null };
    return null;
  }

  // March a ray through the world. Returns distance to first solid hit (<= max).
  rayDistance(origin, dir, max, step = 0.25) {
    const p = new THREE.Vector3();
    for (let t = step; t <= max; t += step) {
      p.copy(origin).addScaledVector(dir, t);
      if (p.y <= 0) return t;
      for (const c of this.colliders) {
        if (c.noProjectile) continue;
        if (p.y > c.y1 || p.y < c.y0) continue;
        const f = this.footprint(c, p.x, p.z);
        if (f.dist <= 0 || f.inside) return t;
      }
    }
    return max;
  }

  // Highest walkable surface under (x,z) not above maxY.
  groundAt(x, z, maxY = 100) {
    let y = 0;
    for (const c of this.colliders) {
      if (c.y1 > maxY + 0.2 || c.y1 <= y) continue;
      const f = this.footprint(c, x, z);
      if (f.inside || f.dist <= 0) y = c.y1;
    }
    return y;
  }

  lineOfSight(a, b) {
    const dir = new THREE.Vector3().subVectors(b, a);
    const len = dir.length();
    dir.divideScalar(len);
    return this.rayDistance(a, dir, len, 0.5) >= len - 0.01;
  }
}

// Distance from point p to an actor's body (vertical segment).
export function distToActor(p, a) {
  const y = Math.max(a.pos.y + 0.3 * a.scale, Math.min(a.pos.y + (a.height - 0.3) * a.scale, p.y));
  const dx = p.x - a.pos.x, dy = p.y - y, dz = p.z - a.pos.z;
  return Math.sqrt(dx * dx + dy * dy + dz * dz);
}
