import * as THREE from 'three';
import { GRAVITY } from './physics.js';
import { WATER_Y } from './terrain.js';

let nextId = 1;

export const STATUS_ICONS = {
  burn: '🔥', poison: '☠', freeze: '❄', slow: '🐌', stun: '💫', levitate: '🪶', blind: '👁', shrink: '🐭', weaken: '💔',
};

// Shared state and rules for the player and enemy wizards.
export class Actor {
  constructor(game, { team, maxHp = 100, pos = new THREE.Vector3() }) {
    this.id = nextId++;
    this.game = game;
    this.team = team;
    this.pos = pos.clone();
    this.vel = new THREE.Vector3();
    this.yaw = 0;
    this.pitch = 0;
    this.radius = 0.45;
    this.height = 1.8;
    this.scale = 1;
    this.maxHp = maxHp;
    this.hp = maxHp;
    this.maxMana = 100;
    this.mana = 100;
    this.manaRegen = 14;
    this.shield = 0;
    this.shieldTime = 0;
    this.shieldReflect = false;
    this.statuses = new Map();
    this.buffs = new Map();
    this.cooldowns = new Map();
    this.onGround = false;
    this.alive = true;
    this.channeling = 0;
    this.lastHitBy = null;
    this.dotAcc = 0;
    this.hotLeft = 0; this.hotRate = 0;
    this.invuln = 0;
  }

  get center() { return new THREE.Vector3(this.pos.x, this.pos.y + this.height * 0.55 * this.scale, this.pos.z); }
  get eye() { return new THREE.Vector3(this.pos.x, this.pos.y + this.height * 0.92 * this.scale, this.pos.z); }

  buff(stat) { const b = this.buffs.get(stat); return b ? b.amount : 0; }
  status(t) { return this.statuses.get(t); }

  canAct() { return this.alive && !this.statuses.has('stun') && !this.statuses.has('freeze'); }

  speedMul() {
    let m = 1 + this.buff('speed');
    const s = this.statuses.get('slow');
    if (s) m *= 1 - 0.65 * s.strength;
    if (this.statuses.has('freeze') || this.statuses.has('stun')) m = 0;
    if (this.channeling > 0) m *= 0.65;
    if (this.swimming) m *= 0.55;
    return m;
  }

  damageMul() {
    let m = 1 + this.buff('damage');
    const w = this.statuses.get('weaken');
    if (w) m *= 1 - 0.5 * w.strength;
    const s = this.statuses.get('shrink');
    if (s) m *= 1 - 0.4 * s.strength;
    return m;
  }

  // Returns real damage dealt.
  takeDamage(amount, source = null, { color = '#ffffff', silent = false } = {}) {
    if (!this.alive || amount <= 0 || this.invuln > 0) return 0;
    if (source && source !== this) amount *= source.damageMul ? source.damageMul() : 1;
    const shrink = this.statuses.get('shrink');
    if (shrink) amount *= 1 + 0.3 * shrink.strength; // small things squish easily
    let dealt = amount;
    if (this.shield > 0) {
      const absorbed = Math.min(this.shield, amount);
      this.shield -= absorbed;
      dealt -= absorbed;
      if (absorbed > 0) this.game.vfx.burst({ pos: this.center, count: 6, color: '#8fd8ff', speed: 3, size: 0.6, life: 0.3 });
    }
    if (dealt > 0) {
      this.hp -= dealt;
      this.onHurt(dealt, source);
    }
    if (source && source !== this && source.alive) {
      const ls = source.buff('lifesteal');
      if (ls > 0) source.heal(amount * ls * 0.5, true);
      this.lastHitBy = source;
    }
    if (!silent) this.game.ui.damageNumber(this.center.add(new THREE.Vector3(0, 0.6, 0)), amount, color, this);
    if (this.hp <= 0) { this.hp = 0; this.die(source); }
    return amount;
  }

  heal(n, silent = false) {
    if (!this.alive || n <= 0) return;
    const before = this.hp;
    this.hp = Math.min(this.maxHp, this.hp + n);
    if (!silent && this.hp - before >= 1) this.game.ui.damageNumber(this.center.add(new THREE.Vector3(0, 0.7, 0)), this.hp - before, '#6dff8a', this, true);
  }

  applyStatus(s, source) {
    if (!s || !this.alive) return;
    const cur = this.statuses.get(s.type);
    const dur = s.type === 'freeze' || s.type === 'stun' ? Math.min(s.duration, 3) : s.duration;
    if (cur) {
      cur.time = Math.max(cur.time, dur);
      cur.strength = Math.max(cur.strength, s.strength);
      cur.source = source;
    } else {
      this.statuses.set(s.type, { time: dur, strength: s.strength, source });
      this.onStatus(s.type);
    }
  }

  knockback(dir, force) {
    if (!this.alive || !force) return;
    const k = force / (this.statuses.has('shrink') ? 0.6 : 1);
    this.vel.x += dir.x * k;
    this.vel.z += dir.z * k;
    this.vel.y += Math.max(dir.y * k, Math.abs(k) * 0.35);
    this.onGround = false;
  }

  addBuff(stat, amount, duration) {
    this.buffs.set(stat, { amount, time: duration });
  }

  updateCommon(dt) {
    if (!this.alive) return;
    this.invuln = Math.max(0, this.invuln - dt);
    // regen
    this.mana = Math.min(this.maxMana, this.mana + this.manaRegen * (1 + this.buff('manaRegen')) * dt);
    const regen = this.buff('regen');
    if (regen > 0) this.heal(regen * 8 * dt, true);
    if (this.hotLeft > 0) { const h = Math.min(this.hotLeft, this.hotRate * dt); this.hotLeft -= h; this.heal(h, true); }
    if (this.shieldTime > 0) { this.shieldTime -= dt; if (this.shieldTime <= 0) { this.shield = 0; this.shieldReflect = false; } }
    for (const [k, v] of this.cooldowns) { const t = v - dt; if (t <= 0) this.cooldowns.delete(k); else this.cooldowns.set(k, t); }
    for (const [k, b] of this.buffs) { b.time -= dt; if (b.time <= 0) this.buffs.delete(k); }
    // statuses
    this.dotAcc += dt;
    const tick = this.dotAcc >= 0.5;
    if (tick) this.dotAcc -= 0.5;
    for (const [type, s] of this.statuses) {
      s.time -= dt;
      if (tick && (type === 'burn' || type === 'poison')) {
        const dps = (type === 'burn' ? 7 : 5) * (0.5 + s.strength);
        this.takeDamage(dps * 0.5, s.source, { color: type === 'burn' ? '#ff9a40' : '#9aff40' });
        if (!this.alive) return;
      }
      if (type === 'burn' && Math.random() < 0.5) {
        this.game.vfx.puff(this.center.add(new THREE.Vector3((Math.random() - 0.5) * 0.6, (Math.random() - 0.3) * 1.2, (Math.random() - 0.5) * 0.6)), '#ff7020', 0.7, 0.5, { x: 0, y: 2, z: 0 });
      }
      if (type === 'poison' && Math.random() < 0.3) {
        this.game.vfx.puff(this.center, '#7aff3a', 0.6, 0.6, { x: (Math.random() - 0.5), y: 1, z: (Math.random() - 0.5) });
      }
      if (type === 'levitate') {
        this.vel.y = Math.max(this.vel.y, 2.5 * (0.6 + s.strength) * (s.time > 0.3 ? 1 : 0));
      }
      if (s.time <= 0) { this.statuses.delete(type); this.onStatusEnd(type); }
    }
    const shrink = this.statuses.get('shrink');
    const targetScale = shrink ? 1 - 0.5 * shrink.strength : 1;
    this.scale += (targetScale - this.scale) * Math.min(1, dt * 6);
  }

  // Integrate gravity + velocity and resolve collisions.
  integrate(dt, wishVel = null, accel = 50) {
    const g = this.statuses.has('levitate') ? GRAVITY * 0.15 : GRAVITY;
    if (wishVel) {
      const k = Math.min(1, (this.onGround ? accel : accel * 0.25) * dt / 10);
      this.vel.x += (wishVel.x - this.vel.x) * k;
      this.vel.z += (wishVel.z - this.vel.z) * k;
    } else if (this.onGround) {
      this.vel.x *= Math.max(0, 1 - 8 * dt);
      this.vel.z *= Math.max(0, 1 - 8 * dt);
    }
    this.vel.y -= g * dt;
    this.pos.addScaledVector(this.vel, dt);
    let support = this.game.physics.resolveActor(this);
    // deep water: you float and wade slowly instead of sinking
    this.swimming = support < WATER_Y - 0.6 && this.pos.y < WATER_Y - 0.3;
    if (support < WATER_Y - 1.25) support = WATER_Y - 1.25;
    if (this.swimming && Math.random() < Math.min(1, Math.hypot(this.vel.x, this.vel.z) * dt * 3)) {
      this.game.vfx.puff({ x: this.pos.x + (Math.random() - 0.5), y: WATER_Y + 0.05, z: this.pos.z + (Math.random() - 0.5) }, '#dff4ff', 0.5, 0.5, { x: 0, y: 0.8, z: 0 });
    }
    if (this.pos.y <= support) {
      this.pos.y = support;
      if (this.vel.y < 0) this.vel.y = 0;
      this.onGround = true;
    } else {
      this.onGround = this.pos.y - support < 0.05;
    }
    if (this.pos.y > 40) { this.pos.y = 40; this.vel.y = Math.min(0, this.vel.y); }
  }

  die(source) {
    this.alive = false;
    this.statuses.clear();
    this.onDeath(source);
  }

  onHurt() {}
  onStatus() {}
  onStatusEnd() {}
  onDeath() {}
}
