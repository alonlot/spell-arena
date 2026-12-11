import * as THREE from 'three';
import { glowTexture } from './vfx.js';
import { makeWeaponModel } from './weapons.js';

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

// Armored knight (melee enemy). Feet at y=0, facing -Z.
export function makeKnight({ tabard = '#8c2f3a', plume = '#d02030', steel = '#b8bcc6' } = {}) {
  const g = new THREE.Group();
  const body = new THREE.Group();
  g.add(body);
  const S = (m) => { m.castShadow = true; m.receiveShadow = true; return m; };
  const steelM = flat(steel, { metalness: 0.3, roughness: 0.4 });
  const darkM = flat('#3a3a42');
  const legs = [];
  for (const s of [-1, 1]) {
    const leg = new THREE.Group();
    leg.position.set(s * 0.17, 0.85, 0);
    const l = S(new THREE.Mesh(new THREE.BoxGeometry(0.2, 0.85, 0.24), steelM));
    l.position.y = -0.42;
    leg.add(l);
    const boot = S(new THREE.Mesh(new THREE.BoxGeometry(0.22, 0.14, 0.32), darkM));
    boot.position.set(0, -0.8, -0.04);
    leg.add(boot);
    body.add(leg);
    legs.push(leg);
  }
  const torso = S(new THREE.Mesh(new THREE.BoxGeometry(0.6, 0.65, 0.36), steelM));
  torso.position.y = 1.2;
  body.add(torso);
  const tab = S(new THREE.Mesh(new THREE.BoxGeometry(0.5, 0.85, 0.38), flat(tabard)));
  tab.position.y = 1.05;
  body.add(tab);
  const emblem = new THREE.Mesh(new THREE.BoxGeometry(0.16, 0.16, 0.02), flat('#e2b84a'));
  emblem.position.set(0, 1.2, -0.2);
  emblem.rotation.z = Math.PI / 4;
  body.add(emblem);
  const belt = new THREE.Mesh(new THREE.BoxGeometry(0.56, 0.08, 0.4), flat('#4a3020'));
  belt.position.y = 0.92;
  body.add(belt);
  for (const s of [-1, 1]) {
    const pad = S(new THREE.Mesh(new THREE.SphereGeometry(0.17, 6, 4, 0, Math.PI * 2, 0, Math.PI / 2), steelM));
    pad.position.set(s * 0.36, 1.48, 0);
    body.add(pad);
  }
  const head = new THREE.Group();
  head.position.y = 1.68;
  const helm = S(new THREE.Mesh(new THREE.CylinderGeometry(0.19, 0.2, 0.36, 8), steelM));
  head.add(helm);
  const dome = S(new THREE.Mesh(new THREE.SphereGeometry(0.19, 8, 4, 0, Math.PI * 2, 0, Math.PI / 2), steelM));
  dome.position.y = 0.18;
  head.add(dome);
  const visor = new THREE.Mesh(new THREE.BoxGeometry(0.3, 0.04, 0.05), flat('#111'));
  visor.position.set(0, 0.05, -0.19);
  head.add(visor);
  const plumeM = S(new THREE.Mesh(new THREE.ConeGeometry(0.07, 0.45, 5), flat(plume)));
  plumeM.position.set(0, 0.45, 0.05);
  plumeM.rotation.x = 0.4;
  head.add(plumeM);
  body.add(head);
  // sword arm
  const arm = new THREE.Group();
  arm.position.set(0.38, 1.4, -0.05);
  const upper = S(new THREE.Mesh(new THREE.BoxGeometry(0.15, 0.5, 0.15), steelM));
  upper.position.y = -0.25;
  arm.add(upper);
  const sword = makeWeaponModel('sword');
  sword.group.position.set(0, -0.5, -0.05);
  sword.group.rotation.x = -Math.PI / 2;
  sword.group.scale.setScalar(0.95);
  arm.add(sword.group);
  body.add(arm);
  // shield arm
  const sarm = new THREE.Group();
  sarm.position.set(-0.38, 1.35, -0.1);
  const shield = S(new THREE.Mesh(new THREE.CylinderGeometry(0.34, 0.34, 0.06, 6), flat(tabard)));
  shield.rotation.x = Math.PI / 2;
  shield.position.set(-0.05, -0.25, -0.18);
  sarm.add(shield);
  const boss = new THREE.Mesh(new THREE.IcosahedronGeometry(0.07, 0), flat('#e2b84a', { metalness: 0.4 }));
  boss.position.set(-0.05, -0.25, -0.23);
  sarm.add(boss);
  body.add(sarm);
  return { group: g, parts: { body, head, arm, sarm, legs, sword } };
}

// First-person spellbook, held in the left hand. Opens when you speak or cast.
export function makeBook() {
  const g = new THREE.Group();
  const leather = flat('#6e2a20');
  const goldM = flat('#e2b84a', { metalness: 0.4, roughness: 0.4 });
  const pageM = flat('#efe3c2');
  const W = 0.22, D = 0.3;
  // back half (right page when open)
  const back = new THREE.Mesh(new THREE.BoxGeometry(W, 0.012, D), leather);
  back.position.set(W / 2, 0, 0);
  g.add(back);
  const block = new THREE.Mesh(new THREE.BoxGeometry(W - 0.015, 0.034, D - 0.015), pageM);
  block.position.set(W / 2 - 0.004, 0.023, 0);
  g.add(block);
  const canvas = document.createElement('canvas');
  canvas.width = 256; canvas.height = 340;
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  const pageMat = new THREE.MeshBasicMaterial({ map: tex, color: new THREE.Color(1, 1, 1) });
  const page = new THREE.Mesh(new THREE.PlaneGeometry(W - 0.02, D - 0.02), pageMat);
  page.rotation.x = -Math.PI / 2;
  page.position.set(W / 2 - 0.004, 0.041, 0);
  g.add(page);
  // front cover hinged on the spine (x=0)
  const cover = new THREE.Group();
  cover.position.set(0, 0.046, 0);
  const front = new THREE.Mesh(new THREE.BoxGeometry(W, 0.012, D), leather);
  front.position.set(W / 2, 0, 0);
  cover.add(front);
  const emblem = new THREE.Mesh(new THREE.OctahedronGeometry(0.035, 0), goldM);
  emblem.position.set(W / 2, 0.01, 0);
  emblem.scale.y = 0.3;
  cover.add(emblem);
  for (const [cx, cz] of [[W - 0.015, D / 2 - 0.015], [W - 0.015, -D / 2 + 0.015]]) {
    const c = new THREE.Mesh(new THREE.BoxGeometry(0.03, 0.016, 0.03), goldM);
    c.position.set(cx, 0, cz);
    cover.add(c);
  }
  const leftCanvas = document.createElement('canvas');
  leftCanvas.width = 256; leftCanvas.height = 340;
  const ltex = new THREE.CanvasTexture(leftCanvas);
  ltex.colorSpace = THREE.SRGBColorSpace;
  const leftPage = new THREE.Mesh(new THREE.PlaneGeometry(W - 0.02, D - 0.02), new THREE.MeshBasicMaterial({ map: ltex }));
  leftPage.rotation.x = Math.PI / 2;
  leftPage.position.set(W / 2, -0.007, 0);
  cover.add(leftPage);
  g.add(cover);
  // flipping page
  const flipper = new THREE.Group();
  flipper.position.set(0, 0.042, 0);
  const fp = new THREE.Mesh(new THREE.PlaneGeometry(W - 0.03, D - 0.03), new THREE.MeshBasicMaterial({ color: '#f4ead0', side: THREE.DoubleSide }));
  fp.rotation.x = -Math.PI / 2;
  fp.position.x = W / 2 - 0.01;
  flipper.add(fp);
  flipper.visible = false;
  g.add(flipper);
  const spine = new THREE.Mesh(new THREE.CylinderGeometry(0.03, 0.03, D, 6), leather);
  spine.rotation.x = Math.PI / 2;
  spine.position.set(0, 0.023, 0);
  g.add(spine);
  const glow = new THREE.Sprite(new THREE.SpriteMaterial({ map: glowTexture(), color: '#b45cff', blending: THREE.AdditiveBlending, depthWrite: false, transparent: true, opacity: 0 }));
  glow.position.set(0, 0.08, 0);
  glow.scale.setScalar(0.5);
  g.add(glow);
  const book = { group: g, cover, flipper, glow, canvas, tex, leftCanvas, ltex, openness: 0, target: 0, flip: 0 };
  drawPage(book, null, 0);
  return book;
}

function wrapText(c, text, x, y, maxW, lh) {
  const words = String(text).split(/\s+/);
  let line = '';
  for (const w of words) {
    const test = line ? line + ' ' + w : w;
    if (c.measureText(test).width > maxW && line) { c.fillText(line, x, y); y += lh; line = w; } else line = test;
  }
  if (line) c.fillText(line, x, y);
  return y + lh;
}

function parchment(c, w, h) {
  const grd = c.createRadialGradient(w / 2, h / 2, 20, w / 2, h / 2, h * 0.7);
  grd.addColorStop(0, '#f6ecd0'); grd.addColorStop(1, '#d9c79c');
  c.fillStyle = grd;
  c.fillRect(0, 0, w, h);
  c.strokeStyle = 'rgba(120,80,40,0.5)';
  c.lineWidth = 3;
  c.strokeRect(10, 10, w - 20, h - 20);
}

// Write a spell onto the open pages (left: count, right: the newest spell).
export function drawPage(book, spell, count) {
  const c = book.canvas.getContext('2d');
  const w = book.canvas.width, h = book.canvas.height;
  parchment(c, w, h);
  c.textAlign = 'center';
  if (spell) {
    const col = spell.colors?.[0] || '#7a3aa0';
    c.save();
    c.translate(w / 2, 120);
    c.strokeStyle = col; c.lineWidth = 4;
    c.shadowColor = col; c.shadowBlur = 14;
    c.beginPath(); c.arc(0, 0, 52, 0, Math.PI * 2); c.stroke();
    for (let i = 0; i < 6; i++) {
      const a = (i / 6) * Math.PI * 2;
      c.beginPath(); c.moveTo(Math.cos(a) * 52, Math.sin(a) * 52); c.lineTo(Math.cos(a + 2.1) * 52, Math.sin(a + 2.1) * 52); c.stroke();
    }
    c.restore();
    c.fillStyle = '#3a2210';
    c.font = 'bold 26px Georgia, serif';
    let y = wrapText(c, spell.name, w / 2, 215, w - 40, 28);
    c.font = 'italic 17px Georgia, serif';
    c.fillStyle = '#6a4a2a';
    wrapText(c, `“${spell.incantation || ''}”`, w / 2, y + 4, w - 40, 20);
  } else {
    c.fillStyle = '#6a4a2a';
    c.font = 'italic 20px Georgia, serif';
    wrapText(c, 'Speak, and Claude will write a spell on this page.', w / 2, 150, w - 50, 26);
  }
  book.tex.needsUpdate = true;
  const l = book.leftCanvas.getContext('2d');
  parchment(l, w, h);
  l.textAlign = 'center';
  l.fillStyle = '#3a2210';
  l.font = 'bold 24px Georgia, serif';
  l.fillText('Grimoire', w / 2, 70);
  l.font = '18px Georgia, serif';
  l.fillText(`${count} spell${count === 1 ? '' : 's'} written`, w / 2, 110);
  l.strokeStyle = 'rgba(90,50,20,0.55)'; l.lineWidth = 2;
  for (let i = 0; i < 7; i++) {
    const y = 150 + i * 24;
    l.beginPath(); l.moveTo(36, y); for (let x = 36; x < w - 36; x += 12) l.lineTo(x, y + Math.sin(x * 0.4 + i) * 3); l.stroke();
  }
  book.ltex.needsUpdate = true;
}
