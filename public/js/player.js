import * as THREE from 'three';
import { Actor } from './actor.js';
import { makeBook, drawPage } from './models.js';
import { distToActor } from './physics.js';
import { WEAPONS, makeWeaponModel, applyEnchantLook } from './weapons.js';
import { normalizeSpell } from './spell-schema.js';

const tmp = new THREE.Vector3();

// Base arrow. Damage and enchant effects are set per shot.
const ARROW = normalizeSpell({ name: 'Arrow', element: 'physical', colors: ['#c8b08a', '#ffffff'], effects: [
  { type: 'projectile', speed: 70, size: 0.3, damage: 10, gravity: 0.25, shape: 'spear', lifetime: 3 }] }, 'arrow').effects[0];
ARROW.plain = true;

const PLAIN_SPELL = { name: 'Weapon', colors: ['#e8e0d0', '#ffffff'], element: 'physical' };

export class Player extends Actor {
  constructor(game) {
    super(game, { team: 'player', maxHp: 100, pos: new THREE.Vector3(0, 0, 0) });
    this.camera = game.camera;
    this.name = 'You';
    this.yaw = 0;
    this.pitch = 0;
    this.bob = 0;
    this.recoil = 0;
    // left hand: the spellbook
    this.book = makeBook();
    this.bookHolder = new THREE.Group();
    this.bookHolder.add(this.book.group);
    this.book.group.position.set(0, 0, 0);
    this.bookHolder.scale.setScalar(0.72);
    this.camera.add(this.bookHolder);
    this.bookFlash = 0;
    // right hand: the weapon
    this.hand = new THREE.Group();
    const fist = new THREE.Mesh(new THREE.IcosahedronGeometry(0.06, 0), new THREE.MeshStandardMaterial({ color: '#e8bf98', flatShading: true }));
    fist.scale.set(1, 1.2, 1.1);
    this.hand.add(fist);
    const sleeve = new THREE.Mesh(new THREE.CylinderGeometry(0.045, 0.06, 0.3, 7), new THREE.MeshStandardMaterial({ color: '#3d3580', flatShading: true }));
    sleeve.position.set(0.02, -0.06, 0.16);
    sleeve.rotation.x = 1.25;
    this.hand.add(sleeve);
    this.camera.add(this.hand);
    this.weapon = null;
    this.weaponModel = null;
    this.setWeapon({ type: 'staff', enchant: null });
    this.swing = null;          // active attack animation
    this.attackCd = 0;
    this.weaveColor = null;
    this.jumpHeld = false;
    this.coyote = 0;
    this.regenDelay = 0;
    this.practiceImmortal = false;
    this.pageCount = 0;
    this.pageFlip = 0;
  }

  reset(spawn) {
    this.pos.copy(spawn.pos);
    this.pos.y += 0.2;
    this.vel.set(0, 0, 0);
    this.yaw = spawn.yaw; this.pitch = 0;
    this.hp = this.maxHp; this.mana = this.maxMana; this.shield = 0; this.shieldTime = 0;
    this.statuses.clear(); this.buffs.clear(); this.cooldowns.clear();
    this.alive = true; this.scale = 1; this.hotLeft = 0;
    this.swing = null; this.attackCd = 0;
  }

  // ---------- weapon ----------
  setWeapon(w) {
    if (this.weaponModel) this.hand.remove(this.weaponModel.group);
    this.weapon = w;
    this.def = WEAPONS[w.type];
    this.weaponModel = makeWeaponModel(w.type);
    applyEnchantLook(this.weaponModel, w.enchant);
    this.weaponModel.group.traverse((o) => { o.castShadow = false; });
    this.weaponModel.group.scale.setScalar(0.62);
    this.hand.add(this.weaponModel.group);
    if (w.type === 'bow') {
      // grip in the hand, the bow arc bulges forward
      this.weaponModel.group.position.set(0, 0, 0);
      this.weaponModel.group.rotation.set(0, -Math.PI / 2, 0);
    } else {
      const back = w.type === 'spear' ? -0.4 : w.type === 'staff' ? -0.25 : 0;
      this.weaponModel.group.position.set(0, back, 0);
      this.weaponModel.group.rotation.set(0, 0, 0);
    }
  }

  setEnchant(enchant) {
    this.weapon.enchant = enchant;
    applyEnchantLook(this.weaponModel, enchant);
  }

  attack() {
    if (!this.alive || !this.canAct() || this.attackCd > 0) return;
    const d = this.def;
    const speed = 1 + this.buff('speed') * 0.5;
    this.attackCd = d.cooldown / speed;
    this.swing = { t: 0, dur: Math.max(0.28, d.cooldown * 0.85) / speed, wind: d.windup / speed, hitAt: (d.windup + (d.kind === 'bow' ? 0 : 0.07)) / speed, done: false };
    this.game.audio.swing(d.style);
  }

  // The moment the weapon connects (or the arrow leaves the string).
  strike() {
    const g = this.game;
    const d = this.def;
    const ench = this.weapon.enchant;
    const aim = this.getAim(90);
    const spell = ench || PLAIN_SPELL;
    // onSwing effects cost a little mana each time
    if (ench && ench.onSwing.length) {
      if (this.mana >= ench.swingMana) {
        this.mana -= ench.swingMana;
        const tip = this.tipPos();
        const dir = aim.point.clone().sub(tip).normalize();
        g.spells.runList(ench.onSwing, { caster: this, spell, team: this.team, depth: 1, root: false, pos: tip, dir, point: aim.point, target: aim.target });
      } else g.ui.ptt('bad', 'Not enough mana for the enchantment');
    }
    const dmg = d.damage + (ench ? ench.bonusDamage : 0);
    if (d.kind === 'bow') {
      const origin = this.tipPos();
      const dir = aim.point.clone().sub(origin);
      if (dir.length() < 3 || dir.dot(aim.fwd) < 0) dir.copy(aim.fwd); else dir.normalize();
      const e = { ...ARROW, damage: dmg, knockback: d.knockback, onHit: ench ? ench.onHit : [], color: ench ? ench.colors[0] : ARROW.color, trail: !!ench };
      g.spells.addProjectile(e, { caster: this, spell, team: this.team, depth: 1, root: false, pos: origin, dir, point: aim.point, target: aim.target }, origin, dir);
      return;
    }
    const eye = this.eye;
    const fwd = this.forward();
    const flat = new THREE.Vector3(fwd.x, 0, fwd.z).normalize();
    const cosArc = Math.cos(THREE.MathUtils.degToRad(d.arc / 2));
    let hits = 0;
    for (const a of g.actors) {
      if (!a.alive || a.team === this.team) continue;
      const c = a.center;
      const to = new THREE.Vector3(c.x - eye.x, 0, c.z - eye.z);
      const hd = to.length();
      if (hd - a.radius * a.scale > d.reach) continue;
      if (Math.abs(c.y - (eye.y - 0.4)) > 1.6 + a.height * a.scale * 0.5) continue;
      if (hd > 0.6 && to.divideScalar(hd).dot(flat) < cosArc) continue;
      if (!g.physics.lineOfSight(eye, c)) continue;
      hits++;
      const point = new THREE.Vector3(a.pos.x, Math.min(c.y + 0.2, eye.y - 0.2), a.pos.z).addScaledVector(flat, -a.radius * 0.8);
      a.takeDamage(dmg, this, { color: ench ? ench.colors[0] : '#ffffff' });
      a.knockback(flat, d.knockback);
      g.vfx.burst({ pos: point, count: 14, color: ench ? ench.colors[0] : '#fff3d0', color2: ench ? ench.colors[1] : '#ff4030', speed: 5, size: 0.5, life: 0.3, dir: flat, cone: 0.8 });
      if (ench && ench.onHit.length && a.alive !== undefined) {
        g.spells.runList(ench.onHit, { caster: this, spell, team: this.team, depth: 1, root: false, pos: point, dir: flat.clone(), point: point.clone(), hitActor: a, target: a });
      }
    }
    if (hits) {
      g.audio.clang(eye, d.style === 'chop');
      g.vfx.shake = Math.min(1, g.vfx.shake + 0.15);
      this.recoil = 0.5;
    } else {
      const dist = g.physics.rayDistance(eye, fwd, d.reach + 0.6, 0.2);
      if (dist < d.reach + 0.6) {
        const p = eye.clone().addScaledVector(fwd, dist - 0.1);
        g.audio.thud(p);
        g.vfx.burst({ pos: p, count: 10, color: '#b8a888', color2: '#6a6050', speed: 3, size: 0.6, life: 0.4, additive: false, gravity: 8 });
      }
    }
  }

  tipPos() {
    this.weaponModel.tip.getWorldPosition(tmp);
    return tmp.clone();
  }

  // ---------- book ----------
  writePage(spell, count) {
    this.pageCount = count;
    drawPage(this.book, spell, count);
    this.pageFlip = 1;
    this.bookFlash = 1.2;
  }

  look(dx, dy, sens) {
    if (!this.alive) return;
    this.yaw -= dx * 0.0022 * sens;
    this.pitch -= dy * 0.0022 * sens;
    this.pitch = Math.max(-1.5, Math.min(1.5, this.pitch));
  }

  forward(out = new THREE.Vector3()) {
    return out.set(-Math.sin(this.yaw) * Math.cos(this.pitch), Math.sin(this.pitch), -Math.cos(this.yaw) * Math.cos(this.pitch));
  }

  // Spells come out of the open book.
  handPos() {
    this.book.glow.getWorldPosition(tmp);
    return tmp.clone();
  }

  getAim(range = 90) {
    const eye = this.eye;
    const fwd = this.forward();
    let dist = this.game.physics.rayDistance(eye, fwd, range, 0.3);
    let target = null;
    for (const a of this.game.actors) {
      if (!a.alive || a.team === this.team) continue;
      const c = a.center;
      const t = tmp.subVectors(c, eye).dot(fwd);
      if (t < 0 || t > dist) continue;
      const p = eye.clone().addScaledVector(fwd, t);
      if (distToActor(p, a) < a.radius * a.scale + 0.35) { dist = t; target = a; }
    }
    const point = eye.clone().addScaledVector(fwd, dist);
    const origin = this.handPos();
    const dir = point.clone().sub(origin);
    if (dir.length() < 2.5 || dir.dot(fwd) < 0) dir.copy(fwd); else dir.normalize();
    return { origin, dir, point, target, eye, fwd };
  }

  update(dt, input) {
    this.updateCommon(dt);
    if (this.practiceImmortal && this.hp < this.maxHp) {
      this.regenDelay -= dt;
      if (this.regenDelay <= 0) this.hp = Math.min(this.maxHp, this.hp + 25 * dt);
    }
    // enchantment passive bonus while the weapon is held
    const pas = this.weapon.enchant?.passive;
    if (pas && this.alive) {
      const b = this.buffs.get(pas.stat);
      if (!b || b.passive || b.amount < pas.amount) this.buffs.set(pas.stat, { amount: pas.amount, time: 0.3, passive: true });
    }
    const wish = new THREE.Vector3();
    if (this.alive) {
      const f = new THREE.Vector3(-Math.sin(this.yaw), 0, -Math.cos(this.yaw));
      const r = new THREE.Vector3(Math.cos(this.yaw), 0, -Math.sin(this.yaw));
      if (input.keys.KeyW) wish.add(f);
      if (input.keys.KeyS) wish.sub(f);
      if (input.keys.KeyD) wish.add(r);
      if (input.keys.KeyA) wish.sub(r);
      if (wish.lengthSq() > 0) wish.normalize();
      const sprint = input.keys.ShiftLeft || input.keys.ShiftRight;
      wish.multiplyScalar((sprint ? 10.5 : 7) * this.speedMul());
      this.coyote = this.onGround ? 0.12 : this.coyote - dt;
      const jumping = input.keys.Space;
      if (jumping && !this.jumpHeld && this.coyote > 0 && this.canAct()) {
        this.vel.y = 8.6 * Math.sqrt(1 + this.buff('jump') * 1.5) * (this.swimming ? 0.7 : 1);
        this.onGround = false;
        this.coyote = 0;
      }
      this.jumpHeld = jumping;
    }
    this.integrate(dt, this.alive ? wish : null, 60);

    // attack timing
    this.attackCd = Math.max(0, this.attackCd - dt);
    if (this.swing) {
      this.swing.t += dt;
      if (!this.swing.done && this.swing.t >= this.swing.hitAt) {
        this.swing.done = true;
        if (this.alive) this.strike();
      }
      if (this.swing.t >= this.swing.dur) this.swing = null;
    }

    // camera
    const speed = Math.hypot(this.vel.x, this.vel.z);
    if (this.onGround && speed > 1) this.bob += dt * speed * 1.25;
    const bobY = Math.sin(this.bob) * 0.05 * Math.min(1, speed / 7);
    const eyeH = this.alive ? this.height * 0.92 * this.scale : 0.4;
    this.camera.position.set(this.pos.x, this.pos.y + eyeH + bobY, this.pos.z);
    const sh = this.game.vfx.shake;
    this.camera.rotation.set(
      this.pitch + (Math.random() - 0.5) * sh * 0.05,
      this.yaw + (Math.random() - 0.5) * sh * 0.05,
      this.alive ? 0 : 0.6,
      'YXZ',
    );
    this.animateHands(dt, bobY);
    this.game.audio.setListener(this.camera.position, this.yaw);
  }

  animateHands(dt, bobY) {
    const now = performance.now();
    this.recoil = Math.max(0, this.recoil - dt * 4);
    const sway = Math.cos(this.bob * 0.5) * 0.012;
    // book: raised when casting or weaving
    this.bookFlash = Math.max(0, this.bookFlash - dt);
    const raise = this.weaveColor ? 1 : Math.min(1, this.bookFlash * 2 + this.recoil);
    const bh = this.bookHolder;
    bh.position.set(-0.36 - sway, -0.4 + bobY * 0.5 + raise * 0.08, -0.6 + raise * 0.04);
    bh.rotation.set(0.95 - raise * 0.25 + (this.weaveColor ? Math.sin(now / 90) * 0.02 : 0), 0.32, 0.12);
    // cover stays open, page flips when a spell is written or while weaving
    const B = this.book;
    B.cover.rotation.z = Math.PI * 0.97;
    if (this.weaveColor && this.pageFlip <= 0) this.pageFlip = 1;
    if (this.pageFlip > 0) {
      this.pageFlip = Math.max(0, this.pageFlip - dt * (this.weaveColor ? 3 : 2.2));
      B.flipper.visible = this.pageFlip > 0;
      B.flipper.rotation.z = (1 - this.pageFlip) * Math.PI * 0.97;
    }
    const col = this.weaveColor || this.castColor || new THREE.Color('#b45cff');
    B.glow.material.color.copy(col);
    B.glow.material.opacity = this.weaveColor ? 0.75 + Math.sin(now / 70) * 0.2 : Math.min(0.9, this.bookFlash * 0.8 + this.recoil * 0.6);
    B.glow.scale.setScalar(this.weaveColor ? 0.45 + Math.sin(now / 70) * 0.08 : 0.35 + this.recoil * 0.2);
    if (this.weaveColor && Math.random() < 0.5) {
      this.game.vfx.puff(this.handPos(), '#' + col.getHexString(), 0.2, 0.35, { x: (Math.random() - 0.5) * 0.5, y: 0.6, z: (Math.random() - 0.5) * 0.5 });
    }
    // weapon pose
    const h = this.hand;
    const style = this.def.style;
    let px = 0.36 + sway, py = -0.4 + bobY * 0.5, pz = -0.6, rx = -0.75, ry = 0, rz = 0.18;
    if (style === 'bow') { px = 0.24; py = -0.3; pz = -0.6; rx = 0.1; ry = 0; rz = 0.25; }
    if (style === 'thrust') { rx = -1.2; py = -0.38; }
    if (this.swing) {
      // keyframes: rest -> wind-up (A) -> strike (B) -> rest
      const rest = [px, py, pz, rx, rz];
      const P = {
        slash: { A: [0.45, -0.3, -0.5, -0.4, -0.7], B: [-0.15, -0.5, -0.6, -1.3, 1.5] },
        chop: { A: [0.3, -0.25, -0.45, 0.5, 0.1], B: [0.25, -0.6, -0.7, -1.9, 0.1] },
        thrust: { A: [0.33, -0.38, -0.4, -1.45, 0.1], B: [0.2, -0.33, -1.1, -1.5, 0.05] },
        bow: { A: [0.22, -0.28, -0.52, 0.1, 0.2], B: [0.24, -0.3, -0.64, 0.1, 0.25] },
      }[style];
      const k = this.swing.t / this.swing.dur;
      const h1 = this.swing.wind / this.swing.dur;
      const h2 = Math.min(0.95, h1 + 0.18);
      const sm = (x) => x * x * (3 - 2 * x);
      let from, to, u;
      if (k < h1) { from = rest; to = P.A; u = sm(k / h1); }
      else if (k < h2) { from = P.A; to = P.B; u = sm((k - h1) / (h2 - h1)); }
      else { from = P.B; to = rest; u = sm((k - h2) / (1 - h2)); }
      const L = (i) => from[i] + (to[i] - from[i]) * u;
      px = L(0); py = L(1); pz = L(2); rx = L(3); rz = L(4);
    }
    h.position.set(px, py - this.recoil * 0.03, pz);
    h.rotation.set(rx, ry, rz, 'XYZ');
  }

  onHurt(amount) {
    this.game.ui.hurtFlash(amount);
    this.game.audio.hurt();
    this.regenDelay = 3;
    this.game.vfx.shake = Math.min(1.5, this.game.vfx.shake + amount / 30);
    if (this.practiceImmortal && this.hp < 1) this.hp = 1;
  }

  die(source) {
    if (this.practiceImmortal) { this.hp = 1; return; }
    super.die(source);
  }

  onDeath(source) {
    this.game.onPlayerDeath(source);
  }
}
