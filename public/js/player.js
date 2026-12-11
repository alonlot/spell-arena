import * as THREE from 'three';
import { Actor } from './actor.js';
import { makeFirstPersonStaff } from './models.js';
import { distToActor } from './physics.js';

const tmp = new THREE.Vector3();

export class Player extends Actor {
  constructor(game) {
    super(game, { team: 'player', maxHp: 100, pos: new THREE.Vector3(0, 0, 22) });
    this.camera = game.camera;
    this.yaw = 0;
    this.pitch = 0;
    this.bob = 0;
    this.recoil = 0;
    this.staff = makeFirstPersonStaff();
    this.staff.group.position.set(0.3, -0.6, -0.6);
    this.staff.group.scale.setScalar(0.62);
    this.camera.add(this.staff.group);
    this.staffColor = new THREE.Color('#b45cff');
    this.weaveColor = null;
    this.jumpHeld = false;
    this.coyote = 0;
    this.regenDelay = 0;
    this.practiceImmortal = false;
  }

  reset() {
    this.pos.set(0, 0, 22);
    this.vel.set(0, 0, 0);
    this.yaw = 0; this.pitch = 0;
    this.hp = this.maxHp; this.mana = this.maxMana; this.shield = 0; this.shieldTime = 0;
    this.statuses.clear(); this.buffs.clear(); this.cooldowns.clear();
    this.alive = true; this.scale = 1; this.hotLeft = 0;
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

  handPos() {
    this.staff.orb.getWorldPosition(tmp);
    return tmp.clone();
  }

  getAim(range = 90) {
    const eye = this.eye;
    const fwd = this.forward();
    let dist = this.game.physics.rayDistance(eye, fwd, range, 0.3);
    let target = null;
    for (const a of this.game.actors) {
      if (!a.alive || a.team === this.team) continue;
      // closest approach of ray to actor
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
        this.vel.y = 8.6 * Math.sqrt(1 + this.buff('jump') * 1.5);
        this.onGround = false;
        this.coyote = 0;
      }
      this.jumpHeld = jumping;
    }
    this.integrate(dt, this.alive ? wish : null, 60);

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
    // staff sway & recoil
    this.recoil = Math.max(0, this.recoil - dt * 4);
    const s = this.staff.group;
    s.position.set(0.3 + Math.cos(this.bob * 0.5) * 0.012, -0.6 + bobY * 0.5 - this.recoil * 0.06, -0.6 + this.recoil * 0.12);
    s.rotation.set(this.recoil * 0.5 + (this.weaveColor ? Math.sin(performance.now() / 90) * 0.03 : 0), 0, 0);
    const col = this.weaveColor || this.staffColor;
    this.staff.orbMat.color.copy(col).multiplyScalar(this.weaveColor ? 3 : 2);
    this.staff.glow.material.color.copy(col);
    this.staff.glow.scale.setScalar(this.weaveColor ? 0.5 + Math.sin(performance.now() / 70) * 0.12 : 0.3);
    if (this.weaveColor && Math.random() < 0.5) {
      this.game.vfx.puff(this.handPos(), '#' + col.getHexString(), 0.25, 0.35, { x: (Math.random() - 0.5) * 0.6, y: 0.6, z: (Math.random() - 0.5) * 0.6 });
    }
    this.game.audio.setListener(this.camera.position, this.yaw);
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
