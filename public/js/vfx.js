import * as THREE from 'three';

// GPU point particles (CPU simulated), pooled lights, shells and rings.

const VERT = /* glsl */`
attribute float size;
attribute float alpha;
attribute vec3 pcolor;
varying vec3 vColor;
varying float vAlpha;
uniform float uScale;
void main() {
  vColor = pcolor;
  vAlpha = alpha;
  vec4 mv = modelViewMatrix * vec4(position, 1.0);
  gl_PointSize = size * uScale / max(0.1, -mv.z);
  gl_Position = projectionMatrix * mv;
}`;
const FRAG = /* glsl */`
varying vec3 vColor;
varying float vAlpha;
uniform float uSoft;
void main() {
  vec2 d = gl_PointCoord - 0.5;
  float r = length(d) * 2.0;
  if (r > 1.0) discard;
  float a = mix(1.0 - r, smoothstep(1.0, 0.6, r), uSoft);
  gl_FragColor = vec4(vColor, a * vAlpha * mix(1.0, 0.55, uSoft));
}`;

class ParticlePool {
  constructor(scene, max, additive) {
    this.max = max;
    this.n = 0;
    this.pos = new Float32Array(max * 3);
    this.col = new Float32Array(max * 3);
    this.size = new Float32Array(max);
    this.alpha = new Float32Array(max);
    this.vel = new Float32Array(max * 3);
    this.life = new Float32Array(max);
    this.maxLife = new Float32Array(max);
    this.s0 = new Float32Array(max);
    this.s1 = new Float32Array(max);
    this.grav = new Float32Array(max);
    this.drag = new Float32Array(max);
    this.c0 = new Float32Array(max * 3);
    this.c1 = new Float32Array(max * 3);
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.BufferAttribute(this.pos, 3).setUsage(THREE.DynamicDrawUsage));
    g.setAttribute('pcolor', new THREE.BufferAttribute(this.col, 3).setUsage(THREE.DynamicDrawUsage));
    g.setAttribute('size', new THREE.BufferAttribute(this.size, 1).setUsage(THREE.DynamicDrawUsage));
    g.setAttribute('alpha', new THREE.BufferAttribute(this.alpha, 1).setUsage(THREE.DynamicDrawUsage));
    g.setDrawRange(0, 0);
    this.geo = g;
    this.mat = new THREE.ShaderMaterial({
      vertexShader: VERT, fragmentShader: FRAG,
      uniforms: { uScale: { value: 300 }, uSoft: { value: additive ? 0 : 1 } },
      transparent: true, depthWrite: false,
      blending: additive ? THREE.AdditiveBlending : THREE.NormalBlending,
    });
    this.points = new THREE.Points(g, this.mat);
    this.points.frustumCulled = false;
    this.points.renderOrder = additive ? 10 : 9;
    scene.add(this.points);
  }

  spawn(x, y, z, vx, vy, vz, life, s0, s1, c0, c1, grav, drag) {
    if (this.n >= this.max) return;
    const i = this.n++;
    const i3 = i * 3;
    this.pos[i3] = x; this.pos[i3 + 1] = y; this.pos[i3 + 2] = z;
    this.vel[i3] = vx; this.vel[i3 + 1] = vy; this.vel[i3 + 2] = vz;
    this.life[i] = life; this.maxLife[i] = life;
    this.s0[i] = s0; this.s1[i] = s1;
    this.c0[i3] = c0.r; this.c0[i3 + 1] = c0.g; this.c0[i3 + 2] = c0.b;
    this.c1[i3] = c1.r; this.c1[i3 + 1] = c1.g; this.c1[i3 + 2] = c1.b;
    this.grav[i] = grav; this.drag[i] = drag;
  }

  update(dt) {
    let i = 0;
    while (i < this.n) {
      this.life[i] -= dt;
      if (this.life[i] <= 0) {
        // swap-remove with last
        const last = --this.n;
        if (i !== last) this.copy(last, i);
        continue;
      }
      const i3 = i * 3;
      const k = 1 - this.life[i] / this.maxLife[i];
      const dr = Math.max(0, 1 - this.drag[i] * dt);
      this.vel[i3] *= dr; this.vel[i3 + 1] = this.vel[i3 + 1] * dr - this.grav[i] * dt; this.vel[i3 + 2] *= dr;
      this.pos[i3] += this.vel[i3] * dt; this.pos[i3 + 1] += this.vel[i3 + 1] * dt; this.pos[i3 + 2] += this.vel[i3 + 2] * dt;
      if (this.pos[i3 + 1] < 0.02) { this.pos[i3 + 1] = 0.02; this.vel[i3 + 1] *= -0.3; }
      this.size[i] = this.s0[i] + (this.s1[i] - this.s0[i]) * k;
      this.alpha[i] = k < 0.15 ? k / 0.15 : 1 - (k - 0.15) / 0.85;
      this.col[i3] = this.c0[i3] + (this.c1[i3] - this.c0[i3]) * k;
      this.col[i3 + 1] = this.c0[i3 + 1] + (this.c1[i3 + 1] - this.c0[i3 + 1]) * k;
      this.col[i3 + 2] = this.c0[i3 + 2] + (this.c1[i3 + 2] - this.c0[i3 + 2]) * k;
      i++;
    }
    this.geo.setDrawRange(0, this.n);
    for (const name of ['position', 'pcolor', 'size', 'alpha']) this.geo.attributes[name].needsUpdate = true;
  }

  copy(from, to) {
    const f3 = from * 3, t3 = to * 3;
    for (const arr of [this.pos, this.vel, this.col, this.c0, this.c1]) {
      arr[t3] = arr[f3]; arr[t3 + 1] = arr[f3 + 1]; arr[t3 + 2] = arr[f3 + 2];
    }
    for (const arr of [this.size, this.alpha, this.life, this.maxLife, this.s0, this.s1, this.grav, this.drag]) arr[to] = arr[from];
  }
}

let glowTex = null;
export function glowTexture() {
  if (glowTex) return glowTex;
  const c = document.createElement('canvas');
  c.width = c.height = 128;
  const g = c.getContext('2d');
  const grd = g.createRadialGradient(64, 64, 0, 64, 64, 64);
  grd.addColorStop(0, 'rgba(255,255,255,1)');
  grd.addColorStop(0.25, 'rgba(255,255,255,0.6)');
  grd.addColorStop(0.6, 'rgba(255,255,255,0.12)');
  grd.addColorStop(1, 'rgba(255,255,255,0)');
  g.fillStyle = grd;
  g.fillRect(0, 0, 128, 128);
  glowTex = new THREE.CanvasTexture(c);
  glowTex.colorSpace = THREE.SRGBColorSpace;
  return glowTex;
}

const tmpA = new THREE.Color();
const tmpB = new THREE.Color();
const WHITE = new THREE.Color(1, 1, 1);

export class VFX {
  constructor(scene) {
    this.scene = scene;
    this.add = new ParticlePool(scene, 12000, true);
    this.norm = new ParticlePool(scene, 4000, false);
    this.lights = [];
    for (let i = 0; i < 8; i++) {
      const l = new THREE.PointLight(0xffffff, 0, 10, 2);
      l.userData = { t: 0, dur: 1, peak: 0, owner: null };
      scene.add(l);
      this.lights.push(l);
    }
    this.shells = [];
    this.shellGeo = new THREE.IcosahedronGeometry(1, 2);
    this.ringGeo = new THREE.RingGeometry(0.85, 1, 48);
    this.shake = 0;
  }

  setScale(px) {
    this.add.mat.uniforms.uScale.value = px;
    this.norm.mat.uniforms.uScale.value = px;
  }

  // Generic burst. opts: pos, count, speed, color, color2, size, size2, life, gravity, drag, dir, cone, additive
  burst(o) {
    const pool = o.additive === false ? this.norm : this.add;
    tmpA.set(o.color || '#ffffff');
    tmpB.set(o.color2 || o.color || '#ffffff');
    const count = Math.min(400, o.count || 20);
    const sp = o.speed ?? 6;
    for (let i = 0; i < count; i++) {
      let vx, vy, vz;
      if (o.dir) {
        const cone = o.cone ?? 0.4;
        vx = o.dir.x + (Math.random() - 0.5) * cone * 2;
        vy = o.dir.y + (Math.random() - 0.5) * cone * 2;
        vz = o.dir.z + (Math.random() - 0.5) * cone * 2;
      } else {
        // random direction on sphere
        const u = Math.random() * 2 - 1, th = Math.random() * Math.PI * 2, s = Math.sqrt(1 - u * u);
        vx = s * Math.cos(th); vy = u; vz = s * Math.sin(th);
      }
      const m = sp * (0.35 + Math.random() * 0.65);
      const spread = o.spread || 0;
      const life = (o.life ?? 0.8) * (0.6 + Math.random() * 0.6);
      const sz = (o.size ?? 1) * (0.6 + Math.random() * 0.8);
      pool.spawn(
        o.pos.x + (Math.random() - 0.5) * spread, o.pos.y + (Math.random() - 0.5) * spread, o.pos.z + (Math.random() - 0.5) * spread,
        vx * m, vy * m + (o.up || 0), vz * m, life, sz, o.size2 ?? sz * 0.2,
        Math.random() < 0.5 ? tmpA : tmpB, o.fade === false ? tmpA : (o.toWhite ? WHITE : tmpB), o.gravity ?? 0, o.drag ?? 1.5,
      );
    }
  }

  // Single particle (for trails)
  puff(pos, color, size = 0.6, life = 0.4, vel = null, additive = true) {
    tmpA.set(color);
    const pool = additive ? this.add : this.norm;
    pool.spawn(pos.x, pos.y, pos.z, vel ? vel.x : (Math.random() - 0.5), vel ? vel.y : (Math.random() - 0.5) + 0.3, vel ? vel.z : (Math.random() - 0.5),
      life, size, size * 0.1, tmpA, tmpA, 0, 2);
  }

  flash(pos, color, intensity = 30, distance = 12, dur = 0.35) {
    let best = null;
    for (const l of this.lights) {
      if (!l.userData.owner && (!best || l.intensity < best.intensity)) best = l;
    }
    if (!best) return;
    best.position.copy(pos);
    best.color.set(color);
    best.distance = distance;
    best.userData.t = 0; best.userData.dur = dur; best.userData.peak = intensity;
    best.intensity = intensity;
  }

  // Attach a persistent light to an object (projectile). Returns light or null.
  claimLight(owner, color, intensity, distance) {
    const l = this.lights.find((x) => !x.userData.owner && x.intensity < 0.05);
    if (!l) return null;
    l.userData.owner = owner;
    l.color.set(color);
    l.intensity = intensity;
    l.distance = distance;
    return l;
  }

  releaseLight(l) {
    if (!l) return;
    l.userData.owner = null;
    l.userData.t = 0; l.userData.dur = 0.15; l.userData.peak = l.intensity;
  }

  shell(pos, color, radius, dur = 0.4, opacity = 0.6) {
    const m = new THREE.Mesh(this.shellGeo, new THREE.MeshBasicMaterial({
      color: new THREE.Color(color).multiplyScalar(1.6), transparent: true, opacity, blending: THREE.AdditiveBlending, depthWrite: false,
    }));
    m.position.copy(pos);
    m.scale.setScalar(0.1);
    this.scene.add(m);
    this.shells.push({ m, t: 0, dur, radius, opacity, ring: false });
  }

  ring(pos, color, radius, dur = 0.5) {
    const m = new THREE.Mesh(this.ringGeo, new THREE.MeshBasicMaterial({
      color: new THREE.Color(color).multiplyScalar(2), transparent: true, opacity: 0.9, blending: THREE.AdditiveBlending, depthWrite: false, side: THREE.DoubleSide,
    }));
    m.position.copy(pos);
    m.position.y = Math.max(0.05, pos.y);
    m.rotation.x = -Math.PI / 2;
    m.scale.setScalar(0.1);
    this.scene.add(m);
    this.shells.push({ m, t: 0, dur, radius, opacity: 0.9, ring: true });
  }

  update(dt) {
    this.add.update(dt);
    this.norm.update(dt);
    for (const l of this.lights) {
      if (l.userData.owner) continue;
      if (l.intensity > 0) {
        l.userData.t += dt;
        const k = Math.min(1, l.userData.t / l.userData.dur);
        l.intensity = l.userData.peak * (1 - k) * (1 - k);
        if (k >= 1) l.intensity = 0;
      }
    }
    for (let i = this.shells.length - 1; i >= 0; i--) {
      const s = this.shells[i];
      s.t += dt;
      const k = Math.min(1, s.t / s.dur);
      const e = 1 - (1 - k) * (1 - k) * (1 - k);
      s.m.scale.setScalar(Math.max(0.01, s.radius * e));
      s.m.material.opacity = s.opacity * (1 - k);
      if (k >= 1) {
        this.scene.remove(s.m);
        s.m.material.dispose();
        this.shells.splice(i, 1);
      }
    }
    this.shake = Math.max(0, this.shake - dt * 2.5);
  }
}
