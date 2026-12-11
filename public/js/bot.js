import * as THREE from 'three';
import { Actor } from './actor.js';
import { makeWizard, Nameplate } from './models.js';
import { PRESETS, DEFENSIVE, wizardName } from './presets.js';

const ROBES = [
  ['#8c2f3a', '#5a1d24', '#ff5040'], ['#2f6b3a', '#1d4a24', '#60ff70'], ['#2f3f8c', '#1d245a', '#60a0ff'],
  ['#6b2f8c', '#3d1d5a', '#d060ff'], ['#8c6b2f', '#5a3d1d', '#ffc040'], ['#333344', '#16161f', '#ff2bd6'],
];
const rand = (a, b) => a + Math.random() * (b - a);

export class Bot extends Actor {
  constructor(game, { pos, tier = 0, kit = [], dummy = false, boss = false }) {
    const hp = dummy ? 250 : boss ? 220 + tier * 30 : 55 + tier * 12;
    super(game, { team: 'enemy', maxHp: hp, pos });
    this.dummy = dummy;
    this.boss = boss;
    this.tier = tier;
    this.kit = kit.map((k) => PRESETS[k]).filter(Boolean);
    const look = dummy ? ['#c9a35a', '#7a5a2a', '#ffd060'] : ROBES[Math.floor(Math.random() * ROBES.length)];
    const { group, parts } = makeWizard({ robe: look[0], hat: look[1], orb: look[2], dummy, beard: boss ? '#b0b0ff' : '#e8e8e8' });
    this.mesh = group;
    this.parts = parts;
    if (boss) { this.scaleBase = 1.45; this.radius = 0.6; } else this.scaleBase = 1;
    this.mesh.scale.setScalar(this.scaleBase);
    this.height = 1.8 * this.scaleBase;
    game.scene.add(this.mesh);
    this.name = dummy ? 'Training Dummy' : boss ? `Archmage ${wizardName()}` : wizardName();
    this.plate = new Nameplate(this.name, boss ? '#ff9a40' : dummy ? '#e0d0a0' : '#ffffff');
    game.scene.add(this.plate.sprite);
    this.orbColor = new THREE.Color(look[2]);
    // AI
    this.manaRegen = 10 + tier * 2;
    this.skill = Math.min(0.9, 0.35 + tier * 0.1 + (boss ? 0.2 : 0));
    this.castT = rand(1.5, 3);
    this.strafe = Math.random() < 0.5 ? 1 : -1;
    this.strafeT = rand(1, 2.5);
    this.range = rand(11, 20);
    this.losT = 0;
    this.hasLos = true;
    this.dodgeT = 0;
    this.dodgeDir = new THREE.Vector3();
    this.windup = 0;
    this.pending = null;
    this.deadT = 0;
    this.removeMe = false;
    this.anim = Math.random() * 10;
    this.stuckT = 0;
    this.shoutT = 0;
    this.iceBlock = null;
    this.bubble = null;
  }

  handPos() {
    const v = new THREE.Vector3();
    this.parts.orb.getWorldPosition(v);
    return v;
  }

  getAim() {
    const target = this.game.player;
    const origin = this.handPos();
    const tc = target.center;
    const first = this.pending?.effects?.find((e) => e.type === 'projectile');
    const dist = origin.distanceTo(tc);
    let lead = 0;
    if (first) lead = (dist / first.speed) * this.skill;
    const point = tc.clone().addScaledVector(new THREE.Vector3(target.vel.x, target.vel.y * 0.3, target.vel.z), lead);
    let err = (1 - this.skill) * 0.09 * dist + 0.3;
    if (this.statuses.has('blind')) err *= 4;
    point.x += rand(-err, err); point.y += rand(-err, err) * 0.5; point.z += rand(-err, err);
    if (first && first.gravity > 0) point.y += first.gravity * dist * dist * 0.012; // lob compensation
    const dir = point.clone().sub(origin).normalize();
    return { origin, dir, point, target, eye: this.eye, fwd: dir };
  }

  pickSpell() {
    const hurt = this.hp < this.maxHp * 0.45;
    const options = this.kit.filter((s) => !this.cooldowns.has(s.name) && s.manaCost <= this.mana);
    if (!options.length) return null;
    const def = options.filter((s) => DEFENSIVE.has(Object.keys(PRESETS).find((k) => PRESETS[k] === s)));
    if (hurt && def.length && Math.random() < 0.6) return def[Math.floor(Math.random() * def.length)];
    const off = options.filter((s) => !def.includes(s));
    const pool = off.length ? off : options;
    return pool[Math.floor(Math.random() * pool.length)];
  }

  update(dt) {
    const g = this.game;
    if (!this.alive) {
      this.deadT += dt;
      this.mesh.rotation.x = Math.min(Math.PI / 2, this.deadT * 4) * -1;
      this.mesh.position.y = this.pos.y - Math.max(0, this.deadT - 1.2) * 0.8;
      this.plate.sprite.visible = false;
      if (this.deadT > 2.6) this.removeMe = true;
      return;
    }
    this.updateCommon(dt);
    if (!this.alive) return;
    const player = g.player;
    const toP = new THREE.Vector3(player.pos.x - this.pos.x, 0, player.pos.z - this.pos.z);
    const dist = toP.length();
    toP.divideScalar(dist || 1);
    const wish = new THREE.Vector3();

    if (!this.dummy && player.alive && this.canAct()) {
      this.losT -= dt;
      if (this.losT <= 0) {
        this.losT = 0.3;
        this.hasLos = g.physics.lineOfSight(this.eye, player.center);
      }
      // movement
      this.strafeT -= dt;
      if (this.strafeT <= 0) { this.strafe *= -1; this.strafeT = rand(0.8, 2.6); }
      const side = new THREE.Vector3(-toP.z, 0, toP.x).multiplyScalar(this.strafe);
      if (!this.hasLos) wish.add(toP).addScaledVector(side, 0.6);
      else if (dist > this.range + 4) wish.add(toP).addScaledVector(side, 0.4);
      else if (dist < this.range - 5) wish.sub(toP).addScaledVector(side, 0.6);
      else wish.add(side);
      // dodge
      this.dodgeT -= dt;
      if (this.dodgeT <= 0) {
        this.dodgeT = 0.2;
        for (const p of g.spells.projectiles) {
          if (p.team === this.team) continue;
          const rel = new THREE.Vector3().subVectors(this.center, p.pos);
          const d = rel.length();
          if (d > 9 || d < 0.5) continue;
          const v = p.vel.clone().normalize();
          if (rel.dot(v) / d < 0.85) continue;
          if (Math.random() < this.skill * 0.8) {
            this.dodgeDir.set(-v.z, 0, v.x).multiplyScalar(Math.random() < 0.5 ? 1 : -1);
            this.dodgeT = 0.5;
            if (Math.random() < 0.3 && this.onGround) this.vel.y = 8;
          }
          break;
        }
      }
      if (this.dodgeT > 0.25 && this.dodgeDir.lengthSq() > 0) wish.copy(this.dodgeDir);
      else this.dodgeDir.set(0, 0, 0);
      if (wish.lengthSq() > 0) wish.normalize().multiplyScalar(5.2 * this.speedMul() * (this.boss ? 0.85 : 1));
      // jump when stuck
      const hs = Math.hypot(this.vel.x, this.vel.z);
      this.stuckT = hs < 1 && wish.lengthSq() > 1 ? this.stuckT + dt : 0;
      if ((this.stuckT > 0.4 || Math.random() < 0.002) && this.onGround) { this.vel.y = 8.2; this.stuckT = 0; }

      // casting
      if (this.windup > 0) {
        this.windup -= dt;
        if (this.windup <= 0 && this.pending) {
          const s = this.pending;
          if (s.manaCost <= this.mana && this.canAct()) {
            this.mana -= s.manaCost;
            this.cooldowns.set(s.name, s.cooldown + 1);
            g.spells.cast(this, s);
          }
          this.pending = null;
          this.plate.shout = '';
        }
      } else {
        this.castT -= dt;
        if (this.castT <= 0 && this.hasLos && dist < 45) {
          const s = this.pickSpell();
          if (s) {
            this.pending = s;
            this.windup = this.boss ? 0.45 : 0.75 - this.tier * 0.05;
            this.plate.shout = s.name;
            if (dist < 30) g.audio.shout(s.name, this.boss ? 0.6 : rand(0.8, 1.5));
          }
          this.castT = rand(1.4, 3.2) / (1 + this.tier * 0.15) * (this.boss ? 0.7 : 1);
        }
      }
    }
    this.integrate(dt, wish.lengthSq() > 0 ? wish : null, 40);

    // face the player
    if (!this.dummy && player.alive) {
      const targetYaw = Math.atan2(-toP.x, -toP.z);
      let d = targetYaw - this.yaw;
      while (d > Math.PI) d -= Math.PI * 2;
      while (d < -Math.PI) d += Math.PI * 2;
      if (this.canAct()) this.yaw += d * Math.min(1, dt * 8);
    }
    this.animate(dt);
  }

  animate(dt) {
    this.anim += dt * (this.canAct() ? 1 : 0);
    const m = this.mesh;
    m.position.copy(this.pos);
    m.rotation.set(0, this.yaw, 0);
    m.scale.setScalar(this.scaleBase * this.scale);
    const moving = Math.hypot(this.vel.x, this.vel.z);
    this.parts.body.position.y = Math.abs(Math.sin(this.anim * 9)) * 0.06 * Math.min(1, moving / 4);
    this.parts.body.rotation.z = Math.sin(this.anim * 4.5) * 0.04 * Math.min(1, moving / 4);
    this.parts.hat.rotation.z = Math.sin(this.anim * 3) * 0.06;
    const w = this.windup > 0;
    this.parts.arm.rotation.x = w ? -1.2 - Math.sin(this.anim * 30) * 0.1 : -0.1 + Math.sin(this.anim * 2) * 0.05;
    const glow = w ? 2 + Math.sin(this.anim * 25) : 0.6;
    const col = this.pending ? new THREE.Color(this.pending.colors[0]) : this.orbColor;
    this.parts.orbMat.color.copy(col).multiplyScalar(1 + glow);
    this.parts.glow.material.color.copy(col);
    this.parts.glow.scale.setScalar(w ? 1.4 : 0.7);
    if (w && Math.random() < 0.6) this.game.vfx.puff(this.handPos(), '#' + col.getHexString(), 0.5, 0.4);
    // nameplate
    this.plate.sprite.position.set(this.pos.x, this.pos.y + this.height * this.scale + 0.75, this.pos.z);
    const st = [...this.statuses.keys()].map((k) => ({ burn: '🔥', poison: '☠', freeze: '❄', slow: '🐌', stun: '💫', levitate: '🪶', blind: '👁', shrink: '🐭', weaken: '💔' }[k])).join('');
    this.plate.draw(this.hp, this.maxHp, this.shield, st);
    // shield bubble
    if (this.shield > 0) {
      if (!this.bubble) {
        this.bubble = new THREE.Mesh(new THREE.IcosahedronGeometry(1.2, 2), new THREE.MeshBasicMaterial({
          color: this.shieldReflect ? '#ffe08a' : '#7fc8ff', transparent: true, opacity: 0.22, blending: THREE.AdditiveBlending, depthWrite: false,
        }));
        this.game.scene.add(this.bubble);
      }
      this.bubble.position.copy(this.center);
      this.bubble.scale.setScalar(this.scaleBase * this.scale * (1 + Math.sin(this.anim * 6) * 0.03));
    } else if (this.bubble) { this.game.scene.remove(this.bubble); this.bubble = null; }
    if (this.iceBlock) { this.iceBlock.position.copy(this.center); this.iceBlock.scale.setScalar(this.scaleBase * this.scale); }
  }

  onStatus(type) {
    if (type === 'freeze' && !this.iceBlock) {
      this.iceBlock = new THREE.Mesh(new THREE.BoxGeometry(1.3, 2.2, 1.3), new THREE.MeshStandardMaterial({
        color: '#bfefff', transparent: true, opacity: 0.55, roughness: 0.1, flatShading: true, emissive: '#2a6a8a',
      }));
      this.game.scene.add(this.iceBlock);
      this.game.audio.freeze(this.center);
    }
    if ((type === 'stun' || type === 'freeze') && this.pending) { this.pending = null; this.windup = 0; this.plate.shout = ''; }
  }

  onStatusEnd(type) {
    if (type === 'freeze' && this.iceBlock) {
      this.game.vfx.burst({ pos: this.center, count: 30, color: '#bfefff', color2: '#ffffff', speed: 6, size: 0.6, life: 0.6, gravity: 10, additive: false });
      this.game.scene.remove(this.iceBlock);
      this.iceBlock = null;
    }
  }

  onHurt() {
    // flinch: interrupt small windups sometimes
    if (this.pending && Math.random() < 0.15) { this.pending = null; this.windup = 0; this.plate.shout = ''; }
    this.castT = Math.min(this.castT, 0.8);
  }

  onDeath(source) {
    if (this.iceBlock) { this.game.scene.remove(this.iceBlock); this.iceBlock = null; }
    if (this.bubble) { this.game.scene.remove(this.bubble); this.bubble = null; }
    this.game.vfx.burst({ pos: this.center, count: 60, color: '#' + this.orbColor.getHexString(), color2: '#ffffff', speed: 8, size: 1, life: 0.9 });
    this.game.onBotDeath(this, source);
  }

  dispose() {
    this.game.scene.remove(this.mesh);
    this.game.scene.remove(this.plate.sprite);
    if (this.iceBlock) this.game.scene.remove(this.iceBlock);
    if (this.bubble) this.game.scene.remove(this.bubble);
  }
}
