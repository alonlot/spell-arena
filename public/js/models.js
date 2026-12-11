import * as THREE from 'three';
import { glowTexture } from './vfx.js';

const flat = (color, extra = {}) => new THREE.MeshStandardMaterial({ color, flatShading: true, roughness: 0.85, ...extra });

// Low-poly wizard. Returns { group, parts } with feet at y=0, facing -Z.
export function makeWizard({ robe = '#8c2f3a', hat = '#5a1d24', trim = '#f3d27a', skin = '#f0c8a0', beard = '#e8e8e8', orb = '#ff5040', dummy = false } = {}) {
  const g = new THREE.Group();
  const body = new THREE.Group();
  g.add(body);
  const shadowy = (m) => { m.castShadow = true; m.receiveShadow = true; return m; };

  const robeM = shadowy(new THREE.Mesh(new THREE.ConeGeometry(0.62, 1.35, 7), flat(robe)));
  robeM.position.y = 0.68;
  body.add(robeM);
  const belt = shadowy(new THREE.Mesh(new THREE.CylinderGeometry(0.36, 0.38, 0.1, 7), flat(trim)));
  belt.position.y = 0.95;
  body.add(belt);
  const chest = shadowy(new THREE.Mesh(new THREE.CylinderGeometry(0.26, 0.36, 0.5, 7), flat(robe)));
  chest.position.y = 1.2;
  body.add(chest);
  const head = shadowy(new THREE.Mesh(new THREE.IcosahedronGeometry(0.25, 0), flat(skin)));
  head.position.y = 1.6;
  body.add(head);
  if (!dummy) {
    const eyeM = new THREE.MeshBasicMaterial({ color: '#111' });
    for (const s of [-1, 1]) {
      const eye = new THREE.Mesh(new THREE.BoxGeometry(0.05, 0.07, 0.02), eyeM);
      eye.position.set(s * 0.09, 1.64, -0.23);
      body.add(eye);
    }
    const beardM = shadowy(new THREE.Mesh(new THREE.ConeGeometry(0.2, 0.55, 5), flat(beard)));
    beardM.position.set(0, 1.33, -0.14);
    beardM.rotation.x = Math.PI + 0.25;
    body.add(beardM);
    const nose = new THREE.Mesh(new THREE.ConeGeometry(0.05, 0.16, 4), flat(skin));
    nose.position.set(0, 1.58, -0.27);
    nose.rotation.x = -Math.PI / 2;
    body.add(nose);
  }
  const hatG = new THREE.Group();
  hatG.position.y = 1.78;
  const brim = shadowy(new THREE.Mesh(new THREE.CylinderGeometry(0.52, 0.52, 0.05, 9), flat(hat)));
  hatG.add(brim);
  const cone1 = shadowy(new THREE.Mesh(new THREE.CylinderGeometry(0.14, 0.3, 0.45, 8), flat(hat)));
  cone1.position.y = 0.24;
  hatG.add(cone1);
  const cone2 = shadowy(new THREE.Mesh(new THREE.ConeGeometry(0.14, 0.45, 8), flat(hat)));
  cone2.position.set(0.06, 0.66, 0.04);
  cone2.rotation.z = -0.35;
  hatG.add(cone2);
  const band = new THREE.Mesh(new THREE.CylinderGeometry(0.305, 0.305, 0.07, 8), flat(trim));
  band.position.y = 0.06;
  hatG.add(band);
  body.add(hatG);

  // staff arm
  const arm = new THREE.Group();
  arm.position.set(0.38, 1.25, -0.05);
  const sleeve = shadowy(new THREE.Mesh(new THREE.CylinderGeometry(0.09, 0.13, 0.5, 6), flat(robe)));
  sleeve.position.y = -0.2;
  sleeve.rotation.x = -0.3;
  arm.add(sleeve);
  const staff = shadowy(new THREE.Mesh(new THREE.CylinderGeometry(0.035, 0.045, 1.9, 6), flat('#6b4a2a')));
  staff.position.set(0.05, 0.05, -0.15);
  arm.add(staff);
  const orbMat = new THREE.MeshBasicMaterial({ color: new THREE.Color(orb).multiplyScalar(2) });
  const orbM = new THREE.Mesh(new THREE.IcosahedronGeometry(0.12, 1), orbMat);
  orbM.position.set(0.05, 1.05, -0.15);
  arm.add(orbM);
  const glow = new THREE.Sprite(new THREE.SpriteMaterial({ map: glowTexture(), color: orb, blending: THREE.AdditiveBlending, depthWrite: false, transparent: true, opacity: 0.6 }));
  glow.scale.setScalar(0.7);
  orbM.add(glow);
  if (!dummy) body.add(arm);
  else {
    // scarecrow cross-beam
    const beam = shadowy(new THREE.Mesh(new THREE.BoxGeometry(1.6, 0.12, 0.12), flat('#6b4a2a')));
    beam.position.y = 1.25;
    body.add(beam);
  }
  return { group: g, parts: { body, head, hat: hatG, arm, orb: orbM, orbMat, glow, robe: robeM } };
}

// First-person staff held in the right hand (rendered in camera space).
export function makeFirstPersonStaff() {
  const g = new THREE.Group();
  const hand = new THREE.Mesh(new THREE.IcosahedronGeometry(0.075, 0), flat('#f0c8a0'));
  hand.position.set(0, -0.05, 0);
  g.add(hand);
  const sleeve = new THREE.Mesh(new THREE.CylinderGeometry(0.08, 0.11, 0.4, 7), flat('#3d3580'));
  sleeve.position.set(0.04, -0.2, 0.18);
  sleeve.rotation.x = 1.1;
  g.add(sleeve);
  const staff = new THREE.Mesh(new THREE.CylinderGeometry(0.022, 0.03, 1.4, 6), flat('#6b4a2a'));
  staff.position.set(0, 0.25, -0.05);
  staff.rotation.x = -0.25;
  g.add(staff);
  const claw = new THREE.Group();
  claw.position.set(0, 0.92, -0.22);
  for (let i = 0; i < 3; i++) {
    const c = new THREE.Mesh(new THREE.ConeGeometry(0.02, 0.16, 4), flat('#8a6a3a'));
    const a = (i / 3) * Math.PI * 2;
    c.position.set(Math.cos(a) * 0.05, 0.03, Math.sin(a) * 0.05);
    c.rotation.set(Math.sin(a) * 0.5, 0, -Math.cos(a) * 0.5);
    claw.add(c);
  }
  g.add(claw);
  const orbMat = new THREE.MeshBasicMaterial({ color: new THREE.Color('#b45cff').multiplyScalar(2) });
  const orb = new THREE.Mesh(new THREE.IcosahedronGeometry(0.06, 1), orbMat);
  orb.position.copy(claw.position).add(new THREE.Vector3(0, 0.07, 0));
  g.add(orb);
  const glow = new THREE.Sprite(new THREE.SpriteMaterial({ map: glowTexture(), color: '#b45cff', blending: THREE.AdditiveBlending, depthWrite: false, transparent: true, opacity: 0.7 }));
  glow.scale.setScalar(0.35);
  orb.add(glow);
  g.traverse((o) => { if (o.material) { o.material.depthTest = true; } });
  return { group: g, orb, orbMat, glow };
}

// Floating label (name + HP bar) drawn on a canvas sprite.
export class Nameplate {
  constructor(name, color = '#ffffff') {
    this.canvas = document.createElement('canvas');
    this.canvas.width = 256; this.canvas.height = 64;
    this.ctx = this.canvas.getContext('2d');
    this.tex = new THREE.CanvasTexture(this.canvas);
    this.tex.colorSpace = THREE.SRGBColorSpace;
    this.sprite = new THREE.Sprite(new THREE.SpriteMaterial({ map: this.tex, depthWrite: false, transparent: true }));
    this.sprite.scale.set(3, 0.75, 1);
    this.sprite.renderOrder = 20;
    this.name = name;
    this.color = color;
    this.last = '';
    this.shout = '';
  }
  draw(hp, maxHp, shield = 0, extra = '') {
    const key = `${Math.ceil(hp)}|${Math.ceil(shield)}|${extra}|${this.shout}`;
    if (key === this.last) return;
    this.last = key;
    const c = this.ctx;
    c.clearRect(0, 0, 256, 64);
    c.font = 'bold 20px Georgia, serif';
    c.textAlign = 'center';
    c.lineWidth = 4;
    c.strokeStyle = 'rgba(0,0,0,0.8)';
    const label = this.shout ? `“${this.shout}”` : this.name + (extra ? ` ${extra}` : '');
    c.strokeText(label, 128, 24, 250);
    c.fillStyle = this.shout ? '#ffe08a' : this.color;
    c.fillText(label, 128, 24, 250);
    c.fillStyle = 'rgba(0,0,0,0.7)';
    c.fillRect(28, 36, 200, 14);
    c.fillStyle = '#e0303a';
    c.fillRect(30, 38, 196 * Math.max(0, hp / maxHp), 10);
    if (shield > 0) { c.fillStyle = 'rgba(140,220,255,0.85)'; c.fillRect(30, 38, 196 * Math.min(1, shield / maxHp), 4); }
    this.tex.needsUpdate = true;
  }
}
