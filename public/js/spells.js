import * as THREE from 'three';
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js';
import { distToActor, clampToBounds, inBounds } from './physics.js';
import { glowTexture } from './vfx.js';

// The spell engine: executes the effect trees that Claude designs.

const UP = new THREE.Vector3(0, 1, 0);
const rand = (a, b) => a + Math.random() * (b - a);
const LIMITS = { projectiles: 450, zones: 30, walls: 48, summons: 24, beams: 12 };
const ALIGNED = new Set(['shard', 'spear', 'crescent']);

function buildShapes() {
  const star = mergeGeometries([
    new THREE.BoxGeometry(1, 0.16, 0.16), new THREE.BoxGeometry(0.16, 1, 0.16), new THREE.BoxGeometry(0.16, 0.16, 1),
    new THREE.OctahedronGeometry(0.3, 0),
  ].map((g) => g.toNonIndexed()));
  const shard = new THREE.OctahedronGeometry(0.5, 0); shard.scale(0.45, 0.45, 1.5);
  const spear = new THREE.ConeGeometry(0.18, 1.7, 6); spear.rotateX(Math.PI / 2);
  const crescent = new THREE.TorusGeometry(0.45, 0.11, 6, 16, Math.PI); crescent.rotateX(Math.PI / 2); crescent.rotateY(Math.PI / 2);
  return {
    orb: new THREE.IcosahedronGeometry(0.5, 1),
    shard, spear, crescent, star,
    ring: new THREE.TorusGeometry(0.4, 0.1, 8, 24),
    cube: new THREE.BoxGeometry(0.75, 0.75, 0.75),
    disc: new THREE.CylinderGeometry(0.5, 0.5, 0.08, 18),
  };
}

export class SpellSystem {
  constructor(game) {
    this.game = game;
    this.scene = game.scene;
    this.projectiles = [];
    this.beams = [];
    this.zones = [];
    this.walls = [];
    this.summons = [];
    this.arcs = [];
    this.timers = [];
    this.shapes = buildShapes();
    this.mats = new Map();
    this.spriteMats = new Map();
    this.beamGeo = new THREE.CylinderGeometry(1, 1, 1, 10, 1, true).translate(0, 0.5, 0);
    this.zoneGeo = new THREE.CircleGeometry(1, 48).rotateX(-Math.PI / 2);
    this.zoneRingGeo = new THREE.RingGeometry(0.92, 1, 64).rotateX(-Math.PI / 2);
    this.arrowMat = new THREE.MeshStandardMaterial({ color: '#8a6a48', roughness: 0.7, flatShading: true });
  }

  clear() {
    for (const p of this.projectiles) this.killProjectile(p);
    for (const b of this.beams) this.scene.remove(b.group);
    for (const z of this.zones) this.scene.remove(z.group);
    for (const w of this.walls) { this.scene.remove(w.mesh); this.game.physics.remove(w.collider); }
    for (const s of this.summons) this.scene.remove(s.group);
    for (const a of this.arcs) this.scene.remove(a.line);
    this.projectiles = []; this.beams = []; this.zones = []; this.walls = []; this.summons = []; this.arcs = []; this.timers = [];
  }

  mat(color, boost = 2.2) {
    const key = color + boost;
    let m = this.mats.get(key);
    if (!m) {
      m = new THREE.MeshBasicMaterial({ color: new THREE.Color(color).lerp(new THREE.Color('#ffffff'), 0.25).multiplyScalar(boost) });
      this.mats.set(key, m);
    }
    return m;
  }

  spriteMat(color) {
    let m = this.spriteMats.get(color);
    if (!m) {
      m = new THREE.SpriteMaterial({ map: glowTexture(), color, blending: THREE.AdditiveBlending, depthWrite: false, transparent: true, opacity: 0.9 });
      this.spriteMats.set(color, m);
    }
    return m;
  }

  enemiesOf(team) { return this.game.actors.filter((a) => a.alive && a.team !== team); }

  nearestEnemy(team, pos, maxDist, exclude = null, filter = null) {
    let best = null, bd = maxDist;
    for (const a of this.game.actors) {
      if (!a.alive || a.team === team || (exclude && exclude.has(a))) continue;
      const d = a.center.distanceTo(pos);
      if (d < bd && (!filter || filter(a))) { bd = d; best = a; }
    }
    return best;
  }

  // ---------- entry point ----------
  cast(caster, spell) {
    const aim = caster.getAim();
    const g = this.game;
    g.audio.cast(aim.origin, spell.element);
    g.vfx.burst({ pos: aim.origin, count: 25, color: spell.colors[0], color2: spell.colors[1], speed: 4, size: 0.5, life: 0.35, dir: aim.dir, cone: 0.6 });
    g.vfx.flash(aim.origin, spell.colors[0], 8, 6, 0.2);
    if (caster === g.player) caster.recoil = 1;
    const ctx = { caster, spell, team: caster.team, depth: 1, root: true, pos: aim.origin, dir: aim.dir, point: aim.point, target: aim.target };
    this.runList(spell.effects, ctx);
  }

  runList(list, ctx) {
    if (!list) return;
    for (const e of list) this.run(e, ctx);
  }

  run(e, ctx) {
    for (let i = 0; i < e.repeat; i++) {
      const t = e.delay + i * e.interval;
      const go = () => {
        let c = ctx;
        if (ctx.root && i > 0 && ctx.caster.alive) {
          const aim = ctx.caster.getAim();
          c = { ...ctx, pos: aim.origin, dir: aim.dir, point: aim.point, target: aim.target };
        }
        try { this.exec(e, c); } catch (err) { console.error('effect failed', e, err); }
      };
      if (t <= 0) go(); else this.timers.push({ t, go });
    }
  }

  child(ctx, pos, dir, hitActor = null) {
    return { ...ctx, depth: ctx.depth + 1, root: false, pos: pos.clone(), dir: dir.clone().normalize(), point: pos.clone(), hitActor, target: null };
  }

  // where a placed effect goes ("self" or "aim"); ground=true snaps to the floor
  place(e, ctx, ground) {
    const c = ctx.caster;
    let p;
    if (e.at === 'self') p = c.alive || c === this.game.player ? c.pos.clone() : ctx.pos.clone();
    else {
      p = ctx.point.clone();
      if (ctx.root) {
        // keep aimed placements in a sane range
        const from = c.pos;
        const h = new THREE.Vector3(p.x - from.x, 0, p.z - from.z);
        const max = 38;
        if (h.length() > max) { h.setLength(max); p.x = from.x + h.x; p.z = from.z + h.z; p.y = Math.min(p.y, from.y + 6); }
      }
    }
    clampToBounds(p, 1);
    if (ground) p.y = this.game.physics.groundAt(p.x, p.z, p.y + 0.5);
    else if (e.at === 'self') p.y += c.height * 0.5;
    return p;
  }

  exec(e, ctx) {
    switch (e.type) {
      case 'projectile': return this.spawnProjectiles(e, ctx);
      case 'beam': return this.spawnBeam(e, ctx);
      case 'explosion': return this.explode(e, ctx);
      case 'zone': return this.spawnZone(e, ctx);
      case 'chain': return this.chain(e, ctx);
      case 'rain': return this.rain(e, ctx);
      case 'wall': return this.spawnWall(e, ctx);
      case 'summon': return this.summon(e, ctx);
      case 'heal': return this.heal(e, ctx);
      case 'shield': return this.shield(e, ctx);
      case 'blink': return this.blink(e, ctx);
      case 'buff': return this.buff(e, ctx);
      case 'light': return this.light(e, ctx);
      // The newer kinds are made for the native game; the browser plays a simple stand-in.
      case 'barrier': return this.shield({ ...e, amount: Math.round(e.hp * 0.5), reflect: false }, ctx);
      case 'support': return this.support(e, ctx);
      case 'illusion': return this.buff({ ...e, stat: 'speed', amount: 0.4, duration: e.duration }, ctx);
      case 'morph': return this.buff({ ...e, stat: e.parts.includes('wings') ? 'jump' : 'damage', amount: 0.5, duration: e.duration }, ctx);
    }
  }

  // ---------- projectiles ----------
  spawnProjectiles(e, ctx) {
    const n = e.count;
    let base = ctx.dir.clone();
    const ring = e.spread >= 359 && n > 1;
    if (ring && Math.abs(base.y) > 0.9) base.set(1, 0, 0);
    for (let i = 0; i < n; i++) {
      let ang = 0;
      if (n > 1) ang = ring ? (i / n) * Math.PI * 2 : THREE.MathUtils.degToRad(-e.spread / 2 + (e.spread * i) / (n - 1));
      const dir = base.clone().applyAxisAngle(UP, ang);
      if (n > 1 && e.spread > 0) { dir.y += rand(-0.03, 0.03); dir.normalize(); }
      this.addProjectile(e, ctx, ctx.pos.clone(), dir);
    }
  }

  addProjectile(e, ctx, pos, dir) {
    if (this.projectiles.length >= LIMITS.projectiles) return null;
    const mesh = new THREE.Mesh(this.shapes[e.shape] || this.shapes.orb, e.plain ? this.arrowMat : this.mat(e.color));
    mesh.scale.setScalar(e.size);
    if (e.plain) mesh.scale.set(e.size * 0.35, e.size * 0.35, e.size * 2.2);
    mesh.position.copy(pos);
    if (!e.plain) {
      const glow = new THREE.Sprite(this.spriteMat(e.color));
      glow.scale.setScalar(Math.max(0.6, e.size * 3.2));
      mesh.add(glow);
      glow.scale.divideScalar(e.size);
    }
    this.scene.add(mesh);
    const vel = dir.clone().multiplyScalar(e.speed);
    const side = new THREE.Vector3().crossVectors(dir, UP);
    if (side.lengthSq() < 1e-4) side.set(1, 0, 0);
    side.normalize();
    const up2 = new THREE.Vector3().crossVectors(side, dir).normalize();
    const p = {
      e, ctx, team: ctx.team, caster: ctx.caster,
      core: pos.clone(), pos: pos.clone(), vel, t: 0, life: e.lifetime, bounces: e.bounces,
      hit: new Set(), mesh, side, up2, phase: Math.random() * 6, dead: false,
      light: e.size >= 0.3 && !e.plain ? this.game.vfx.claimLight(null, e.color, 4 + e.size * 3, 6 + e.size * 4) : null,
      homingTarget: null, homingT: 0, returning: false, color2: ctx.spell.colors[1],
    };
    if (p.light) p.light.userData.owner = p;
    this.projectiles.push(p);
    return p;
  }

  killProjectile(p) {
    if (p.dead && !p.mesh.parent) return;
    p.dead = true;
    this.scene.remove(p.mesh);
    this.game.vfx.releaseLight(p.light);
    p.light = null;
  }

  pathOffset(p) {
    const t = p.t, e = p.e;
    const amp = Math.min(1.4, 0.5 + e.size * 0.5);
    switch (e.path) {
      case 'wave': return p.side.clone().multiplyScalar(Math.sin(t * 9 + p.phase) * amp);
      case 'spiral': return p.side.clone().multiplyScalar(Math.cos(t * 11 + p.phase) * amp * 0.8).addScaledVector(p.up2, Math.sin(t * 11 + p.phase) * amp * 0.8);
      case 'zigzag': {
        const x = (t * 3 + p.phase) % 2;
        return p.side.clone().multiplyScalar((x < 1 ? x : 2 - x) * 2 - 1).multiplyScalar(amp);
      }
      default: return null;
    }
  }

  updateProjectile(p, dt) {
    const e = p.e;
    p.t += dt;
    p.life -= dt;
    // homing
    if (e.homing > 0 && !p.returning) {
      p.homingT -= dt;
      if (p.homingT <= 0) {
        p.homingT = 0.25;
        const fwd = p.vel.clone().normalize();
        p.homingTarget = this.nearestEnemy(p.team, p.core, 50, null, (a) => {
          const to = a.center.sub(p.core).normalize();
          return to.dot(fwd) > 0.1;
        });
      }
      if (p.homingTarget && p.homingTarget.alive) {
        const speed = p.vel.length();
        const want = p.homingTarget.center.sub(p.core).normalize().multiplyScalar(speed);
        p.vel.lerp(want, Math.min(1, e.homing * dt * 5)).setLength(speed);
      }
    }
    if (e.path === 'boomerang') {
      if (!p.returning && p.t > e.lifetime * 0.4) { p.returning = true; p.hit.clear(); }
      if (p.returning) {
        const speed = p.vel.length();
        const home = p.caster.center.sub(p.core);
        if (home.length() < 1.2) { this.killProjectile(p); return; }
        p.vel.lerp(home.normalize().multiplyScalar(speed), Math.min(1, dt * 5)).setLength(speed);
      }
    }
    p.vel.y -= 20 * e.gravity * dt;

    // substeps for fast projectiles
    const stepLen = p.vel.length() * dt;
    const steps = Math.min(8, Math.max(1, Math.ceil(stepLen / 0.6)));
    const sdt = dt / steps;
    for (let s = 0; s < steps && !p.dead; s++) {
      p.core.addScaledVector(p.vel, sdt);
      const off = this.pathOffset(p);
      p.pos.copy(p.core);
      if (off) p.pos.add(off);
      this.collideProjectile(p);
    }
    if (p.dead) return;
    if (p.life <= 0) {
      if (e.onExpire.length) this.runList(e.onExpire, this.child(p.ctx, p.pos, p.vel));
      this.game.vfx.burst({ pos: p.pos, count: 10, color: e.color, color2: p.color2, speed: 3, size: e.size * 1.5, life: 0.3 });
      this.killProjectile(p);
      return;
    }
    // visuals
    const m = p.mesh;
    m.position.copy(p.pos);
    if (ALIGNED.has(e.shape)) {
      m.lookAt(p.pos.x + p.vel.x, p.pos.y + p.vel.y, p.pos.z + p.vel.z);
      if (!e.plain) m.rotateZ(p.t * 8);
    } else if (e.shape === 'disc') m.rotation.y += dt * 25;
    else { m.rotation.x += dt * 4; m.rotation.y += dt * 6; }
    if (p.light) p.light.position.copy(p.pos);
    if (e.trail) {
      const n = Math.min(4, 1 + Math.floor(e.size * 3));
      for (let i = 0; i < n; i++) {
        this.game.vfx.puff(
          { x: p.pos.x + rand(-0.15, 0.15) * e.size, y: p.pos.y + rand(-0.15, 0.15) * e.size, z: p.pos.z + rand(-0.15, 0.15) * e.size },
          Math.random() < 0.6 ? e.color : p.color2, e.size * rand(1.4, 2.4), rand(0.2, 0.45),
          { x: rand(-0.5, 0.5), y: rand(-0.2, 0.6), z: rand(-0.5, 0.5) },
        );
      }
    }
  }

  collideProjectile(p) {
    const e = p.e;
    const r = e.size * 0.5;
    // actors
    for (const a of this.game.actors) {
      if (!a.alive || a.team === p.team || p.hit.has(a)) continue;
      if (distToActor(p.pos, a) > a.radius * a.scale + r) continue;
      if (a.shield > 0 && a.shieldReflect) {
        // reflect back at the sender
        p.vel.multiplyScalar(-1);
        p.team = a.team; p.caster = a;
        p.ctx = { ...p.ctx, caster: a, team: a.team };
        p.core.addScaledVector(p.vel.clone().normalize(), 1);
        p.hit.clear();
        this.game.vfx.burst({ pos: p.pos, count: 16, color: '#ffe08a', speed: 5, size: 0.6, life: 0.3 });
        this.game.audio.chime(p.pos);
        return;
      }
      this.projectileHitActor(p, a);
      if (!e.pierce) { this.killProjectile(p); return; }
      p.hit.add(a);
    }
    // world
    const hit = this.game.physics.sphereHit(p.pos, Math.max(0.08, r * 0.7));
    if (hit) {
      if (hit.collider && hit.collider.wall) this.damageWall(hit.collider.wall, e.damage);
      if (p.bounces > 0) {
        p.bounces--;
        const vn = p.vel.dot(hit.normal);
        if (vn < 0) p.vel.addScaledVector(hit.normal, -2 * vn).multiplyScalar(0.85);
        p.core.addScaledVector(hit.normal, 0.25);
        p.pos.copy(p.core);
        this.game.audio.hit(p.pos);
        return;
      }
      this.impact(p, hit.normal);
    }
  }

  projectileHitActor(p, a) {
    const e = p.e;
    if (e.damage > 0) a.takeDamage(e.damage, p.caster, { color: e.color });
    if (e.status) a.applyStatus(e.status, p.caster);
    if (e.knockback) a.knockback(p.vel.clone().normalize(), e.knockback);
    this.game.audio.hit(p.pos);
    this.game.vfx.burst({ pos: p.pos, count: 14 + e.size * 10, color: e.color, color2: p.color2, speed: 5, size: Math.max(0.4, e.size), life: 0.35 });
    if (e.onHit.length) this.runList(e.onHit, this.child(p.ctx, p.pos, p.vel, a));
  }

  impact(p, normal) {
    const e = p.e;
    const pos = p.pos.clone().addScaledVector(normal, 0.2);
    this.game.vfx.burst({ pos, count: 12 + e.size * 10, color: e.color, color2: p.color2, speed: 4, size: Math.max(0.4, e.size), life: 0.35, dir: normal, cone: 0.9 });
    if (e.onHit.length) {
      const v = p.vel.clone();
      const vn = v.dot(normal);
      v.addScaledVector(normal, -2 * vn); // reflected
      if (v.y < 0.2 * v.length()) v.y = 0.2 * v.length();
      this.runList(e.onHit, this.child(p.ctx, pos, v));
    }
    this.killProjectile(p);
  }

  // ---------- beams ----------
  spawnBeam(e, ctx) {
    if (this.beams.length >= LIMITS.beams) return;
    const group = new THREE.Group();
    const core = new THREE.Mesh(this.beamGeo, new THREE.MeshBasicMaterial({ color: new THREE.Color(e.color).lerp(new THREE.Color('#fff'), 0.6).multiplyScalar(3), transparent: true, opacity: 0.95, depthWrite: false }));
    const outer = new THREE.Mesh(this.beamGeo, new THREE.MeshBasicMaterial({ color: new THREE.Color(e.color).multiplyScalar(2), transparent: true, opacity: 0.35, blending: THREE.AdditiveBlending, depthWrite: false }));
    group.add(core, outer);
    this.scene.add(group);
    const b = { e, ctx, t: 0, group, core, outer, tick: 0, dir: ctx.dir.clone(), light: this.game.vfx.claimLight(null, e.color, 10, 10), root: ctx.root, origin: ctx.pos.clone() };
    if (b.light) b.light.userData.owner = b;
    this.beams.push(b);
    ctx.caster.channeling = Math.max(ctx.caster.channeling, e.duration);
    this.game.audio.zap(ctx.pos);
  }

  updateBeam(b, dt) {
    const e = b.e, c = b.ctx.caster;
    b.t += dt;
    const done = b.t >= e.duration || (b.root && (!c.alive || !c.canAct()));
    if (done) {
      this.scene.remove(b.group);
      b.core.material.dispose(); b.outer.material.dispose();
      this.game.vfx.releaseLight(b.light);
      return false;
    }
    let origin = b.origin;
    if (b.root) {
      origin = c.handPos();
      const want = c.getAim().dir;
      if (c === this.game.player) b.dir.copy(want);
      else b.dir.lerp(want, Math.min(1, dt * 2.5)).normalize();
    }
    const dir = b.dir;
    let len = this.game.physics.rayDistance(origin, dir, e.range, 0.3);
    let target = null;
    const w = e.width * 0.5;
    for (const a of this.game.actors) {
      if (!a.alive || a.team === b.ctx.team) continue;
      const t = a.center.sub(origin).dot(dir);
      if (t < 0 || t > len) continue;
      const p = origin.clone().addScaledVector(dir, t);
      if (distToActor(p, a) < a.radius * a.scale + w + 0.1) { len = t; target = a; }
    }
    const end = origin.clone().addScaledVector(dir, len);
    // walls take beam damage
    const wallHit = this.game.physics.sphereHit(end.clone().addScaledVector(dir, 0.3), 0.2);
    b.tick -= dt;
    if (b.tick <= 0) {
      b.tick = 0.15;
      if (target) {
        if (e.dps > 0) target.takeDamage(e.dps * 0.15, c, { color: e.color });
        if (e.status) target.applyStatus(e.status, c);
        if (e.knockback) target.knockback(dir, e.knockback * 0.25);
      }
      if (wallHit?.collider?.wall) this.damageWall(wallHit.collider.wall, e.dps * 0.15);
    }
    // visuals
    const flick = 1 + Math.sin(b.t * 60) * 0.15;
    b.group.position.copy(origin);
    b.group.quaternion.setFromUnitVectors(UP, dir);
    b.core.scale.set(w * 0.45 * flick, len, w * 0.45 * flick);
    b.outer.scale.set(w * 1.4 * flick, len, w * 1.4 * flick);
    const fade = Math.min(1, (e.duration - b.t) * 5);
    b.core.material.opacity = 0.95 * fade;
    b.outer.material.opacity = 0.35 * fade;
    if (b.light) b.light.position.copy(end);
    this.game.vfx.burst({ pos: end, count: 3, color: e.color, color2: b.ctx.spell.colors[1], speed: 5, size: 0.5 + w, life: 0.25 });
    if (Math.random() < 0.5) this.game.vfx.puff(origin.clone().addScaledVector(dir, Math.random() * len), e.color, 0.3 + w, 0.3);
    return true;
  }

  // ---------- explosion ----------
  explode(e, ctx) {
    const g = this.game;
    const pos = e.at === 'self' ? ctx.caster.center : (ctx.root ? this.clampAlongRay(ctx, 40) : ctx.point.clone());
    const R = e.radius;
    g.vfx.shell(pos, e.color, R, 0.35 + R * 0.02, 0.55);
    g.vfx.ring(new THREE.Vector3(pos.x, g.physics.groundAt(pos.x, pos.z, pos.y) + 0.06, pos.z), ctx.spell.colors[1], R * 1.2, 0.5);
    g.vfx.burst({ pos, count: 20 + R * 14, color: e.color, color2: ctx.spell.colors[1], speed: R * 3.2, size: 0.6 + R * 0.12, life: 0.55, drag: 3 });
    g.vfx.burst({ pos, count: 4 + R * 2, color: '#9a8f9a', color2: '#6a6470', speed: R * 1.2, size: 0.8 + R * 0.12, life: 1, additive: false, up: 1.5, drag: 2.5 });
    g.vfx.flash(pos, e.color, 20 + R * 6, R * 4, 0.4);
    g.audio.explosion(pos, R);
    const pd = g.player.center.distanceTo(pos);
    g.vfx.shake = Math.min(2, g.vfx.shake + Math.max(0, 1 - pd / (R * 4 + 4)) * (0.3 + R / 8));
    for (const a of g.actors) {
      if (!a.alive) continue;
      const d = distToActor(pos, a);
      if (d > R + a.radius) continue;
      const fall = 1 - 0.5 * Math.min(1, d / R);
      const away = a.center.sub(pos);
      if (away.lengthSq() < 0.01) away.set(0, 1, 0);
      away.normalize();
      if (a.team !== ctx.team) {
        if (e.damage > 0) a.takeDamage(e.damage * fall, ctx.caster, { color: e.color });
        if (e.status) a.applyStatus(e.status, ctx.caster);
        if (e.knockback) a.knockback(away, e.knockback * fall);
      } else if (a === ctx.caster && e.knockback > 0 && e.at !== 'self') {
        a.knockback(away, e.knockback * fall * 0.6); // rocket jumps!
      }
    }
    for (const w of [...this.walls]) {
      const f = g.physics.footprint(w.collider, pos.x, pos.z);
      if (f.dist < R) this.damageWall(w, e.damage * 1.5);
    }
    if (e.damage >= 8 || Math.abs(e.knockback) >= 15) {
      for (const p of this.projectiles) {
        if (!p.dead && p.team !== ctx.team && p.pos.distanceTo(pos) < R * 0.8) {
          g.vfx.burst({ pos: p.pos, count: 8, color: p.e.color, speed: 3, size: 0.4, life: 0.25 });
          this.killProjectile(p);
        }
      }
    }
  }

  clampAlongRay(ctx, max) {
    const d = ctx.point.distanceTo(ctx.pos);
    if (d <= max) return ctx.point.clone();
    return ctx.pos.clone().addScaledVector(ctx.dir, max);
  }

  // ---------- zone ----------
  spawnZone(e, ctx) {
    if (this.zones.length >= LIMITS.zones) this.removeZone(this.zones[0]);
    const pos = this.place(e, ctx, true);
    const group = new THREE.Group();
    group.position.set(pos.x, pos.y + 0.18, pos.z);
    const col = new THREE.Color(e.color);
    const disc = new THREE.Mesh(this.zoneGeo, new THREE.MeshBasicMaterial({ color: col.clone().multiplyScalar(0.9), transparent: true, opacity: 0, blending: THREE.AdditiveBlending, depthWrite: false }));
    const ring = new THREE.Mesh(this.zoneRingGeo, new THREE.MeshBasicMaterial({ color: col.clone().multiplyScalar(2.5), transparent: true, opacity: 0, blending: THREE.AdditiveBlending, depthWrite: false, side: THREE.DoubleSide }));
    const inner = new THREE.Mesh(this.zoneRingGeo, ring.material);
    inner.scale.setScalar(0.55);
    group.add(disc, ring, inner);
    disc.scale.setScalar(e.radius); ring.scale.setScalar(e.radius);
    inner.scale.setScalar(e.radius * 0.55);
    this.scene.add(group);
    const z = { e, ctx, pos, group, disc, ring, inner, t: 0, tick: 0, light: this.game.vfx.claimLight(null, e.color, 5, e.radius * 2.5) };
    if (z.light) { z.light.userData.owner = z; z.light.position.set(pos.x, pos.y + 1.5, pos.z); }
    this.zones.push(z);
    this.game.audio.whoosh(pos);
  }

  removeZone(z) {
    this.scene.remove(z.group);
    z.disc.material.dispose(); z.ring.material.dispose();
    this.game.vfx.releaseLight(z.light);
    const i = this.zones.indexOf(z);
    if (i >= 0) this.zones.splice(i, 1);
  }

  updateZone(z, dt) {
    const e = z.e;
    z.t += dt;
    if (z.t >= e.duration) { this.removeZone(z); return; }
    const fadeIn = Math.min(1, z.t * 4), fadeOut = Math.min(1, (e.duration - z.t) * 3);
    const f = fadeIn * fadeOut;
    z.disc.material.opacity = 0.22 * f;
    z.ring.material.opacity = 0.9 * f;
    z.inner.rotation.y += dt * (e.pull ? Math.sign(e.pull) * 2.5 : 0.6);
    z.ring.rotation.y -= dt * 0.4;
    // particles
    const R = e.radius;
    const n = Math.ceil(R * 1.2);
    for (let i = 0; i < n; i++) {
      const a = Math.random() * Math.PI * 2, r = Math.sqrt(Math.random()) * R;
      const px = z.pos.x + Math.cos(a) * r, pz = z.pos.z + Math.sin(a) * r;
      let vx = 0, vz = 0;
      if (e.pull) { const k = e.pull > 0 ? -1 : 1; vx = Math.cos(a) * k * 2 - Math.sin(a) * 2; vz = Math.sin(a) * k * 2 + Math.cos(a) * 2; }
      this.game.vfx.puff({ x: px, y: z.pos.y + 0.1, z: pz }, Math.random() < 0.6 ? e.color : z.ctx.spell.colors[1], rand(0.4, 0.9), rand(0.5, 1.1), { x: vx, y: rand(0.8, 2.5) + e.lift * 0.3, z: vz });
    }
    z.tick -= dt;
    const tick = z.tick <= 0;
    if (tick) z.tick = 0.25;
    for (const a of this.game.actors) {
      if (!a.alive) continue;
      const dx = z.pos.x - a.pos.x, dz = z.pos.z - a.pos.z;
      const d = Math.hypot(dx, dz);
      if (d > R + a.radius || a.pos.y - z.pos.y > 3 + e.lift * 0.4 || a.pos.y < z.pos.y - 1.5) continue;
      if (a.team !== z.ctx.team) {
        if (e.pull && d > 0.3) {
          const k = (e.pull * 1.1 * dt) / Math.max(0.6, d / R + 0.4);
          a.vel.x += (dx / d) * k; a.vel.z += (dz / d) * k;
        }
        if (e.lift) { a.vel.y = Math.min(e.lift * 0.6, a.vel.y + e.lift * dt * 3); a.onGround = false; }
        if (tick) {
          if (e.dps > 0) a.takeDamage(e.dps * 0.25, z.ctx.caster, { color: e.color });
          if (e.status) a.applyStatus(e.status, z.ctx.caster);
        }
      } else if (tick && e.heal > 0) a.heal(e.heal * 0.25);
    }
    if (e.pull) {
      for (const p of this.projectiles) {
        if (p.dead || p.team === z.ctx.team) continue;
        const to = new THREE.Vector3(z.pos.x - p.pos.x, z.pos.y + 1 - p.pos.y, z.pos.z - p.pos.z);
        const d = to.length();
        if (d > R * 1.2) continue;
        p.vel.addScaledVector(to.normalize(), e.pull * dt * 1.5);
      }
    }
  }

  // ---------- chain lightning ----------
  chain(e, ctx) {
    const g = this.game;
    const hitSet = new Set();
    if (ctx.hitActor) hitSet.add(ctx.hitActor);
    const pts = [ctx.pos.clone()];
    const targets = [];
    let first = null;
    if (ctx.root) {
      first = ctx.target && ctx.target.alive ? ctx.target : null;
      if (!first) {
        // closest enemy to the aim ray
        let best = 0.93;
        for (const a of this.enemiesOf(ctx.team)) {
          const to = a.center.sub(ctx.pos);
          const d = to.length();
          if (d > e.range * 3) continue;
          const dot = to.normalize().dot(ctx.dir);
          if (dot > best && g.physics.lineOfSight(ctx.pos, a.center)) { best = dot; first = a; }
        }
      }
    } else first = this.nearestEnemy(ctx.team, ctx.pos, e.range, hitSet);
    let cur = first;
    while (cur && targets.length < e.jumps) {
      targets.push(cur);
      hitSet.add(cur);
      pts.push(cur.center);
      cur = this.nearestEnemy(ctx.team, cur.center, e.range, hitSet);
    }
    if (!targets.length) {
      pts.push(ctx.root ? this.clampAlongRay(ctx, e.range * 2) : ctx.pos.clone().addScaledVector(ctx.dir, e.range * 0.5));
    }
    for (let i = 0; i + 1 < pts.length; i++) this.addArc(pts[i], pts[i + 1], e.color, ctx.spell.colors[1]);
    g.audio.zap(ctx.pos);
    targets.forEach((a, i) => {
      const dmg = e.damage * Math.pow(0.85, i);
      if (dmg > 0) a.takeDamage(dmg, ctx.caster, { color: e.color });
      if (e.status) a.applyStatus(e.status, ctx.caster);
      g.vfx.burst({ pos: a.center, count: 18, color: e.color, color2: '#ffffff', speed: 6, size: 0.5, life: 0.3 });
      g.vfx.flash(a.center, e.color, 12, 8, 0.2);
      if (e.onHit.length) this.runList(e.onHit, this.child(ctx, a.center, ctx.dir, a));
    });
  }

  addArc(a, b, color, color2) {
    const N = Math.max(6, Math.ceil(a.distanceTo(b) * 1.5));
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.BufferAttribute(new Float32Array((N + 1) * 3), 3));
    const line = new THREE.Line(geo, new THREE.LineBasicMaterial({ color: new THREE.Color(color).lerp(new THREE.Color('#fff'), 0.5).multiplyScalar(3), transparent: true, depthWrite: false }));
    line.frustumCulled = false;
    this.scene.add(line);
    this.arcs.push({ line, a: a.clone(), b: b.clone(), N, t: 0, dur: 0.35, regen: 0, color, color2 });
  }

  updateArc(arc, dt) {
    arc.t += dt;
    if (arc.t >= arc.dur) { this.scene.remove(arc.line); arc.line.geometry.dispose(); arc.line.material.dispose(); return false; }
    arc.regen -= dt;
    if (arc.regen <= 0) {
      arc.regen = 0.04;
      const pos = arc.line.geometry.attributes.position;
      const p = new THREE.Vector3();
      for (let i = 0; i <= arc.N; i++) {
        p.lerpVectors(arc.a, arc.b, i / arc.N);
        if (i > 0 && i < arc.N) { p.x += rand(-0.35, 0.35); p.y += rand(-0.35, 0.35); p.z += rand(-0.35, 0.35); }
        pos.setXYZ(i, p.x, p.y, p.z);
        if (Math.random() < 0.3) this.game.vfx.puff(p, Math.random() < 0.5 ? arc.color : arc.color2, 0.45, 0.2);
      }
      pos.needsUpdate = true;
    }
    arc.line.material.opacity = 1 - arc.t / arc.dur;
    return true;
  }

  // ---------- rain ----------
  rain(e, ctx) {
    const c = this.place(e, ctx, true);
    this.game.vfx.ring(new THREE.Vector3(c.x, c.y + 0.08, c.z), e.color, e.radius, Math.max(0.6, e.duration));
    const drop = {
      type: 'projectile', color: e.color, count: 1, spread: 0, speed: e.speed, size: e.size, damage: e.damage, gravity: 0.3,
      homing: 0, bounces: 0, pierce: false, lifetime: 4, knockback: 3, path: 'straight', shape: e.shape, trail: true,
      status: e.status, onHit: e.onHit, onExpire: [], delay: 0, repeat: 1, interval: 0,
    };
    for (let i = 0; i < e.count; i++) {
      const t = (e.count === 1 ? 0 : i / (e.count - 1)) * e.duration + rand(0, 0.05);
      this.timers.push({ t, go: () => {
        const a = Math.random() * Math.PI * 2, r = Math.sqrt(Math.random()) * e.radius;
        const start = new THREE.Vector3(c.x + Math.cos(a) * r + rand(-2, 2), c.y + rand(16, 22), c.z + Math.sin(a) * r + rand(-2, 2));
        const target = new THREE.Vector3(c.x + Math.cos(a) * r, c.y, c.z + Math.sin(a) * r);
        const dir = target.sub(start).normalize();
        this.addProjectile(drop, ctx, start, dir);
      } });
    }
  }

  // ---------- walls ----------
  spawnWall(e, ctx) {
    const c = ctx.caster;
    const facing = new THREE.Vector3(ctx.dir.x, 0, ctx.dir.z);
    if (facing.lengthSq() < 1e-4) facing.set(0, 0, -1);
    facing.normalize();
    let center;
    if (e.at === 'self') {
      center = c.pos.clone();
      if (e.shape === 'line') center.addScaledVector(facing, 2.6);
      center.y = this.game.physics.groundAt(center.x, center.z, c.pos.y + 0.5);
    } else center = this.place(e, ctx, true);
    if (e.shape === 'ring') {
      const R = Math.max(2.4, e.length / 2);
      const n = Math.max(6, Math.min(16, Math.round((2 * Math.PI * R) / 2.2)));
      const segLen = (2 * Math.PI * R) / n + 0.25;
      for (let i = 0; i < n; i++) {
        const a = (i / n) * Math.PI * 2;
        const x = center.x + Math.cos(a) * R, z = center.z + Math.sin(a) * R;
        // tangent direction yaw: length along local X
        this.addWallSegment(e, ctx, new THREE.Vector3(x, center.y, z), -a + Math.PI / 2, segLen);
      }
    } else {
      const yaw = Math.atan2(facing.x, facing.z);
      this.addWallSegment(e, ctx, center, yaw, e.length);
    }
    this.game.audio.rumble(center);
    this.game.vfx.shake = Math.min(2, this.game.vfx.shake + 0.25);
  }

  addWallSegment(e, ctx, pos, yaw, length) {
    if (this.walls.length >= LIMITS.walls) this.destroyWall(this.walls[0], true);
    const col = new THREE.Color(e.color);
    const SINK = 2; // extra stone below the ground so walls on slopes do not float
    const geo = new THREE.BoxGeometry(length, e.height + SINK, e.thickness, Math.max(1, Math.round(length / 1.5)), Math.max(1, Math.round(e.height / 1.5)), 1);
    geo.translate(0, -SINK / 2, 0);
    // jagged stone look
    const p = geo.attributes.position;
    for (let i = 0; i < p.count; i++) {
      if (p.getY(i) > e.height / 2 - 0.01) p.setY(i, p.getY(i) + rand(-0.15, 0.15));
      p.setZ(i, p.getZ(i) * rand(0.9, 1.1));
    }
    geo.computeVertexNormals();
    const mat = new THREE.MeshStandardMaterial({
      color: col.clone().lerp(new THREE.Color('#8a8490'), 0.35), emissive: col.clone().multiplyScalar(0.35),
      flatShading: true, roughness: 0.8,
    });
    const mesh = new THREE.Mesh(geo, mat);
    mesh.castShadow = true; mesh.receiveShadow = true;
    mesh.rotation.y = yaw;
    mesh.position.set(pos.x, pos.y - e.height / 2, pos.z);
    this.scene.add(mesh);
    const w = { e, ctx, mesh, hp: e.hp, t: 0, base: pos.y, dying: 0, tick: 0 };
    w.collider = this.game.physics.addBox({ x: pos.x, z: pos.z, y0: pos.y - 2.5, y1: pos.y + 0.01, hx: length / 2, hz: e.thickness / 2, yaw, wall: w });
    this.walls.push(w);
    this.game.vfx.burst({ pos: new THREE.Vector3(pos.x, pos.y + 0.2, pos.z), count: 10 + length * 3, color: '#9a8a78', color2: '#5a5048', speed: 4, size: 1.2, life: 0.8, additive: false, up: 3, spread: length * 0.5, gravity: 8 });
  }

  damageWall(w, dmg) {
    if (!w || w.dying || dmg <= 0) return;
    w.hp -= dmg;
    w.mesh.material.emissive.setScalar(0.6);
    w.flash = 0.08;
    if (w.hp <= 0) this.destroyWall(w);
  }

  destroyWall(w, instant = false) {
    if (w.dying && !instant) return;
    w.dying = instant ? 99 : 0.001;
    this.game.physics.remove(w.collider);
    const pos = w.mesh.position.clone(); pos.y = w.base + w.e.height * 0.5;
    this.game.vfx.burst({ pos, count: 30, color: '#9a8a78', color2: w.e.color, speed: 6, size: 1.2, life: 1, additive: false, gravity: 14, spread: 1.5 });
    if (instant) { this.scene.remove(w.mesh); w.mesh.geometry.dispose(); w.mesh.material.dispose(); this.walls.splice(this.walls.indexOf(w), 1); }
  }

  updateWall(w, dt) {
    const e = w.e;
    if (w.dying) {
      w.dying += dt;
      w.mesh.position.y -= dt * e.height * 2.5;
      if (w.dying > 0.5) { this.scene.remove(w.mesh); w.mesh.geometry.dispose(); w.mesh.material.dispose(); return false; }
      return true;
    }
    w.t += dt;
    const rise = Math.min(1, w.t / 0.3);
    const h = e.height * (1 - (1 - rise) * (1 - rise));
    w.mesh.position.y = w.base - e.height / 2 + h;
    w.collider.y1 = w.base + h;
    if (w.flash > 0) { w.flash -= dt; if (w.flash <= 0) w.mesh.material.emissive.copy(new THREE.Color(e.color).multiplyScalar(0.35)); }
    if (w.t >= e.duration) { this.destroyWall(w); return true; }
    if (e.dps > 0 || e.status) {
      w.tick -= dt;
      if (w.tick <= 0) {
        w.tick = 0.3;
        for (const a of this.game.actors) {
          if (!a.alive || a.team === w.ctx.team) continue;
          const f = this.game.physics.footprint(w.collider, a.pos.x, a.pos.z);
          if (f.dist < a.radius + 0.35 && a.pos.y < w.collider.y1 + 0.2) {
            if (e.dps) a.takeDamage(e.dps * 0.3, w.ctx.caster, { color: e.color });
            if (e.status) a.applyStatus(e.status, w.ctx.caster);
          }
        }
      }
    }
    return true;
  }

  // ---------- summons ----------
  // Browser stand-in for the native game's support spells: the caster gets the help.
  support(e, ctx) {
    const c = ctx.caster;
    switch (e.kind) {
      case 'haste': return this.buff({ ...e, stat: 'speed', amount: Math.min(1, e.amount / 40), duration: e.duration || 6 }, ctx);
      case 'aura': return this.buff({ ...e, stat: e.stat || 'regen', amount: Math.min(1, e.amount / 20), duration: e.duration || 8 }, ctx);
      case 'mana': c.mana = Math.min(c.maxMana || 100, c.mana + e.amount); return this.buff({ ...e, stat: 'manaRegen', amount: 0.2, duration: 1 }, ctx);
      case 'cleanse': if (c.statuses && c.statuses.clear) c.statuses.clear(); return this.heal({ ...e, amount: 5, duration: 0 }, ctx);
      default: return this.heal({ ...e, duration: 0 }, ctx);
    }
  }

  summon(e, ctx) {
    const c = ctx.caster;
    // creatures are a native-game kind: here they come as small turrets
    if (e.kind === 'creature') e = { ...e, kind: 'turret', size: 0.4, interval: 1.2, damage: 4 * e.level, fire: [] };
    for (let i = 0; i < e.count; i++) {
      if (this.summons.length >= LIMITS.summons) break;
      const group = new THREE.Group();
      const core = new THREE.Mesh(e.kind === 'turret' ? this.shapes.star : this.shapes.orb, this.mat(e.color, 2.6));
      core.scale.setScalar(e.kind === 'turret' ? Math.max(0.6, e.size * 1.6) : e.size);
      const glow = new THREE.Sprite(this.spriteMat(e.color));
      glow.scale.setScalar(e.kind === 'turret' ? 2.2 : Math.max(0.8, e.size * 3));
      group.add(core, glow);
      let ring = null;
      if (e.kind === 'turret') {
        ring = new THREE.Mesh(this.shapes.ring, this.mat(ctx.spell.colors[1], 2));
        ring.scale.setScalar(2.4);
        group.add(ring);
      }
      const s = { e, ctx, group, core, ring, t: 0, fireT: rand(0.2, 0.6), angle: (i / e.count) * Math.PI * 2, hitCd: new Map() };
      if (e.kind === 'turret') {
        let p = this.place(e, ctx, true);
        if (e.at === 'self' || e.count > 1) {
          const a = (i / e.count) * Math.PI * 2 + c.yaw;
          p = (e.at === 'self' ? c.pos.clone() : p).add(new THREE.Vector3(Math.cos(a) * 1.8, 0, Math.sin(a) * 1.8));
        }
        s.pos = new THREE.Vector3(p.x, p.y + 2.4, p.z);
        group.position.copy(s.pos);
      }
      this.scene.add(group);
      this.summons.push(s);
      this.game.vfx.burst({ pos: e.kind === 'turret' ? s.pos : c.center, count: 25, color: e.color, color2: ctx.spell.colors[1], speed: 4, size: 0.6, life: 0.5 });
    }
    this.game.audio.chime(c.center);
  }

  updateSummon(s, dt) {
    const e = s.e, c = s.ctx.caster;
    s.t += dt;
    if (s.t >= e.duration || (e.kind === 'orbiter' && !c.alive)) {
      this.scene.remove(s.group);
      this.game.vfx.burst({ pos: s.group.position, count: 15, color: e.color, speed: 3, size: 0.5, life: 0.4 });
      return false;
    }
    const pulse = 1 + Math.sin(s.t * 6) * 0.1;
    s.core.rotation.y += dt * 2;
    s.core.rotation.x += dt * 1.3;
    if (e.kind === 'turret') {
      s.ring.rotation.x = s.t * 1.7; s.ring.rotation.y = s.t * 1.1;
      s.group.position.y = s.pos.y + Math.sin(s.t * 2) * 0.2;
      s.group.scale.setScalar(pulse * Math.min(1, s.t * 3));
      s.fireT -= dt;
      if (s.fireT <= 0) {
        s.fireT = e.interval;
        const from = s.group.position.clone();
        const target = this.nearestEnemy(s.ctx.team, from, 40, null, (a) => this.game.physics.lineOfSight(from, a.center));
        if (target) {
          const aimAt = target.center.addScaledVector(target.vel, 0.25);
          const dir = aimAt.clone().sub(from).normalize();
          const cctx = { ...this.child(s.ctx, from, dir), point: aimAt, target };
          const fire = e.fire.length ? e.fire : [{ type: 'projectile', color: e.color, count: 1, spread: 0, speed: 35, size: 0.3, damage: e.damage || 6, gravity: 0, homing: 0, bounces: 0, pierce: false, lifetime: 3, knockback: 2, path: 'straight', shape: 'orb', trail: true, status: e.status, onHit: [], onExpire: [], delay: 0, repeat: 1, interval: 0 }];
          this.runList(fire, cctx);
          this.game.vfx.burst({ pos: from, count: 8, color: e.color, speed: 3, size: 0.4, life: 0.2, dir, cone: 0.4 });
        }
      }
    } else {
      // orbiter
      s.angle += dt * 3.2;
      const R = 1.7 + e.size;
      const ctr = c.center;
      s.group.position.set(ctr.x + Math.cos(s.angle) * R, ctr.y + Math.sin(s.angle * 2) * 0.3, ctr.z + Math.sin(s.angle) * R);
      if (Math.random() < 0.6) this.game.vfx.puff(s.group.position, e.color, e.size * 1.6, 0.3);
      for (const [k, v] of s.hitCd) { if (v - dt <= 0) s.hitCd.delete(k); else s.hitCd.set(k, v - dt); }
      for (const a of this.game.actors) {
        if (!a.alive || a.team === s.ctx.team || s.hitCd.has(a)) continue;
        if (distToActor(s.group.position, a) < a.radius + e.size + 0.2) {
          if (e.damage) a.takeDamage(e.damage, c, { color: e.color });
          if (e.status) a.applyStatus(e.status, c);
          a.knockback(a.center.sub(ctr).normalize(), 4);
          s.hitCd.set(a, 0.6);
          this.game.audio.hit(s.group.position);
        }
      }
      for (const p of this.projectiles) {
        if (!p.dead && p.team !== s.ctx.team && p.pos.distanceTo(s.group.position) < e.size + 0.4 + p.e.size * 0.5) {
          this.game.vfx.burst({ pos: p.pos, count: 10, color: e.color, speed: 4, size: 0.5, life: 0.25 });
          this.killProjectile(p);
        }
      }
    }
    return true;
  }

  // ---------- self effects ----------
  heal(e, ctx) {
    const c = ctx.caster;
    if (e.duration > 0) { c.hotLeft += e.amount; c.hotRate = e.amount / e.duration; } else c.heal(e.amount);
    this.game.vfx.burst({ pos: c.center, count: 40, color: e.color, color2: '#c0ffc8', speed: 2, size: 0.6, life: 1, up: 2.5, spread: 1 });
    this.game.vfx.ring(c.pos.clone().setY(c.pos.y + 0.1), e.color, 2.2, 0.6);
    this.game.audio.chime(c.center);
  }

  shield(e, ctx) {
    const c = ctx.caster;
    c.shield = Math.max(c.shield, e.amount);
    c.shieldTime = Math.max(c.shieldTime, e.duration);
    c.shieldReflect = c.shieldReflect || e.reflect;
    this.game.vfx.shell(c.center, e.reflect ? '#ffe08a' : e.color, 1.8, 0.5, 0.5);
    this.game.audio.chime(c.center);
  }

  blink(e, ctx) {
    const c = ctx.caster;
    const start = c.center;
    const fwd = new THREE.Vector3(ctx.dir.x, 0, ctx.dir.z);
    if (c.forward) c.forward(fwd); // player: use look direction
    fwd.y = 0;
    if (fwd.lengthSq() < 1e-4) fwd.set(0, 0, -1);
    fwd.normalize();
    let dir;
    switch (e.direction) {
      case 'back': dir = fwd.clone().negate(); break;
      case 'up': c.vel.y = 10 + e.distance * 0.6; c.onGround = false; dir = null; break;
      case 'random': { const a = Math.random() * Math.PI * 2; dir = new THREE.Vector3(Math.cos(a), 0, Math.sin(a)); break; }
      case 'aim': {
        const t = ctx.point.clone();
        const h = new THREE.Vector3(t.x - c.pos.x, 0, t.z - c.pos.z);
        const d = Math.min(e.distance, h.length());
        dir = h.normalize();
        this.moveBlink(c, dir, d);
        dir = null;
        break;
      }
      default: dir = fwd;
    }
    if (dir) this.moveBlink(c, dir, e.distance);
    const end = c.center;
    this.game.vfx.burst({ pos: start, count: 40, color: e.color, color2: ctx.spell.colors[1], speed: 4, size: 0.7, life: 0.5 });
    this.game.vfx.burst({ pos: end, count: 40, color: e.color, color2: ctx.spell.colors[1], speed: 4, size: 0.7, life: 0.5 });
    this.game.vfx.flash(end, e.color, 10, 8, 0.3);
    this.game.audio.whoosh(end);
    // a streak between
    if (start.distanceTo(end) > 1) this.addArc(start, end, e.color, ctx.spell.colors[1]);
  }

  moveBlink(c, dir, dist) {
    const ph = this.game.physics;
    const probe = { pos: c.pos.clone(), vel: new THREE.Vector3(), radius: c.radius, height: c.height };
    let last = c.pos.clone();
    for (let t = 0.5; t <= dist; t += 0.5) {
      probe.pos.copy(c.pos).addScaledVector(dir, t);
      if (!inBounds(probe.pos, 1)) break;
      let blocked = false;
      const px = probe.pos.x, pz = probe.pos.z, rr = c.radius + 0.5;
      for (const col of ph.query(px - rr, pz - rr, px + rr, pz + rr)) {
        if (col.noActor || probe.pos.y >= col.y1 - 0.45 || probe.pos.y + c.height <= col.y0) continue;
        if (ph.footprint(col, probe.pos.x, probe.pos.z).dist < c.radius) { blocked = true; break; }
      }
      if (blocked) {
        // allow hopping onto low things
        continue;
      }
      last = probe.pos.clone();
    }
    c.pos.copy(last);
    c.pos.y = Math.max(c.pos.y, ph.groundAt(c.pos.x, c.pos.z, c.pos.y + 0.5));
    c.vel.x *= 0.2; c.vel.z *= 0.2;
  }

  buff(e, ctx) {
    const c = ctx.caster;
    c.addBuff(e.stat, e.amount, e.duration);
    for (let i = 0; i < 30; i++) {
      const a = (i / 30) * Math.PI * 4;
      this.game.vfx.puff({ x: c.pos.x + Math.cos(a) * 0.8, y: c.pos.y + i * 0.06, z: c.pos.z + Math.sin(a) * 0.8 }, e.color, 0.6, 0.7, { x: 0, y: 1.5, z: 0 });
    }
    this.game.audio.chime(c.center);
  }

  // A simple version of the native game's light spells: a pooled light and a glow burst where it is cast.
  light(e, ctx) {
    const c = ctx.caster;
    const pos = e.at === 'aim' && e.kind !== 'halo' && e.kind !== 'spot'
      ? this.place(e, ctx, true).clone().add(new THREE.Vector3(0, e.kind === 'flare' ? 10 : 2.5, 0))
      : c.center.clone().add(new THREE.Vector3(0, 1, 0));
    const l = this.game.vfx.claimLight(null, e.color, Math.min(6, e.energy * 2), e.radius);
    if (l) l.position.copy(pos);
    this.game.vfx.burst({ pos, count: 16, color: e.color, color2: ctx.spell.colors[1], speed: 2, size: 0.5, life: 0.6 });
    this.timers.push({ t: Math.min(e.duration, 30), go: () => this.game.vfx.releaseLight(l) });
  }

  // ---------- tick ----------
  update(dt) {
    for (let i = this.timers.length - 1; i >= 0; i--) {
      const t = this.timers[i];
      t.t -= dt;
      if (t.t <= 0) { this.timers.splice(i, 1); t.go(); }
    }
    const n = this.projectiles.length;
    for (let i = 0; i < n; i++) {
      const p = this.projectiles[i];
      if (!p.dead) this.updateProjectile(p, dt);
    }
    this.projectiles = this.projectiles.filter((p) => !p.dead);
    this.beams = this.beams.filter((b) => this.updateBeam(b, dt));
    for (const z of [...this.zones]) this.updateZone(z, dt);
    this.walls = this.walls.filter((w) => this.updateWall(w, dt));
    this.summons = this.summons.filter((s) => this.updateSummon(s, dt));
    this.arcs = this.arcs.filter((a) => this.updateArc(a, dt));
    for (const a of this.game.actors) if (a.channeling > 0) a.channeling -= dt;
  }
}
