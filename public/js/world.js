import * as THREE from 'three';
import { ARENA_RADIUS } from './physics.js';

// Low-poly arena: stone courtyard, ruined pillars, towers, braziers, mountains.

const rand = (a, b) => a + Math.random() * (b - a);

function faceColors(geo, base, jitter = 0.08) {
  const g = geo.index ? geo.toNonIndexed() : geo;
  const pos = g.attributes.position;
  const colors = new Float32Array(pos.count * 3);
  const c = new THREE.Color();
  const b = new THREE.Color(base);
  for (let i = 0; i < pos.count; i += 3) {
    c.copy(b).offsetHSL(rand(-0.01, 0.01), rand(-0.05, 0.05), rand(-jitter, jitter));
    for (let k = 0; k < 3; k++) { colors[(i + k) * 3] = c.r; colors[(i + k) * 3 + 1] = c.g; colors[(i + k) * 3 + 2] = c.b; }
  }
  g.setAttribute('color', new THREE.BufferAttribute(colors, 3));
  g.computeVertexNormals();
  return g;
}

const MAT = new THREE.MeshStandardMaterial({ vertexColors: true, flatShading: true, roughness: 0.92, metalness: 0 });

function mesh(geo, color, jitter) {
  const m = new THREE.Mesh(faceColors(geo, color, jitter), MAT);
  m.castShadow = true;
  m.receiveShadow = true;
  return m;
}

export class World {
  constructor(scene, physics, vfx) {
    this.scene = scene;
    this.physics = physics;
    this.vfx = vfx;
    this.braziers = [];
    this.clouds = [];
    this.group = new THREE.Group();
    scene.add(this.group);
    this.buildSky();
    this.buildLights();
    this.buildGround();
    this.buildWalls();
    this.buildPillars();
    this.buildCover();
    this.buildPlatforms();
    this.buildBraziers();
    this.buildScenery();
  }

  buildSky() {
    const geo = new THREE.SphereGeometry(400, 32, 16);
    const mat = new THREE.ShaderMaterial({
      side: THREE.BackSide, depthWrite: false,
      uniforms: { top: { value: new THREE.Color('#1c2a6b') }, mid: { value: new THREE.Color('#c46aa0') }, bot: { value: new THREE.Color('#ffb36b') } },
      vertexShader: 'varying vec3 vp; void main(){ vp = normalize(position); gl_Position = projectionMatrix * modelViewMatrix * vec4(position,1.0); }',
      fragmentShader: `uniform vec3 top; uniform vec3 mid; uniform vec3 bot; varying vec3 vp;
        void main(){ float h = vp.y; vec3 c = h > 0.12 ? mix(mid, top, smoothstep(0.12, 0.6, h)) : mix(bot, mid, smoothstep(-0.05, 0.12, h));
        gl_FragColor = vec4(c, 1.0); }`,
    });
    const sky = new THREE.Mesh(geo, mat);
    sky.renderOrder = -1;
    this.scene.add(sky);
    // sun disc
    const sun = new THREE.Mesh(new THREE.CircleGeometry(14, 32), new THREE.MeshBasicMaterial({ color: new THREE.Color('#ffd9a0').multiplyScalar(3), fog: false }));
    sun.position.set(-160, 70, -300);
    sun.lookAt(0, 0, 0);
    this.scene.add(sun);
    this.scene.fog = new THREE.Fog('#d48a9a', 70, 330);
  }

  buildLights() {
    this.scene.add(new THREE.HemisphereLight('#ffd8c0', '#4a3a6a', 1.1));
    const sun = new THREE.DirectionalLight('#ffd6a0', 2.4);
    sun.position.set(-40, 60, -60);
    sun.castShadow = true;
    sun.shadow.mapSize.set(2048, 2048);
    const s = sun.shadow.camera;
    s.left = -60; s.right = 60; s.top = 60; s.bottom = -60; s.near = 10; s.far = 200;
    sun.shadow.bias = -0.0005;
    sun.shadow.normalBias = 0.04;
    this.scene.add(sun);
    this.sun = sun;
  }

  buildGround() {
    // outer meadow
    const outer = new THREE.CircleGeometry(260, 64, 0, Math.PI * 2);
    outer.rotateX(-Math.PI / 2);
    const om = mesh(outer, '#5f8f3a', 0.06);
    om.position.y = -0.02;
    om.castShadow = false;
    this.group.add(om);
    // arena floor: rings of stone tiles with sand center
    const floor = new THREE.CircleGeometry(ARENA_RADIUS + 2, 72, 0, Math.PI * 2);
    floor.rotateX(-Math.PI / 2);
    const fm = mesh(floor, '#c9a978', 0.06);
    fm.castShadow = false;
    this.group.add(fm);
    // stone tile rings
    for (let ring = 0; ring < 3; ring++) {
      const r0 = 9 + ring * 13, r1 = r0 + 3.2;
      const segs = 24 + ring * 12;
      for (let i = 0; i < segs; i++) {
        const a0 = (i / segs) * Math.PI * 2 + 0.01, a1 = ((i + 1) / segs) * Math.PI * 2 - 0.01;
        const g = new THREE.RingGeometry(r0, r1, 2, 1, a0, a1 - a0);
        g.rotateX(-Math.PI / 2);
        const m = mesh(g, ring === 1 ? '#8f8a96' : '#9c9488', 0.1);
        m.position.y = 0.012 + Math.random() * 0.006;
        m.castShadow = false;
        this.group.add(m);
      }
    }
    // central rune circle
    const runeMat = new THREE.MeshBasicMaterial({ color: new THREE.Color('#9a6bff').multiplyScalar(1.4), transparent: true, opacity: 0.85 });
    const rune = new THREE.Mesh(new THREE.RingGeometry(5.2, 5.6, 64), runeMat);
    rune.rotation.x = -Math.PI / 2; rune.position.y = 0.03;
    this.group.add(rune);
    const rune2 = new THREE.Mesh(new THREE.RingGeometry(3.6, 3.75, 6), runeMat);
    rune2.rotation.x = -Math.PI / 2; rune2.position.y = 0.03;
    this.group.add(rune2);
    this.runes = [rune, rune2];
    const disk = mesh(new THREE.CylinderGeometry(6, 6.3, 0.25, 24), '#7d7889', 0.08);
    disk.position.y = 0.0;
    this.group.add(disk);
    this.physics.addCyl({ x: 0, z: 0, r: 6.1, y0: -1, y1: 0.12, noProjectile: true });
  }

  buildWalls() {
    const R = ARENA_RADIUS + 1.6;
    const segs = 40;
    for (let i = 0; i < segs; i++) {
      const a = (i / segs) * Math.PI * 2;
      const len = (2 * Math.PI * R) / segs + 0.3;
      const h = 5 + (i % 7 === 3 ? -2.2 : 0) + rand(-0.3, 0.3); // a few broken sections
      const w = mesh(new THREE.BoxGeometry(len, h, 2.2), '#8d8494', 0.1);
      w.position.set(Math.cos(a) * R, h / 2, Math.sin(a) * R);
      w.rotation.y = -a + Math.PI / 2;
      this.group.add(w);
      // crenellations
      if (h > 4) {
        for (let k = -1; k <= 1; k += 2) {
          const c = mesh(new THREE.BoxGeometry(len * 0.3, 0.9, 2.2), '#81788a', 0.1);
          c.position.set(Math.cos(a) * R, h + 0.45, Math.sin(a) * R);
          c.rotation.y = w.rotation.y;
          c.translateX(k * len * 0.25);
          this.group.add(c);
        }
      }
    }
    // towers
    const bannerColors = ['#b4232f', '#2f4fb4', '#d49b1f', '#5a2a8a'];
    for (let i = 0; i < 8; i++) {
      const a = (i / 8) * Math.PI * 2 + Math.PI / 8;
      const x = Math.cos(a) * (R + 1), z = Math.sin(a) * (R + 1);
      const t = mesh(new THREE.CylinderGeometry(3.2, 3.6, 11, 10), '#9a91a0', 0.1);
      t.position.set(x, 5.5, z);
      this.group.add(t);
      const roof = mesh(new THREE.ConeGeometry(4.1, 5.5, 10), i % 2 ? '#4b3a8c' : '#8c2f3a', 0.08);
      roof.position.set(x, 13.7, z);
      this.group.add(roof);
      const flag = mesh(new THREE.BoxGeometry(0.1, 4, 1.8), bannerColors[i % 4], 0.05);
      flag.position.set(x - Math.cos(a) * 3.3, 7, z - Math.sin(a) * 3.3);
      flag.rotation.y = -a;
      this.group.add(flag);
    }
  }

  buildPillars() {
    const n = 8;
    for (let i = 0; i < n; i++) {
      const a = (i / n) * Math.PI * 2 + Math.PI / 8;
      const r = 17;
      const x = Math.cos(a) * r, z = Math.sin(a) * r;
      const broken = i % 3 === 1;
      const h = broken ? rand(2.2, 3.5) : 7.5;
      const p = mesh(new THREE.CylinderGeometry(0.85, 1, h, 8), '#bdb3a6', 0.08);
      p.position.set(x, h / 2, z);
      this.group.add(p);
      const base = mesh(new THREE.BoxGeometry(2.4, 0.6, 2.4), '#9e9588', 0.08);
      base.position.set(x, 0.3, z);
      this.group.add(base);
      if (!broken) {
        const cap = mesh(new THREE.BoxGeometry(2.2, 0.5, 2.2), '#a59c90', 0.08);
        cap.position.set(x, h + 0.25, z);
        this.group.add(cap);
      } else {
        const chunk = mesh(new THREE.CylinderGeometry(0.85, 0.85, 2.6, 8), '#b0a698', 0.08);
        chunk.position.set(x + Math.cos(a + 1) * 2.2, 0.8, z + Math.sin(a + 1) * 2.2);
        chunk.rotation.set(Math.PI / 2, a, 0.2);
        this.group.add(chunk);
      }
      this.physics.addCyl({ x, z, r: 1.05, y0: 0, y1: broken ? h : h + 0.5 });
    }
  }

  buildCover() {
    const spots = [[9, 26, 0.3], [-11, -27, 1.2], [28, -9, 0.9], [-27, 12, 2.1], [32, 22, 0.4], [-33, -18, 2.6], [5, -35, 0.1], [-6, 36, 1.7], [36, -28, 0.6], [-37, 28, 2.4]];
    for (const [x, z, yaw] of spots) {
      const w = rand(3, 4.5), h = rand(1.3, 2), d = 1.1;
      const b = mesh(new THREE.BoxGeometry(w, h, d), '#8e8578', 0.12);
      b.position.set(x, h / 2, z);
      b.rotation.y = yaw;
      this.group.add(b);
      const top = mesh(new THREE.BoxGeometry(w * 0.45, 0.45, d * 0.9), '#867d70', 0.1);
      top.position.set(x, h + 0.22, z);
      top.rotation.y = yaw + 0.1;
      this.group.add(top);
      this.physics.addBox({ x, z, y0: 0, y1: h, hx: w / 2, hz: d / 2, yaw });
    }
  }

  buildPlatforms() {
    for (const s of [-1, 1]) {
      const x = s * 30, z = s * -2;
      const plat = mesh(new THREE.BoxGeometry(7, 1.2, 7), '#9a8f84', 0.1);
      plat.position.set(x, 0.6, z);
      this.group.add(plat);
      this.physics.addBox({ x, z, y0: 0, y1: 1.2, hx: 3.5, hz: 3.5 });
      // steps toward center
      for (let k = 0; k < 2; k++) {
        const h = 0.4 * (k + 1);
        const st = mesh(new THREE.BoxGeometry(1.4, h, 3), '#a39889', 0.1);
        const sx = x - s * (3.5 + 1.4 * (2 - k) - 0.7);
        st.position.set(sx, h / 2, z);
        this.group.add(st);
        this.physics.addBox({ x: sx, z, y0: 0, y1: h, hx: 0.7, hz: 1.5 });
      }
      // little shrine arch on platform
      for (const dz of [-2.6, 2.6]) {
        const col = mesh(new THREE.BoxGeometry(0.7, 3.4, 0.7), '#bdb3a6', 0.08);
        col.position.set(x + s * 2.4, 1.2 + 1.7, z + dz);
        this.group.add(col);
        this.physics.addBox({ x: x + s * 2.4, z: z + dz, y0: 1.2, y1: 4.6, hx: 0.35, hz: 0.35 });
      }
      const lintel = mesh(new THREE.BoxGeometry(1, 0.6, 6.4), '#a99f92', 0.08);
      lintel.position.set(x + s * 2.4, 4.9, z);
      this.group.add(lintel);
    }
  }

  buildBraziers() {
    const pts = [[8, 8], [-8, 8], [8, -8], [-8, -8]];
    for (const [x, z] of pts) {
      const stand = mesh(new THREE.CylinderGeometry(0.25, 0.4, 1.2, 6), '#4a3f3a', 0.05);
      stand.position.set(x, 0.6, z);
      this.group.add(stand);
      const bowl = mesh(new THREE.CylinderGeometry(0.75, 0.4, 0.45, 8), '#3a302b', 0.05);
      bowl.position.set(x, 1.35, z);
      this.group.add(bowl);
      const light = new THREE.PointLight('#ff9a40', 6, 14, 2);
      light.position.set(x, 2.2, z);
      this.scene.add(light);
      this.braziers.push({ pos: new THREE.Vector3(x, 1.6, z), light, t: Math.random() * 10 });
      this.physics.addCyl({ x, z, r: 0.6, y0: 0, y1: 1.5 });
    }
  }

  buildScenery() {
    // trees outside the wall
    for (let i = 0; i < 120; i++) {
      const a = Math.random() * Math.PI * 2, r = rand(56, 130);
      const x = Math.cos(a) * r, z = Math.sin(a) * r;
      const s = rand(0.8, 1.8);
      const trunk = mesh(new THREE.CylinderGeometry(0.25 * s, 0.35 * s, 2 * s, 5), '#5a3d28', 0.05);
      trunk.position.set(x, s, z);
      trunk.castShadow = false;
      this.group.add(trunk);
      const pine = Math.random() < 0.6;
      const crown = pine
        ? mesh(new THREE.ConeGeometry(1.6 * s, 4.5 * s, 7), Math.random() < 0.5 ? '#2f6b3a' : '#3d7d35', 0.06)
        : mesh(new THREE.IcosahedronGeometry(1.8 * s, 0), '#6b9a3a', 0.08);
      crown.position.set(x, (pine ? 4 : 3.2) * s, z);
      crown.castShadow = false;
      this.group.add(crown);
    }
    // mountains
    for (let i = 0; i < 26; i++) {
      const a = (i / 26) * Math.PI * 2 + rand(-0.1, 0.1), r = rand(190, 250);
      const h = rand(50, 120);
      const m = mesh(new THREE.ConeGeometry(rand(40, 70), h, 6), i % 2 ? '#6b5a8a' : '#7d6a90', 0.05);
      m.position.set(Math.cos(a) * r, h / 2 - 2, Math.sin(a) * r);
      m.rotation.y = Math.random() * 3;
      m.castShadow = false; m.receiveShadow = false;
      this.group.add(m);
      if (h > 80) {
        const cap = mesh(new THREE.ConeGeometry(14, 22, 6), '#f4ecf4', 0.03);
        cap.position.set(m.position.x, h - 13, m.position.z);
        cap.rotation.y = m.rotation.y;
        cap.castShadow = false;
        this.group.add(cap);
      }
    }
    // clouds
    const cmat = new THREE.MeshStandardMaterial({ color: '#fff0f4', emissive: '#a07890', flatShading: true, roughness: 1, transparent: true, opacity: 0.9, fog: false });
    for (let i = 0; i < 16; i++) {
      const c = new THREE.Group();
      for (let k = 0; k < 4; k++) {
        const b = new THREE.Mesh(new THREE.IcosahedronGeometry(rand(5, 9), 0), cmat);
        b.position.set(k * 7 - 10, rand(-1, 2), rand(-3, 3));
        b.scale.y = 0.5;
        c.add(b);
      }
      const a = Math.random() * Math.PI * 2, r = rand(60, 200);
      c.position.set(Math.cos(a) * r, rand(55, 90), Math.sin(a) * r);
      this.scene.add(c);
      this.clouds.push(c);
    }
  }

  update(dt, time) {
    for (const b of this.braziers) {
      b.t += dt;
      b.light.intensity = 5 + Math.sin(b.t * 13) * 0.8 + Math.sin(b.t * 7.3) * 0.8;
      if (Math.random() < 0.6) {
        this.vfx.puff(
          { x: b.pos.x + rand(-0.3, 0.3), y: b.pos.y, z: b.pos.z + rand(-0.3, 0.3) },
          Math.random() < 0.5 ? '#ff7a20' : '#ffc040', rand(0.5, 0.9), rand(0.4, 0.8),
          { x: rand(-0.2, 0.2), y: rand(1.5, 2.8), z: rand(-0.2, 0.2) },
        );
      }
    }
    for (const c of this.clouds) {
      c.position.x += dt * 1.2;
      if (c.position.x > 220) c.position.x = -220;
    }
    this.runes[0].material.opacity = 0.6 + Math.sin(time * 2) * 0.25;
    this.runes[1].rotation.z += dt * 0.2;
  }
}
