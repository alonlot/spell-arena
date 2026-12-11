import * as THREE from 'three';
import { glowTexture } from './vfx.js';

// Weapons you find in the valley. Melee weapons hit in an arc in front of you;
// the bow shoots arrows. Any weapon can carry one AI-forged enchantment.
export const WEAPONS = {
  staff: { name: 'Oak Staff', icon: '🪄', kind: 'melee', damage: 9, reach: 2.6, arc: 70, cooldown: 0.6, knockback: 7, windup: 0.12, style: 'slash' },
  sword: { name: "Knight's Longsword", icon: '🗡️', kind: 'melee', damage: 20, reach: 2.8, arc: 90, cooldown: 0.55, knockback: 6, windup: 0.1, style: 'slash' },
  axe: { name: 'Bearded War Axe', icon: '🪓', kind: 'melee', damage: 30, reach: 2.6, arc: 75, cooldown: 0.9, knockback: 9, windup: 0.22, style: 'chop' },
  hammer: { name: 'Stonebreaker Maul', icon: '🔨', kind: 'melee', damage: 27, reach: 2.6, arc: 110, cooldown: 1.05, knockback: 20, windup: 0.3, style: 'chop' },
  spear: { name: 'Ashwood Spear', icon: '🔱', kind: 'melee', damage: 19, reach: 4, arc: 30, cooldown: 0.6, knockback: 5, windup: 0.1, style: 'thrust' },
  dagger: { name: "Rogue's Dagger", icon: '🔪', kind: 'melee', damage: 12, reach: 2.2, arc: 70, cooldown: 0.3, knockback: 2, windup: 0.05, style: 'slash' },
  bow: { name: 'Elven Longbow', icon: '🏹', kind: 'bow', damage: 22, cooldown: 0.75, speed: 70, knockback: 4, windup: 0.18, style: 'bow' },
};

const metal = () => new THREE.MeshStandardMaterial({ color: '#c9ced8', metalness: 0.35, roughness: 0.35, flatShading: true });
const mat = (c, extra = {}) => new THREE.MeshStandardMaterial({ color: c, roughness: 0.8, flatShading: true, ...extra });

// Builds a weapon with its grip at the origin and the business end toward +Y.
// Returns { group, blade: [materials that glow when enchanted], tip: Object3D at the far end }.
export function makeWeaponModel(type) {
  const g = new THREE.Group();
  const blade = [];
  const add = (geo, m, x, y, z, rx = 0, ry = 0, rz = 0) => {
    const mesh = new THREE.Mesh(geo, m);
    mesh.position.set(x, y, z);
    mesh.rotation.set(rx, ry, rz);
    mesh.castShadow = true;
    g.add(mesh);
    return mesh;
  };
  const tip = new THREE.Object3D();
  const leather = mat('#5a3a24'), wood = mat('#7a5232'), gold = mat('#e0b040', { metalness: 0.4, roughness: 0.4 });
  switch (type) {
    case 'sword': {
      const m = metal(); blade.push(m);
      add(new THREE.CylinderGeometry(0.025, 0.028, 0.22, 6), leather, 0, 0, 0);
      add(new THREE.IcosahedronGeometry(0.04, 0), gold, 0, -0.13, 0);
      add(new THREE.BoxGeometry(0.28, 0.04, 0.05), gold, 0, 0.13, 0);
      add(new THREE.BoxGeometry(0.06, 0.85, 0.014), m, 0, 0.57, 0);
      const t = add(new THREE.ConeGeometry(0.043, 0.13, 4), m, 0, 1.06, 0, 0, Math.PI / 4);
      t.scale.z = 0.3;
      tip.position.set(0, 1.05, 0);
      break;
    }
    case 'dagger': {
      const m = metal(); blade.push(m);
      add(new THREE.CylinderGeometry(0.022, 0.024, 0.13, 6), leather, 0, 0, 0);
      add(new THREE.BoxGeometry(0.14, 0.03, 0.04), gold, 0, 0.08, 0);
      add(new THREE.BoxGeometry(0.045, 0.3, 0.012), m, 0, 0.24, 0);
      const t = add(new THREE.ConeGeometry(0.032, 0.09, 4), m, 0, 0.43, 0, 0, Math.PI / 4);
      t.scale.z = 0.3;
      tip.position.set(0, 0.43, 0);
      break;
    }
    case 'axe': {
      const m = metal(); blade.push(m);
      add(new THREE.CylinderGeometry(0.03, 0.034, 0.95, 6), wood, 0, 0.3, 0);
      add(new THREE.BoxGeometry(0.08, 0.14, 0.07), mat('#555'), 0, 0.72, 0);
      const head = add(new THREE.CylinderGeometry(0.2, 0.2, 0.03, 12, 1, false, 0, Math.PI), m, 0.06, 0.72, 0, Math.PI / 2, 0, -Math.PI / 2);
      head.scale.set(1, 1, 1.2);
      tip.position.set(0.24, 0.72, 0);
      break;
    }
    case 'hammer': {
      const m = metal(); blade.push(m);
      add(new THREE.CylinderGeometry(0.032, 0.036, 0.95, 6), wood, 0, 0.3, 0);
      add(new THREE.BoxGeometry(0.34, 0.17, 0.17), m, 0, 0.82, 0);
      add(new THREE.BoxGeometry(0.36, 0.04, 0.19), gold, 0, 0.82, 0);
      tip.position.set(0, 0.82, 0);
      break;
    }
    case 'spear': {
      const m = metal(); blade.push(m);
      add(new THREE.CylinderGeometry(0.022, 0.024, 1.9, 6), wood, 0, 0.55, 0);
      add(new THREE.CylinderGeometry(0.03, 0.03, 0.08, 6), gold, 0, 1.5, 0);
      add(new THREE.ConeGeometry(0.05, 0.32, 4), m, 0, 1.7, 0);
      tip.position.set(0, 1.86, 0);
      break;
    }
    case 'bow': {
      const m = mat('#8a5a32'); blade.push(m);
      const arc = add(new THREE.TorusGeometry(0.6, 0.02, 6, 24, Math.PI * 0.75), m, -0.6, 0, 0, 0, 0, -Math.PI * 0.375);
      void arc;
      const a = Math.PI * 0.375;
      const sx = -0.6 + 0.6 * Math.cos(a), sy = 0.6 * Math.sin(a);
      const string = add(new THREE.CylinderGeometry(0.004, 0.004, sy * 2, 3), mat('#eeeeee'), sx, 0, 0);
      string.name = 'string';
      add(new THREE.CylinderGeometry(0.03, 0.03, 0.14, 6), leather, 0.0, 0, 0);
      tip.position.set(0, 0, 0);
      break;
    }
    default: { // staff
      const m = mat('#6b4a2a'); blade.push(m);
      add(new THREE.CylinderGeometry(0.024, 0.03, 1.5, 6), m, 0, 0.35, 0);
      for (let i = 0; i < 3; i++) {
        const a = (i / 3) * Math.PI * 2;
        add(new THREE.ConeGeometry(0.02, 0.16, 4), mat('#8a6a3a'), Math.cos(a) * 0.05, 1.13, Math.sin(a) * 0.05, Math.sin(a) * 0.5, 0, -Math.cos(a) * 0.5);
      }
      const orbM = new THREE.MeshBasicMaterial({ color: new THREE.Color('#b45cff').multiplyScalar(2) });
      add(new THREE.IcosahedronGeometry(0.065, 1), orbM, 0, 1.17, 0);
      tip.position.set(0, 1.17, 0);
    }
  }
  g.add(tip);
  return { group: g, blade, tip };
}

// Make a weapon model glow with an enchantment's colors.
export function applyEnchantLook(model, enchant) {
  if (model.glow) { model.tip.remove(model.glow); model.glow = null; }
  for (const m of model.blade) {
    if (enchant) { m.emissive = new THREE.Color(enchant.colors[0]); m.emissiveIntensity = 0.9; } else if (m.emissive) m.emissiveIntensity = 0;
    m.needsUpdate = true;
  }
  if (enchant) {
    const s = new THREE.Sprite(new THREE.SpriteMaterial({ map: glowTexture(), color: enchant.colors[0], blending: THREE.AdditiveBlending, depthWrite: false, transparent: true, opacity: 0.8 }));
    s.scale.setScalar(0.45);
    model.tip.add(s);
    model.glow = s;
  }
}

// A weapon lying in the world: floats above its spot inside a pillar of light.
export class Pickup {
  constructor(scene, weapon, pos) {
    this.scene = scene;
    this.weapon = weapon;
    this.pos = pos.clone();
    this.group = new THREE.Group();
    this.group.position.copy(pos);
    this.model = makeWeaponModel(weapon.type);
    applyEnchantLook(this.model, weapon.enchant);
    this.model.group.scale.setScalar(1.25);
    this.holder = new THREE.Group();
    this.holder.add(this.model.group);
    this.holder.position.y = 1.1;
    this.model.group.position.y = weapon.type === 'spear' ? -1.1 : weapon.type === 'bow' ? 0 : -0.5;
    this.group.add(this.holder);
    const color = weapon.enchant ? weapon.enchant.colors[0] : '#ffd27a';
    const beam = new THREE.Mesh(new THREE.CylinderGeometry(0.25, 0.5, 7, 12, 1, true), new THREE.MeshBasicMaterial({
      color: new THREE.Color(color).multiplyScalar(1.1), transparent: true, opacity: 0.1, blending: THREE.AdditiveBlending, depthWrite: false, side: THREE.DoubleSide,
    }));
    beam.position.y = 3.5;
    this.group.add(beam);
    this.beam = beam;
    const ring = new THREE.Mesh(new THREE.RingGeometry(0.7, 0.9, 32), new THREE.MeshBasicMaterial({ color: new THREE.Color(color).multiplyScalar(2), transparent: true, opacity: 0.7, blending: THREE.AdditiveBlending, depthWrite: false, side: THREE.DoubleSide }));
    ring.rotation.x = -Math.PI / 2;
    ring.position.y = 0.06;
    this.group.add(ring);
    this.ring = ring;
    scene.add(this.group);
    this.t = Math.random() * 10;
  }

  update(dt, vfx, viewer) {
    this.t += dt;
    // fade the light pillar when you stand next to it
    const near = viewer ? Math.hypot(viewer.x - this.pos.x, viewer.z - this.pos.z) : 99;
    this.beam.visible = near > 2.2;
    this.fade = Math.min(1, Math.max(0, (near - 2.2) / 6));
    this.holder.rotation.y += dt * 1.2;
    this.holder.position.y = 1.1 + Math.sin(this.t * 2) * 0.12;
    this.ring.scale.setScalar(1 + Math.sin(this.t * 3) * 0.08);
    this.beam.material.opacity = (0.08 + Math.sin(this.t * 2.5) * 0.03) * this.fade;
    if (Math.random() < 0.15) {
      vfx.puff({ x: this.pos.x + (Math.random() - 0.5), y: this.pos.y + 0.2, z: this.pos.z + (Math.random() - 0.5) },
        this.weapon.enchant ? this.weapon.enchant.colors[0] : '#ffd27a', 0.3, 1.2, { x: 0, y: 1.5, z: 0 });
    }
  }

  dispose() { this.scene.remove(this.group); }
}
