import * as THREE from 'three';
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js';
import * as T from './terrain.js';

// Builds the medieval valley. Static scenery is merged into a few big meshes
// (one draw call each); trees, grass, flowers and rocks are instanced.

function mulberry32(a) {
  return () => { a |= 0; a = (a + 0x6D2B79F5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
const rng = mulberry32(1337);
const R = (a, b) => a + rng() * (b - a);
const PI = Math.PI;

// ---------- geometry batching ----------
const _m = new THREE.Matrix4(), _q = new THREE.Quaternion(), _e = new THREE.Euler(), _v = new THREE.Vector3(), _s = new THREE.Vector3();
class Batch {
  constructor() { this.geos = []; }
  add(geo, color, o = {}) {
    const g = geo.index ? geo.toNonIndexed() : geo.clone();
    for (const k of Object.keys(g.attributes)) if (k !== 'position') g.deleteAttribute(k);
    _e.set(o.rx || 0, o.ry || 0, o.rz || 0, 'YXZ');
    _m.compose(_v.set(o.x || 0, o.y || 0, o.z || 0), _q.setFromEuler(_e), _s.set(o.sx || 1, o.sy || 1, o.sz || 1));
    g.applyMatrix4(_m);
    const pos = g.attributes.position;
    const col = new Float32Array(pos.count * 3);
    const base = new THREE.Color(color);
    const c = new THREE.Color();
    const j = o.jitter ?? 0.06;
    const glow = o.glow || 1;
    for (let i = 0; i < pos.count; i += 3) {
      c.copy(base);
      if (j) c.offsetHSL(R(-0.008, 0.008), R(-0.03, 0.03), R(-j, j));
      for (let k = 0; k < 3; k++) { col[(i + k) * 3] = c.r * glow; col[(i + k) * 3 + 1] = c.g * glow; col[(i + k) * 3 + 2] = c.b * glow; }
    }
    g.setAttribute('color', new THREE.BufferAttribute(col, 3));
    g.computeVertexNormals();
    this.geos.push(g);
  }
  build(material, shadows = true) {
    const mesh = new THREE.Mesh(mergeGeometries(this.geos), material);
    mesh.castShadow = shadows; mesh.receiveShadow = true;
    this.geos = [];
    return mesh;
  }
}

// triangular prism roof, ridge along local X, base at y=0
function prismGeo(w, h, d) {
  const a = [-w / 2, 0, -d / 2], b = [w / 2, 0, -d / 2], c = [w / 2, 0, d / 2], e = [-w / 2, 0, d / 2];
  const r1 = [-w / 2, h, 0], r2 = [w / 2, h, 0];
  const tris = [];
  const tri = (p, q, s, out) => {
    const ux = q[0] - p[0], uy = q[1] - p[1], uz = q[2] - p[2], vx = s[0] - p[0], vy = s[1] - p[1], vz = s[2] - p[2];
    const nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
    if (nx * out[0] + ny * out[1] + nz * out[2] < 0) tris.push(...p, ...s, ...q); else tris.push(...p, ...q, ...s);
  };
  tri(a, b, r2, [0, 1, -1]); tri(a, r2, r1, [0, 1, -1]);
  tri(e, c, r2, [0, 1, 1]); tri(e, r2, r1, [0, 1, 1]);
  tri(a, e, r1, [-1, 0, 0]); tri(b, c, r2, [1, 0, 0]);
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(tris, 3));
  return g;
}

const GEO = {
  box: new THREE.BoxGeometry(1, 1, 1),
  cyl6: new THREE.CylinderGeometry(1, 1, 1, 6),
  cone4: new THREE.ConeGeometry(1, 1, 4),
  cone8: new THREE.ConeGeometry(1, 1, 8),
  cone10: new THREE.ConeGeometry(1, 1, 10),
  ico: new THREE.IcosahedronGeometry(1, 0),
  dodec: new THREE.DodecahedronGeometry(1, 0),
};

const COL = {
  stone: '#a39d92', stoneDark: '#7e786f', stoneLight: '#b8b1a4', slate: '#4d5872', redRoof: '#9a4a36', thatch: '#c4a35a',
  wood: '#6b4a2e', woodDark: '#45301f', plaster: '#e8dec6', timber: '#4a3424', moss: '#6f7d4a', banner: '#a51f2c', gold: '#e2b84a',
  hay: '#d8b860', cloth1: '#b83a3a', cloth2: '#3a5ab8', cloth3: '#e8d8a0', iron: '#4a4a52', window: '#ffc870',
};

export class World {
  constructor(scene, physics, vfx) {
    this.scene = scene;
    this.physics = physics;
    this.vfx = vfx;
    this.S = new Batch();      // solid stuff
    this.L = new Batch();      // glowing stuff (windows, runes, coals)
    this.flames = [];          // positions that emit fire particles
    this.animated = [];        // windmill sails etc.
    this.mapShapes = [];       // footprints for the minimap
    this.trees = [];
    this.pickupSpots = [];
    this.dummySpots = [];
    this.clouds = [];
    this.time = 0;
    this.buildSky();
    this.buildLights();
    this.buildTerrain();
    this.buildWater();
    this.buildCastle();
    this.buildVillage();
    this.buildBridgeAndFord();
    this.buildRuins();
    this.buildShrine();
    this.buildWindmill();
    this.buildLakeDock();
    this.buildCamp();
    this.buildFarm();
    this.buildTrees();
    this.buildGrass();
    this.buildRocks();
    this.buildFarScenery();
    scene.add(this.S.build(new THREE.MeshStandardMaterial({ vertexColors: true, flatShading: true, roughness: 0.92 })));
    scene.add(this.L.build(new THREE.MeshBasicMaterial({ vertexColors: true }), false));
    const C = T.CASTLE;
    this.playerSpawn = {
      battle: { pos: new THREE.Vector3(C.x, 0, C.z + C.hd + 7), yaw: Math.PI },
      practice: { pos: new THREE.Vector3(C.x - 4, 0, C.z + 15), yaw: Math.PI * 0.35 },
    };
    for (const s of Object.values(this.playerSpawn)) s.pos.y = T.heightAt(s.pos.x, s.pos.z);
  }

  // ---------- helpers ----------
  // Box with its bottom at y. collide: add a collider. map: draw on the minimap.
  box(w, h, d, x, y, z, o = {}) {
    (o.batch || this.S).add(GEO.box, o.color || COL.stone, { x, y: y + h / 2, z, sx: w, sy: h, sz: d, ry: o.ry || 0, rx: o.rx || 0, rz: o.rz || 0, jitter: o.jitter, glow: o.glow });
    if (o.collide) this.physics.addBox({ x, z, y0: o.y0 ?? y, y1: o.y1 ?? y + h, hx: w / 2, hz: d / 2, yaw: o.ry || 0 });
    if (o.map) this.mapShapes.push({ kind: 'box', x, z, hx: w / 2, hz: d / 2, yaw: o.ry || 0, color: o.map });
  }

  cyl(rt, rb, h, x, y, z, o = {}) {
    (o.batch || this.S).add(new THREE.CylinderGeometry(rt, rb, h, o.seg || 10), o.color || COL.stone,
      { x, y: y + h / 2, z, ry: o.ry || 0, rx: o.rx || 0, rz: o.rz || 0, jitter: o.jitter, glow: o.glow });
    if (o.collide) this.physics.addCyl({ x, z, r: Math.max(rt, rb), y0: o.y0 ?? y, y1: o.y1 ?? y + h });
    if (o.map) this.mapShapes.push({ kind: 'cyl', x, z, r: Math.max(rt, rb), color: o.map });
  }

  cone(r, h, x, y, z, o = {}) {
    (o.batch || this.S).add(o.geo || GEO.cone10, o.color || COL.slate, { x, y: y + h / 2, z, sx: r, sy: h, sz: r, ry: o.ry || 0, jitter: o.jitter, glow: o.glow });
  }

  local(cx, cz, yaw, lx, lz) {
    const c = Math.cos(yaw), s = Math.sin(yaw);
    return [cx + c * lx + s * lz, cz - s * lx + c * lz];
  }

  // ---------- sky & light ----------
  buildSky() {
    const mat = new THREE.ShaderMaterial({
      side: THREE.BackSide, depthWrite: false, fog: false,
      uniforms: {
        top: { value: new THREE.Color('#3a6cb4') }, mid: { value: new THREE.Color('#9fbde0') }, hor: { value: new THREE.Color('#f6cf9c') },
        sunDir: { value: new THREE.Vector3(-0.62, 0.3, -0.72).normalize() },
      },
      vertexShader: 'varying vec3 vp; void main(){ vp = normalize(position); gl_Position = projectionMatrix * modelViewMatrix * vec4(position,1.0); }',
      fragmentShader: `uniform vec3 top; uniform vec3 mid; uniform vec3 hor; uniform vec3 sunDir; varying vec3 vp;
        void main(){
          float h = vp.y;
          vec3 c = mix(hor, mid, smoothstep(-0.02, 0.18, h));
          c = mix(c, top, smoothstep(0.18, 0.75, h));
          float s = max(dot(normalize(vp), sunDir), 0.0);
          c += vec3(1.0, 0.75, 0.45) * pow(s, 12.0) * 0.55 + vec3(1.0, 0.9, 0.7) * pow(s, 900.0) * 6.0;
          gl_FragColor = vec4(c, 1.0);
        }`,
    });
    this.sky = new THREE.Mesh(new THREE.SphereGeometry(600, 32, 16), mat);
    this.sky.renderOrder = -1;
    this.scene.add(this.sky);
    this.scene.fog = new THREE.Fog('#e2c6a4', 70, 330);
    const cmat = new THREE.MeshStandardMaterial({ color: '#ffffff', emissive: '#c8a8a0', emissiveIntensity: 0.5, flatShading: true, roughness: 1, fog: false });
    for (let i = 0; i < 22; i++) {
      const c = new THREE.Group();
      const n = 3 + Math.floor(R(0, 4));
      for (let k = 0; k < n; k++) {
        const b = new THREE.Mesh(GEO.ico, cmat);
        b.scale.set(R(6, 11), R(3, 5), R(5, 8));
        b.position.set(k * 8 - n * 4, R(-1, 2), R(-3, 3));
        c.add(b);
      }
      const a = R(0, PI * 2), r = R(80, 320);
      c.position.set(Math.cos(a) * r, R(70, 110), Math.sin(a) * r);
      c.rotation.y = R(0, PI);
      this.scene.add(c);
      this.clouds.push(c);
    }
  }

  buildLights() {
    this.scene.add(new THREE.HemisphereLight('#cfe0ff', '#6a5a40', 1.15));
    const sun = new THREE.DirectionalLight('#ffdcae', 2.7);
    this.sunDir = new THREE.Vector3(-0.62, 0.55, -0.72).normalize();
    sun.castShadow = true;
    sun.shadow.mapSize.set(2048, 2048);
    const s = sun.shadow.camera;
    s.left = -45; s.right = 45; s.top = 45; s.bottom = -45; s.near = 1; s.far = 260;
    sun.shadow.bias = -0.0004;
    sun.shadow.normalBias = 0.05;
    this.scene.add(sun);
    this.scene.add(sun.target);
    this.sun = sun;
  }

  // Keep the shadow box around the player, snapped to avoid shimmering.
  focus(p) {
    const step = 0.5;
    const x = Math.round(p.x / step) * step, z = Math.round(p.z / step) * step;
    this.sun.target.position.set(x, p.y, z);
    this.sun.position.set(x, p.y, z).addScaledVector(this.sunDir, 120);
    this.sky.position.set(p.x, 0, p.z);
  }

  // ---------- terrain & water ----------
  buildTerrain() {
    const N = T.N, H = T.MAP_HALF, C = T.CELL;
    const pos = new Float32Array(N * N * 6 * 3);
    const col = new Float32Array(N * N * 6 * 3);
    let k = 0;
    const put = (ix, iz, c) => {
      pos[k] = -H + ix * C; pos[k + 1] = T.gridHeight(ix, iz); pos[k + 2] = -H + iz * C;
      col[k] = c[0]; col[k + 1] = c[1]; col[k + 2] = c[2];
      k += 3;
    };
    const tris = [[[0, 0], [0, 1], [1, 0]], [[1, 0], [0, 1], [1, 1]]];
    for (let iz = 0; iz < N; iz++) {
      for (let ix = 0; ix < N; ix++) {
        for (const t of tris) {
          let cx = 0, cz = 0, ch = 0;
          for (const [a, b] of t) { cx += -H + (ix + a) * C; cz += -H + (iz + b) * C; ch += T.gridHeight(ix + a, iz + b); }
          cx /= 3; cz /= 3; ch /= 3;
          const c = T.colorAt(cx, cz, ch, T.slopeAt(cx, cz));
          const j = (T.rand2(cx, cz) - 0.5) * 0.05;
          const cc = [c[0] + j, c[1] + j, c[2] + j];
          for (const [a, b] of t) put(ix + a, iz + b, cc);
        }
      }
    }
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.BufferAttribute(pos, 3));
    g.setAttribute('color', new THREE.BufferAttribute(col, 3));
    g.computeVertexNormals();
    // the geometry is not indexed, so these normals are already per face (flat look without
    // derivative-based flat shading, which can give NaN pixels at grazing angles)
    const m = new THREE.Mesh(g, new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 0.95 }));
    m.receiveShadow = true;
    m.castShadow = true;
    this.scene.add(m);
  }

  buildWater() {
    const c = document.createElement('canvas');
    c.width = c.height = 256;
    const g = c.getContext('2d');
    const img = g.createImageData(256, 256);
    for (let y = 0; y < 256; y++) for (let x = 0; x < 256; x++) {
      const t = (2 * PI) / 256;
      const a = Math.sin(x * t * 3 + Math.sin(y * t * 2) * 2) * 0.5 + Math.sin(y * t * 5 + x * t) * 0.5;
      const b = Math.cos(y * t * 3 + Math.sin(x * t * 4) * 2) * 0.5 + Math.cos(x * t * 6 - y * t * 2) * 0.5;
      const i = (y * 256 + x) * 4;
      img.data[i] = 128 + a * 50; img.data[i + 1] = 128 + b * 50; img.data[i + 2] = 255; img.data[i + 3] = 255;
    }
    g.putImageData(img, 0, 0);
    const tex = new THREE.CanvasTexture(c);
    tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
    tex.repeat.set(40, 40);
    this.waterTex = tex;
    const mat = new THREE.MeshStandardMaterial({
      color: '#3d8fae', roughness: 0.08, metalness: 0.15, transparent: true, opacity: 0.82, normalMap: tex,
      normalScale: new THREE.Vector2(0.35, 0.35),
    });
    const w = new THREE.Mesh(new THREE.PlaneGeometry(T.MAP_HALF * 2, T.MAP_HALF * 2), mat);
    w.rotation.x = -PI / 2;
    w.position.y = T.WATER_Y;
    w.receiveShadow = true;
    this.scene.add(w);
  }

  // ---------- castle ----------
  buildCastle() {
    const { x: cx, z: cz, hw, hd, ground: G } = T.CASTLE;
    const wallH = 7.5, th = 2.6;
    const wall = (x1, z1, x2, z2) => {
      const dx = x2 - x1, dz = z2 - z1, len = Math.hypot(dx, dz);
      const yaw = Math.atan2(-dz, dx);
      const mx = (x1 + x2) / 2, mz = (z1 + z2) / 2;
      this.box(len, wallH + 3, th, mx, G - 3, mz, { ry: yaw, color: COL.stone, collide: true, jitter: 0.07, map: '#9a958c' });
      this.box(len, 1.4, th + 0.5, mx, G - 0.4, mz, { ry: yaw, color: COL.stoneDark });
      this.box(len, 0.35, th + 0.25, mx, G + wallH - 1.2, mz, { ry: yaw, color: COL.stoneLight });
      const lzx = Math.sin(yaw), lzz = Math.cos(yaw);
      const out = (mx - cx) * lzx + (mz - cz) * lzz > 0 ? 1 : -1;
      const n = Math.floor(len / 2.1);
      for (let i = 0; i < n; i++) {
        const t = -len / 2 + (i + 0.5) * (len / n);
        const px = mx + Math.cos(yaw) * t + lzx * out * (th / 2 - 0.3);
        const pz = mz - Math.sin(yaw) * t + lzz * out * (th / 2 - 0.3);
        this.box(1.15, 1.25, 0.6, px, G + wallH, pz, { ry: yaw, color: COL.stoneLight, collide: true });
        if (i % 2 === 0) this.box(0.18, 1.2, 0.1, mx + Math.cos(yaw) * t + lzx * out * (th / 2 + 0.01), G + 3.5, mz - Math.sin(yaw) * t + lzz * out * (th / 2 + 0.01), { ry: yaw, color: '#1e1a16', jitter: 0 });
      }
    };
    const tower = (x, z, r, h, roof, roofColor = COL.slate) => {
      this.cyl(r, r, h + 3, x, G - 3, z, { color: COL.stone, collide: true, seg: 12, map: '#8f8a82' });
      this.cyl(r + 0.35, r + 0.35, 1.6, x, G - 0.5, z, { color: COL.stoneDark, seg: 12 });
      this.cyl(r + 0.25, r + 0.25, 0.5, x, G + h - 0.5, z, { color: COL.stoneLight, seg: 12 });
      const n = 10;
      for (let i = 0; i < n; i++) {
        const a = (i / n) * PI * 2;
        this.box(1.0, 1.2, 0.6, x + Math.cos(a) * (r - 0.1), G + h, z + Math.sin(a) * (r - 0.1), { ry: -a + PI / 2, color: COL.stoneLight });
        if (i % 3 === 0) this.box(0.18, 1.3, 0.12, x + Math.cos(a) * (r + 0.02), G + h * 0.55, z + Math.sin(a) * (r + 0.02), { ry: -a + PI / 2, color: '#1e1a16', jitter: 0 });
      }
      if (roof) {
        this.cone(r + 0.9, r * 2.4, x, G + h + 0.2, z, { color: roofColor });
        this.cyl(0.06, 0.06, 2.2, x, G + h + r * 2.4, z, { color: COL.iron, seg: 6 });
        this.box(1.3, 0.7, 0.05, x + 0.65, G + h + r * 2.4 + 1.3, z, { color: COL.banner, jitter: 0.02 });
      }
    };
    wall(cx - hw, cz - hd, cx + hw, cz - hd);
    wall(cx + hw, cz - hd, cx + hw, cz + hd);
    wall(cx - hw, cz + hd, cx - hw, cz - hd);
    wall(cx - hw, cz + hd, cx - 5.5, cz + hd);
    wall(cx + 5.5, cz + hd, cx + hw, cz + hd);
    for (const sx of [-1, 1]) for (const sz of [-1, 1]) tower(cx + sx * hw, cz + sz * hd, 4.2, 14, true, sz < 0 ? COL.slate : COL.redRoof);
    tower(cx - hw, cz, 3.2, 11.5, false);
    tower(cx + hw, cz, 3.2, 11.5, false);
    tower(cx, cz - hd, 3.4, 12, true);
    // gatehouse
    for (const sx of [-1, 1]) tower(cx + sx * 5.6, cz + hd + 0.6, 3.1, 12, true, COL.redRoof);
    this.box(9, wallH + 1.8 - 4.8, th + 1.2, cx, G + 4.8, cz + hd, { color: COL.stone, collide: true, y0: G + 4.8 });
    this.box(9.4, 0.5, th + 1.5, cx, G + wallH + 1.6, cz + hd, { color: COL.stoneLight });
    for (let i = -3; i <= 3; i++) this.box(0.16, 1.2, 0.16, cx + i * 0.7, G + 3.6, cz + hd + 0.4, { color: COL.iron, jitter: 0 });
    this.box(5, 0.16, 0.16, cx, G + 4.1, cz + hd + 0.4, { color: COL.iron, jitter: 0 });
    for (const sx of [-1, 1]) {
      this.box(0.25, 0.9, 0.25, cx + sx * 3.1, G + 3.2, cz + hd + th / 2 + 0.6, { color: COL.woodDark });
      this.flames.push(new THREE.Vector3(cx + sx * 3.1, G + 4.3, cz + hd + th / 2 + 0.6));
      this.box(1.4, 4.5, 0.06, cx + sx * 5.6, G + 5.5, cz + hd + 3.75, { color: COL.banner, jitter: 0.01 });
      this.box(0.5, 0.5, 0.07, cx + sx * 5.6, G + 8.2, cz + hd + 3.76, { color: COL.gold, jitter: 0 });
    }
    this.gateLights = [-1, 1].map((sx) => {
      const l = new THREE.PointLight('#ff9a40', 5, 12, 2);
      l.position.set(cx + sx * 3.1, G + 4.6, cz + hd + th / 2 + 1);
      this.scene.add(l);
      return l;
    });
    // courtyard paving
    for (let x = cx - hw + 2.4; x < cx + hw - 1.4; x += 2) {
      for (let z = cz - hd + 2.4; z < cz + hd - 1.4; z += 2) {
        this.box(1.94, 0.12, 1.94, x + 1, G - 0.04, z + 1, { color: rng() < 0.5 ? '#9c9587' : '#8f897c', jitter: 0.05 });
      }
    }
    // stairs up to the wall-walk on both sides
    for (const sx of [-1, 1]) {
      const x = cx + sx * (hw - th / 2 - 1.15);
      for (let i = 0; i < 18; i++) {
        const top = G + 0.43 * (i + 1);
        const z = cz + hd - 4 - i * 0.9;
        this.box(2.2, top - G + 0.5, 0.9, x, G - 0.5, z, { color: COL.stoneDark, collide: true });
      }
    }
    // the keep
    const kx = cx, kz = cz - 7, kw = 15, kd = 13, kh = 15;
    this.box(kw, kh + 1, kd, kx, G - 1, kz, { color: COL.stoneLight, collide: true, map: '#7a756e' });
    this.box(kw + 0.8, 1.4, kd + 0.8, kx, G - 0.4, kz, { color: COL.stoneDark });
    this.box(kw + 0.5, 0.5, kd + 0.5, kx, G + kh - 0.3, kz, { color: COL.stone });
    this.cone(kw * 0.78, 8, kx, G + kh + 0.2, kz, { color: COL.slate, geo: GEO.cone4, ry: PI / 4 });
    for (const sx of [-1, 1]) for (const sz of [-1, 1]) {
      const tx = kx + sx * kw / 2, tz = kz + sz * kd / 2;
      this.cyl(1.9, 1.9, kh + 5, tx, G - 1, tz, { color: COL.stone, collide: true });
      this.cone(2.5, 5, tx, G + kh + 4, tz, { color: COL.redRoof });
      this.box(1.0, 0.5, 0.05, tx + 0.5, G + kh + 9.8, tz, { color: COL.banner });
      this.cyl(0.05, 0.05, 1.6, tx, G + kh + 8.6, tz, { color: COL.iron, seg: 6 });
    }
    for (let row = 0; row < 3; row++) for (let i = -2; i <= 2; i++) {
      if (row === 0 && Math.abs(i) < 1) continue;
      for (const side of [-1, 1]) {
        this.box(0.7, 1.3, 0.1, kx + i * 2.6, G + 4 + row * 3.6, kz + side * (kd / 2 + 0.02), { batch: this.L, color: COL.window, glow: 1.6, jitter: 0.08 });
      }
    }
    this.box(3, 4.5, 0.3, kx, G, kz + kd / 2 + 0.05, { color: COL.woodDark });
    this.box(3.8, 0.5, 0.5, kx, G + 4.5, kz + kd / 2 + 0.2, { color: COL.stoneDark });
    for (const sx of [-1, 1]) {
      this.box(1.6, 6, 0.08, kx + sx * 4.2, G + 6, kz + kd / 2 + 0.05, { color: COL.banner, jitter: 0.01 });
      this.box(0.8, 0.8, 0.1, kx + sx * 4.2, G + 9.5, kz + kd / 2 + 0.06, { color: COL.gold, jitter: 0 });
    }
    for (let i = 0; i < 3; i++) this.box(5 - i * 0.6, 0.3, 1, kx, G + i * 0.3 - 0.1, kz + kd / 2 + 1.5 - i * 0.4, { color: COL.stoneDark, collide: true });
    // armory lean-to (east) with weapon racks
    const ax = cx + hw - th / 2 - 3.2, az = cz + 6;
    for (const dz of [-5, 5]) this.box(0.35, 3.4, 0.35, ax - 2.2, G, az + dz, { color: COL.wood, collide: true });
    this.box(5.2, 0.25, 11.5, ax - 0.4, G + 3.6, az, { color: COL.redRoof, rz: -0.28 });
    for (const dz of [-3.5, 0, 3.5]) {
      this.box(0.15, 1.6, 2, ax + 0.4, G, az + dz, { color: COL.wood });
      this.box(0.4, 0.15, 2.2, ax + 0.2, G + 1.5, az + dz, { color: COL.woodDark });
    }
    this.pickupSpots.push({ type: 'sword', pos: new THREE.Vector3(ax - 1.2, G, az - 2) });
    this.pickupSpots.push({ type: 'hammer', pos: new THREE.Vector3(ax - 1.2, G, az + 2) });
    // training yard (west)
    const tx = cx - 13, tz = cz + 9;
    this.dummySpots = [[tx, tz], [tx + 4, tz + 3], [tx - 3, tz + 5], [tx + 1, tz - 3]].map(([x, z]) => new THREE.Vector3(x, G, z));
    for (let i = 0; i < 3; i++) {
      const x = cx - 20 + i * 4, z = cz - 3;
      this.box(0.15, 1.6, 0.15, x, G, z + 0.3, { color: COL.wood });
      this.cyl(0.9, 0.9, 0.25, x, G + 1.4, z, { color: COL.hay, seg: 12, rx: PI / 2 });
      this.cyl(0.45, 0.45, 0.27, x, G + 1.4, z, { color: COL.cloth1, seg: 12, rx: PI / 2 });
    }
    for (let i = 0; i < 6; i++) {
      this.box(0.15, 1.1, 0.15, tx - 7 + i * 2.6, G, tz + 9, { color: COL.wood });
      if (i < 5) this.box(2.6, 0.12, 0.1, tx - 5.7 + i * 2.6, G + 0.85, tz + 9, { color: COL.wood });
    }
    // well
    this.cyl(1.3, 1.3, 1, cx + 9, G, cz + 14, { color: COL.stoneDark, collide: true, seg: 12 });
    this.cyl(1.05, 1.05, 0.05, cx + 9, G + 0.95, cz + 14, { color: '#24506a', seg: 12 });
    for (const s of [-1, 1]) this.box(0.18, 2.4, 0.18, cx + 9 + s * 1.1, G + 1, cz + 14, { color: COL.wood });
    this.cone(1.8, 1.1, cx + 9, G + 3.3, cz + 14, { color: COL.redRoof, geo: GEO.cone4, ry: PI / 4 });
    this.props(cx + 15, cz + 15, 6);
    this.props(cx - 17, cz - 12, 5);
    this.props(cx + 17, cz - 13, 4);
  }

  props(x0, z0, n) {
    for (let i = 0; i < n; i++) {
      const x = x0 + R(-3, 3), z = z0 + R(-2.5, 2.5);
      const g = T.heightAt(x, z);
      const kind = rng();
      if (kind < 0.4) {
        const s = R(0.8, 1.1);
        const ry = R(0, PI);
        this.box(s, s, s, x, g, z, { color: COL.wood, ry, collide: true });
        this.box(s * 1.04, 0.1, s * 1.04, x, g + s * 0.45, z, { color: COL.woodDark, ry });
      } else if (kind < 0.75) {
        this.cyl(0.45, 0.4, 1.1, x, g, z, { color: '#7a5233', collide: true });
        this.cyl(0.47, 0.47, 0.08, x, g + 0.25, z, { color: COL.iron });
        this.cyl(0.47, 0.47, 0.08, x, g + 0.8, z, { color: COL.iron });
      } else {
        this.box(1.6, 0.9, 1, x, g, z, { color: COL.hay, ry: R(0, PI), collide: true, jitter: 0.1 });
      }
    }
  }

  // ---------- village ----------
  house(x, z, w, d, h, yaw, roof, opts = {}) {
    const g = Math.min(T.heightAt(x - w / 2, z - d / 2), T.heightAt(x + w / 2, z + d / 2), T.heightAt(x + w / 2, z - d / 2), T.heightAt(x - w / 2, z + d / 2));
    const L = (lx, lz) => this.local(x, z, yaw, lx, lz);
    this.box(w + 0.4, 1.5, d + 0.4, x, g - 0.8, z, { ry: yaw, color: COL.stoneDark });
    this.box(w, h, d, x, g, z, { ry: yaw, color: opts.wallColor || COL.plaster, collide: true, jitter: 0.03, map: '#c8b89a' });
    for (const sx of [-1, 1]) for (const sz of [-1, 1]) {
      const [px, pz] = L(sx * (w / 2), sz * (d / 2));
      this.box(0.3, h, 0.3, px, g, pz, { ry: yaw, color: COL.timber });
    }
    for (const sz of [-1, 1]) {
      const [px, pz] = L(0, sz * (d / 2 + 0.03));
      this.box(w, 0.25, 0.1, px, g + h * 0.5, pz, { ry: yaw, color: COL.timber });
      this.box(w, 0.25, 0.1, px, g + h - 0.25, pz, { ry: yaw, color: COL.timber });
      for (const sx of [-0.25, 0.25]) {
        const [qx, qz] = L(sx * w, sz * (d / 2 + 0.03));
        this.box(0.22, h * 0.5, 0.1, qx, g + h * 0.5, qz, { ry: yaw, color: COL.timber });
      }
    }
    for (const sx of [-1, 1]) {
      const [px, pz] = L(sx * (w / 2 + 0.03), 0);
      this.box(0.1, 0.25, d, px, g + h * 0.5, pz, { ry: yaw, color: COL.timber });
    }
    this.S.add(prismGeo(w + 1.2, h * 0.75, d + 1.4), roof, { x, y: g + h, z, ry: yaw, jitter: 0.05 });
    const [chx, chz] = L(w * 0.3, -d * 0.15);
    this.box(0.8, h * 0.75 + 1.2, 0.8, chx, g + h, chz, { ry: yaw, color: COL.stoneDark });
    const [dx, dz] = L(opts.doorX || 0, d / 2 + 0.05);
    this.box(1.2, 2.1, 0.12, dx, g, dz, { ry: yaw, color: COL.woodDark });
    for (const sx of [-0.32, 0.32]) {
      if (Math.abs(sx * w - (opts.doorX || 0)) < 1) continue;
      const [wx, wz] = L(sx * w, d / 2 + 0.06);
      this.box(0.75, 0.75, 0.08, wx, g + 1.2, wz, { ry: yaw, batch: this.L, color: COL.window, glow: 1.5 });
    }
    for (const sz of [-1, 1]) {
      const [wx, wz] = L(sz * (w / 2 + 0.06), 0);
      this.box(0.08, 0.7, 0.7, wx, g + h * 0.62, wz, { ry: yaw, batch: this.L, color: COL.window, glow: 1.4 });
    }
    return g;
  }

  buildVillage() {
    const { x: vx, z: vz } = T.VILLAGE;
    const roofs = [COL.thatch, COL.redRoof, COL.thatch, COL.slate, COL.redRoof, COL.thatch];
    const angles = [15, 95, 135, 220, 262, 300];
    angles.forEach((deg, i) => {
      const a = (deg * PI) / 180;
      const r = 14 + R(-1, 1.5);
      const x = vx + Math.cos(a) * r, z = vz + Math.sin(a) * r;
      const yaw = Math.atan2(vx - x, vz - z);
      if (deg !== 135) { this.house(x, z, R(5.5, 7.5), R(4.5, 5.5), R(3.2, 4.2), yaw, roofs[i]); return; }
      // blacksmith: house plus an open forge
      this.house(x, z, 6, 5, 3.6, yaw, COL.slate, { wallColor: '#d8ccb0', doorX: -1.5 });
      const [fx, fz] = this.local(x, z, yaw, 1.6, 4.2);
      const g = T.heightAt(fx, fz);
      for (const sx of [-1, 1]) for (const sz of [-1, 1]) {
        const [px, pz] = this.local(fx, fz, yaw, sx * 1.8, sz * 1.4);
        this.box(0.25, 2.8, 0.25, px, g, pz, { ry: yaw, color: COL.wood, collide: true });
      }
      this.S.add(prismGeo(4.4, 1.2, 3.6), COL.slate, { x: fx, y: g + 2.8, z: fz, ry: yaw });
      const [ox, oz] = this.local(fx, fz, yaw, -0.8, -0.4);
      this.box(1.4, 1, 1.2, ox, g, oz, { ry: yaw, color: COL.stoneDark, collide: true });
      this.box(1.0, 0.1, 0.8, ox, g + 1, oz, { ry: yaw, batch: this.L, color: '#ff6a20', glow: 2.5 });
      this.flames.push(new THREE.Vector3(ox, g + 1.1, oz));
      const [nx, nz] = this.local(fx, fz, yaw, 1, 0.3);
      this.box(0.9, 0.5, 0.35, nx, g + 0.6, nz, { ry: yaw, color: COL.iron });
      this.box(0.4, 0.6, 0.3, nx, g, nz, { ry: yaw, color: COL.woodDark, collide: true });
      const l = new THREE.PointLight('#ff7a30', 6, 10, 2);
      l.position.set(ox, g + 1.8, oz);
      this.scene.add(l);
      this.forgeLight = l;
      const [px, pz] = this.local(fx, fz, yaw, 0.6, 2.8);
      this.pickupSpots.push({ type: 'axe', pos: new THREE.Vector3(px, T.heightAt(px, pz), pz) });
    });
    // square: well and market stalls
    const g = T.heightAt(vx, vz);
    this.cyl(1.4, 1.4, 0.9, vx, g, vz, { color: COL.stoneDark, collide: true, seg: 12 });
    this.cyl(1.15, 1.15, 0.05, vx, g + 0.85, vz, { color: '#24506a', seg: 12 });
    for (const s of [-1, 1]) this.box(0.18, 2.4, 0.18, vx + s * 1.2, g + 0.9, vz, { color: COL.wood });
    this.cone(1.9, 1.1, vx, g + 3.2, vz, { color: COL.thatch, geo: GEO.cone4, ry: PI / 4 });
    const cloths = [[COL.cloth1, COL.cloth3], [COL.cloth2, COL.cloth3], ['#3a8a4a', COL.cloth3]];
    [[-6, 3, 0.4], [5, 5, -0.5], [0, -7, 0.1]].forEach(([dx, dz, yaw], i) => {
      const x = vx + dx, z = vz + dz, gg = T.heightAt(x, z);
      for (const sx of [-1, 1]) for (const sz of [-1, 1]) {
        const [px, pz] = this.local(x, z, yaw, sx * 1.4, sz * 0.9);
        this.box(0.14, 2.3, 0.14, px, gg, pz, { ry: yaw, color: COL.wood });
      }
      for (let k = 0; k < 4; k++) {
        const [px, pz] = this.local(x, z, yaw, -1.05 + k * 0.7, 0);
        this.box(0.7, 0.08, 2.3, px, gg + 2.3, pz, { ry: yaw, rx: 0.15, color: cloths[i][k % 2], jitter: 0.02 });
      }
      this.box(2.6, 0.9, 1.4, x, gg, z, { ry: yaw, color: COL.wood, collide: true });
      for (let k = 0; k < 4; k++) {
        const [px, pz] = this.local(x, z, yaw, -0.9 + k * 0.6, 0);
        this.box(0.35, 0.3, 0.35, px, gg + 0.9, pz, { ry: yaw, color: ['#d84a2a', '#e8c040', '#7ab040', '#a05aa0'][k], jitter: 0.04 });
      }
    });
    this.props(vx - 8, vz - 4, 5);
    this.props(vx + 8, vz + 6, 4);
    const cx = vx + 9, cz = vz - 3, cg = T.heightAt(cx, cz);
    this.box(2.6, 0.5, 1.5, cx, cg + 0.6, cz, { color: COL.wood, collide: true, ry: 0.3, y0: cg });
    for (const s of [-1, 1]) this.cyl(0.55, 0.55, 0.15, cx + s * 0.8, cg + 0.3, cz + 0.85, { color: COL.woodDark, rx: PI / 2 });
  }

  // ---------- bridge & ford ----------
  buildBridgeAndFord() {
    const x = T.BRIDGE_X, z = T.BRIDGE_Z;
    const top = 1.25, len = 22;
    this.box(5, 0.8, len, x, top - 0.8, z, { color: COL.stoneLight, collide: true, map: '#a09888' });
    for (const s of [-1, 1]) {
      this.box(0.5, 0.9, len, x + s * 2.3, top, z, { color: COL.stone, collide: true });
      for (const e of [-1, 1]) this.box(0.8, 1.5, 0.8, x + s * 2.3, top, z + e * (len / 2 - 0.4), { color: COL.stoneDark, collide: true });
    }
    for (const dz of [-4, 4]) this.box(4.2, 3.8, 2.5, x, -3.4, z + dz, { color: COL.stoneDark, collide: true });
    this.box(4.6, 0.6, len - 1, x, top - 1.3, z, { color: COL.stoneDark });
    // stepping stones on the ford toward the watchtower
    for (let i = 0; i < 9; i++) {
      const fx = 57.5 + R(-0.5, 0.5);
      const fz = T.riverZ(57.5) - 7 + i * 1.7;
      if (T.heightAt(fx, fz) > T.WATER_Y + 0.2) continue;
      this.cyl(0.7, 0.85, 3, fx, -3.2, fz, { color: COL.stoneDark, seg: 8, collide: true, y1: T.WATER_Y + 0.45 });
    }
  }

  // ---------- old watchtower ----------
  buildRuins() {
    const { x, z, top: g } = T.RUINS;
    const n = 14, r = 4.4;
    for (let i = 0; i < n; i++) {
      if (i === 3 || i === 9) continue;
      const a = (i / n) * PI * 2;
      const h = i % 4 === 0 ? R(7, 10) : R(1.5, 5.5);
      this.box(2.1, h + 1, 1.1, x + Math.cos(a) * r, g - 1, z + Math.sin(a) * r, { ry: -a + PI / 2, color: rng() < 0.3 ? COL.moss : COL.stone, collide: true, jitter: 0.09, map: '#8a857c' });
    }
    for (let i = 0; i < 14; i++) {
      const a = R(0, PI * 2), d = R(5.5, 10);
      const rx = x + Math.cos(a) * d, rz = z + Math.sin(a) * d;
      const s = R(0.6, 1.4);
      this.box(s * 1.5, s * 0.8, s, rx, T.heightAt(rx, rz) - 0.2, rz, { color: COL.stone, ry: R(0, PI), rz: R(-0.3, 0.3), collide: s > 1, jitter: 0.1 });
    }
    const fx = x + 9, fz = z - 4, fg = T.heightAt(fx, fz);
    this.S.add(new THREE.CylinderGeometry(1.6, 1.6, 5, 10), COL.stone, { x: fx, y: fg + 1.2, z: fz, rz: PI / 2, ry: 0.6 });
    this.physics.addBox({ x: fx, z: fz, y0: fg - 1, y1: fg + 2.6, hx: 2.5, hz: 1.6, yaw: 0.6 });
    this.cyl(0.08, 0.08, 5, x - 2, g, z - 1, { color: COL.woodDark, seg: 6 });
    this.box(1.4, 2.2, 0.05, x - 1.3, g + 2.6, z - 1, { color: '#6a1a22', jitter: 0.05 });
    this.box(1.4, 0.8, 1.4, x, g, z, { color: COL.stoneLight, collide: true });
    this.pickupSpots.push({ type: 'bow', pos: new THREE.Vector3(x, g + 0.8, z) });
  }

  // ---------- standing stones in the woods ----------
  buildShrine() {
    const { x, z } = T.SHRINE;
    const g = T.heightAt(x, z);
    for (let i = 0; i < 9; i++) {
      const a = (i / 9) * PI * 2;
      const sx = x + Math.cos(a) * 6, sz = z + Math.sin(a) * 6;
      const sg = T.heightAt(sx, sz);
      const h = R(3.2, 4.4);
      this.box(1.2, h + 1, 0.8, sx, sg - 1, sz, { ry: -a + PI / 2, color: i % 2 ? COL.moss : '#8a8a80', collide: true, jitter: 0.08, map: '#7a8070' });
      this.box(0.5, 0.7, 0.05, sx - Math.cos(a) * 0.42, sg + 1.6, sz - Math.sin(a) * 0.42, { ry: -a + PI / 2, batch: this.L, color: '#5fe0c0', glow: 1.8, jitter: 0 });
    }
    this.box(2, 1, 1.4, x, g - 0.2, z, { color: '#8a8a80', collide: true });
    this.pickupSpots.push({ type: 'spear', pos: new THREE.Vector3(x, g + 0.8, z) });
  }

  // ---------- windmill ----------
  buildWindmill() {
    const { x, z } = T.WINDMILL;
    const g = T.heightAt(x, z);
    this.cyl(2.4, 3.2, 10, x, g - 1, z, { color: COL.plaster, collide: true, seg: 8, map: '#c8b89a' });
    this.cyl(3.4, 3.4, 1.3, x, g - 1, z, { color: COL.stoneDark, seg: 8 });
    this.cone(3.2, 3.6, x, g + 9, z, { color: COL.thatch, geo: GEO.cone8 });
    const face = Math.atan2(T.VILLAGE.x - x, T.VILLAGE.z - z);
    const [dx, dz] = this.local(x, z, face, 0, 3.05);
    this.box(1.2, 2, 0.15, dx, g, dz, { ry: face, color: COL.woodDark });
    const sails = new THREE.Group();
    const wood = new THREE.MeshStandardMaterial({ color: COL.wood, flatShading: true, roughness: 0.9 });
    const cloth = new THREE.MeshStandardMaterial({ color: '#efe6d0', flatShading: true, roughness: 1, side: THREE.DoubleSide });
    const arms = [];
    for (let i = 0; i < 4; i++) {
      const arm = new THREE.Group();
      const beam = new THREE.Mesh(new THREE.BoxGeometry(0.25, 7.5, 0.2), wood);
      beam.position.y = 3.75;
      const sail = new THREE.Mesh(new THREE.PlaneGeometry(1.6, 5.8), cloth);
      sail.position.set(0.95, 4.3, 0.05);
      arm.add(beam, sail);
      arm.traverse((m) => { m.castShadow = true; });
      sails.add(arm);
      arms.push(arm);
    }
    const [hx, hz] = this.local(x, z, face, 0, 3.1);
    sails.position.set(hx, g + 8, hz);
    sails.rotation.y = face;
    this.scene.add(sails);
    this.animated.push(() => arms.forEach((a, i) => { a.rotation.z = (i / 4) * PI * 2 + this.time * 0.6; }));
  }

  // ---------- lake dock ----------
  buildLakeDock() {
    const { x: lx, z: lz } = T.LAKE;
    const dir = new THREE.Vector2(-40 - lx, 46 - lz).normalize();
    let sx = lx, sz = lz;
    for (let t = 5; t < 40; t += 0.5) {
      sx = lx + dir.x * t; sz = lz + dir.y * t;
      if (T.heightAt(sx, sz) > T.WATER_Y + 0.3) break;
    }
    const top = T.heightAt(sx, sz) + 0.3;
    const yaw = Math.atan2(dir.x, dir.y);
    const len = 10;
    const cx = sx - dir.x * (len / 2 - 1), cz = sz - dir.y * (len / 2 - 1);
    this.box(2.2, 0.25, len, cx, top - 0.25, cz, { ry: yaw, color: COL.wood, collide: true, y0: top - 1, map: '#8a6a4a' });
    for (let i = 0; i < 5; i++) {
      const t = -len / 2 + i * (len / 4);
      for (const s of [-1, 1]) {
        const [px, pz] = this.local(cx, cz, yaw, s * 1, t);
        this.cyl(0.13, 0.13, 3, px, top - 3, pz, { color: COL.woodDark, seg: 6 });
      }
    }
    const ex = sx - dir.x * (len - 1.5), ez = sz - dir.y * (len - 1.5);
    this.pickupSpots.push({ type: 'dagger', pos: new THREE.Vector3(ex, top, ez) });
    const [bx, bz] = this.local(cx, cz, yaw, 2.4, 1);
    this.box(1.3, 0.5, 3.2, bx, T.WATER_Y - 0.2, bz, { ry: yaw + 0.2, color: '#7a5233' });
    this.box(1.0, 0.1, 2.6, bx, T.WATER_Y + 0.15, bz, { ry: yaw + 0.2, color: '#4a3020' });
  }

  // ---------- camp in Southfold Forest ----------
  buildCamp() {
    const x = 14, z = 70, g = T.heightAt(x, z);
    [[-3, -2, COL.cloth1], [3, -2.5, '#8a7a4a'], [0, 3.5, COL.cloth2]].forEach(([dx, dz, c]) => {
      const tx = x + dx, tz = z + dz, tg = T.heightAt(tx, tz);
      this.cone(1.9, 2.4, tx, tg, tz, { color: c, geo: GEO.cone4, ry: R(0, PI) });
      this.physics.addCyl({ x: tx, z: tz, r: 1.4, y0: tg - 0.5, y1: tg + 1.6 });
    });
    for (let i = 0; i < 4; i++) this.box(1.2, 0.2, 0.25, x, g + 0.05, z, { ry: (i / 4) * PI, color: COL.woodDark });
    for (let i = 0; i < 8; i++) { const a = (i / 8) * PI * 2; this.box(0.4, 0.3, 0.4, x + Math.cos(a) * 0.9, g, z + Math.sin(a) * 0.9, { color: COL.stoneDark }); }
    this.flames.push(new THREE.Vector3(x, g + 0.25, z));
    const l = new THREE.PointLight('#ff8a3a', 5, 12, 2);
    l.position.set(x, g + 1.2, z);
    this.scene.add(l);
    this.campLight = l;
    for (const [dx, dz] of [[2, 1.5], [-2, 1.2]]) this.cyl(0.25, 0.25, 1.6, x + dx, T.heightAt(x + dx, z + dz) - 0.55, z + dz, { color: COL.wood, seg: 6, rz: PI / 2 });
  }

  // ---------- farm fields ----------
  buildFarm() {
    const fields = [{ x: 28, z: 4, w: 12, d: 8 }, { x: 66, z: -6, w: 10, d: 9 }];
    for (const f of fields) {
      const colors = ['#c8a840', '#8aa040'];
      for (let i = 0; i < Math.floor(f.d / 1.1); i++) {
        const z = f.z - f.d / 2 + i * 1.1;
        this.box(f.w, 0.45, 0.6, f.x, T.heightAt(f.x, z) - 0.1, z, { color: colors[(i + (f.x > 50 ? 1 : 0)) % 2], jitter: 0.06 });
      }
      for (let i = 0; i <= Math.floor(f.w / 2.4); i++) {
        for (const s of [-1, 1]) {
          const px = f.x - f.w / 2 + i * 2.4, pz = f.z + s * (f.d / 2 + 0.7);
          this.box(0.14, 1.1, 0.14, px, T.heightAt(px, pz), pz, { color: COL.wood });
          if (px + 2.4 <= f.x + f.w / 2 + 0.1) this.box(2.4, 0.1, 0.08, px + 1.2, T.heightAt(px, pz) + 0.8, pz, { color: COL.wood });
        }
      }
      for (let k = 0; k < 2; k++) {
        const hx = f.x + f.w / 2 + 2 + k * 2, hz = f.z + R(-2, 2), hg = T.heightAt(hx, hz);
        this.cyl(0.9, 1.1, 1.4, hx, hg, hz, { color: COL.hay, collide: true });
        this.cone(1.1, 1, hx, hg + 1.4, hz, { color: COL.hay });
      }
    }
    this.fields = fields;
  }

  // ---------- vegetation ----------
  blocked(x, z, margin = 0) {
    const C = T.CASTLE;
    if (T.rectDist(x, z, C.x, C.z, C.hw + 6 + margin, C.hd + 8 + margin) < 1) return true;
    if (Math.hypot(x - T.VILLAGE.x, z - T.VILLAGE.z) < T.VILLAGE.r + 2 + margin) return true;
    if (Math.hypot(x - T.RUINS.x, z - T.RUINS.z) < 12 + margin) return true;
    if (Math.hypot(x - T.SHRINE.x, z - T.SHRINE.z) < 8.5 + margin) return true;
    if (Math.hypot(x - T.WINDMILL.x, z - T.WINDMILL.z) < 7 + margin) return true;
    if (Math.hypot(x - 14, z - 70) < 7 + margin) return true;
    if (Math.abs(x - T.BRIDGE_X) < 5 + margin && Math.abs(z - T.BRIDGE_Z) < 14) return true;
    for (const f of this.fields || []) if (T.rectDist(x, z, f.x, f.z, f.w / 2 + 2, f.d / 2 + 2) < 0.5) return true;
    return false;
  }

  buildTrees() {
    const pine = new Batch();
    pine.add(GEO.cyl6, '#5a3d26', { y: 1.1, sx: 0.28, sy: 2.2, sz: 0.28, jitter: 0.03 });
    pine.add(GEO.cone8, '#2f6a35', { y: 3.4, sx: 2.0, sy: 3.0, sz: 2.0, jitter: 0.05 });
    pine.add(GEO.cone8, '#357a3a', { y: 4.9, sx: 1.55, sy: 2.6, sz: 1.55, ry: 0.4, jitter: 0.05 });
    pine.add(GEO.cone8, '#3d8640', { y: 6.2, sx: 1.05, sy: 2.1, sz: 1.05, ry: 0.2, jitter: 0.05 });
    const oak = new Batch();
    oak.add(GEO.cyl6, '#5e4229', { y: 1.3, sx: 0.36, sy: 2.6, sz: 0.36, jitter: 0.03 });
    oak.add(GEO.ico, '#5d8f34', { y: 3.9, sx: 2.2, sy: 1.8, sz: 2.2, jitter: 0.06 });
    oak.add(GEO.ico, '#6a9c3a', { x: 1.1, y: 4.5, z: 0.4, sx: 1.5, sy: 1.3, sz: 1.5, jitter: 0.06 });
    oak.add(GEO.ico, '#548530', { x: -0.9, y: 4.3, z: -0.6, sx: 1.6, sy: 1.4, sz: 1.6, jitter: 0.06 });
    oak.add(GEO.ico, '#73a540', { x: 0.2, y: 5.2, z: -0.2, sx: 1.3, sy: 1.1, sz: 1.3, jitter: 0.06 });
    const birch = new Batch();
    birch.add(GEO.cyl6, '#e8e4dc', { y: 1.8, sx: 0.18, sy: 3.6, sz: 0.18, jitter: 0.02 });
    birch.add(GEO.ico, '#a8c050', { y: 4.4, sx: 1.3, sy: 2, sz: 1.3, jitter: 0.06 });
    birch.add(GEO.ico, '#b8c858', { x: 0.5, y: 3.6, z: 0.3, sx: 1, sy: 1.3, sz: 1, jitter: 0.06 });
    const kinds = { pine: [], oak: [], birch: [] };
    const step = 3.1;
    for (let x = -T.PLAY_HALF - 14; x < T.PLAY_HALF + 14; x += step) {
      for (let z = -T.PLAY_HALF - 14; z < T.PLAY_HALF + 14; z += step) {
        const px = x + R(-1.2, 1.2), pz = z + R(-1.2, 1.2);
        const fm = T.forestMask(px, pz);
        const edge = Math.max(Math.abs(px), Math.abs(pz)) > 98;
        const p = fm * 0.85 + 0.03 + (edge ? 0.35 : 0);
        if (rng() > p) continue;
        const h = T.heightAt(px, pz);
        if (h < T.WATER_Y + 0.5 || h > 34 || T.slopeAt(px, pz) > 0.35) continue;
        if (T.roadDist(px, pz) < 3.6 || T.lakeDist(px, pz) < 1.1 || this.blocked(px, pz)) continue;
        const s = R(0.8, 1.45);
        const kind = (h > 14 || (fm > 0.6 && rng() < 0.65)) ? 'pine' : rng() < 0.25 ? 'birch' : 'oak';
        kinds[kind].push({ x: px, z: pz, y: h - 0.2, s, ry: R(0, PI * 2) });
        if (Math.max(Math.abs(px), Math.abs(pz)) < T.PLAY_HALF + 1) this.physics.addCyl({ x: px, z: pz, r: 0.38 * s, y0: h - 1, y1: h + 7 * s, tree: true });
        this.trees.push({ x: px, z: pz, kind });
      }
    }
    const mat = new THREE.MeshStandardMaterial({ vertexColors: true, flatShading: true, roughness: 0.9 });
    const dummy = new THREE.Object3D();
    const tint = new THREE.Color();
    for (const [kind, batch] of [['pine', pine], ['oak', oak], ['birch', birch]]) {
      const list = kinds[kind];
      const im = new THREE.InstancedMesh(mergeGeometries(batch.geos), mat, list.length);
      list.forEach((t, i) => {
        dummy.position.set(t.x, t.y, t.z);
        dummy.rotation.set(R(-0.04, 0.04), t.ry, R(-0.04, 0.04));
        dummy.scale.set(t.s, t.s * R(0.9, 1.15), t.s);
        dummy.updateMatrix();
        im.setMatrixAt(i, dummy.matrix);
        im.setColorAt(i, tint.setRGB(R(0.85, 1.1), R(0.9, 1.1), R(0.8, 1)));
      });
      im.castShadow = true; im.receiveShadow = true;
      this.scene.add(im);
    }
  }

  buildGrass() {
    const blade = [];
    const cols = [];
    for (let i = 0; i < 3; i++) {
      const a = (i / 3) * PI;
      const c = Math.cos(a) * 0.09, s = Math.sin(a) * 0.09;
      const lean = R(-0.1, 0.1);
      blade.push(-c, 0, -s, c, 0, s, lean, 1, lean * 0.5);
      cols.push(0.35, 0.45, 0.2, 0.35, 0.45, 0.2, 1, 1, 0.75);
    }
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(blade, 3));
    geo.setAttribute('color', new THREE.Float32BufferAttribute(cols, 3));
    geo.computeVertexNormals();
    const mat = new THREE.MeshLambertMaterial({ vertexColors: true, side: THREE.DoubleSide });
    mat.onBeforeCompile = (sh) => {
      sh.uniforms.uTime = { value: 0 };
      mat.userData.shader = sh;
      sh.vertexShader = 'uniform float uTime;\n' + sh.vertexShader.replace('#include <begin_vertex>', `#include <begin_vertex>
        vec4 ip = instanceMatrix[3];
        float hh = max(position.y, 0.0);
        transformed.x += sin(uTime * 1.9 + ip.x * 0.35 + ip.z * 0.2) * 0.13 * hh;
        transformed.z += cos(uTime * 1.4 + ip.z * 0.31) * 0.09 * hh;`);
    };
    this.grassMat = mat;
    const count = 26000;
    const im = new THREE.InstancedMesh(geo, mat, count);
    const dummy = new THREE.Object3D();
    const c = new THREE.Color();
    let n = 0;
    for (let tries = 0; n < count && tries < count * 4; tries++) {
      const x = R(-T.PLAY_HALF, T.PLAY_HALF), z = R(-T.PLAY_HALF, T.PLAY_HALF);
      const h = T.heightAt(x, z);
      if (h < T.WATER_Y + 0.4 || h > 20 || T.slopeAt(x, z) > 0.3 || T.roadDist(x, z) < 2.2) continue;
      if (T.rectDist(x, z, T.CASTLE.x, T.CASTLE.z, T.CASTLE.hw + 1.5, T.CASTLE.hd + 1.5) < 0.1) continue;
      if (Math.hypot(x - T.VILLAGE.x, z - T.VILLAGE.z) < 9) continue;
      dummy.position.set(x, h - 0.05, z);
      dummy.rotation.set(0, R(0, PI), 0);
      const s = R(0.5, 1.0);
      dummy.scale.set(s * 1.4, s * R(0.6, 1.1), s * 1.4);
      dummy.updateMatrix();
      im.setMatrixAt(n, dummy.matrix);
      const col = T.colorAt(x, z, h, 0);
      im.setColorAt(n, c.setRGB(col[0] * 1.15, col[1] * 1.15, col[2] * 1.05));
      n++;
    }
    im.count = n;
    im.receiveShadow = true;
    this.scene.add(im);
    const fim = new THREE.InstancedMesh(new THREE.OctahedronGeometry(0.06, 0).scale(1, 0.55, 1), new THREE.MeshLambertMaterial({ emissive: '#222222' }), 3000);
    const palette = ['#ffffff', '#ffe04a', '#c070ff', '#ff6070', '#7ab0ff'];
    let m = 0;
    for (let tries = 0; m < 3000 && tries < 20000; tries++) {
      const x = R(-T.PLAY_HALF, T.PLAY_HALF), z = R(-T.PLAY_HALF, T.PLAY_HALF);
      if (T.fbm(x * 0.05 + 100, z * 0.05, 3) < 0.55) continue;
      const h = T.heightAt(x, z);
      if (h < T.WATER_Y + 0.5 || h > 18 || T.roadDist(x, z) < 2.5 || this.blocked(x, z)) continue;
      dummy.position.set(x, h + R(0.25, 0.45), z);
      dummy.rotation.set(0, 0, 0);
      dummy.scale.setScalar(R(0.7, 1.3));
      dummy.updateMatrix();
      fim.setMatrixAt(m, dummy.matrix);
      fim.setColorAt(m, c.set(palette[Math.floor(rng() * palette.length)]));
      m++;
    }
    fim.count = m;
    this.scene.add(fim);
  }

  buildRocks() {
    const im = new THREE.InstancedMesh(GEO.dodec, new THREE.MeshStandardMaterial({ color: '#8a857e', flatShading: true, roughness: 0.95 }), 700);
    const bush = new THREE.InstancedMesh(GEO.ico, new THREE.MeshStandardMaterial({ color: '#46702c', flatShading: true, roughness: 1 }), 900);
    const dummy = new THREE.Object3D();
    const c = new THREE.Color();
    let n = 0, b = 0;
    for (let tries = 0; tries < 9000 && (n < 700 || b < 900); tries++) {
      const x = R(-T.MAP_HALF + 2, T.MAP_HALF - 2), z = R(-T.MAP_HALF + 2, T.MAP_HALF - 2);
      const h = T.heightAt(x, z);
      if (h < T.WATER_Y - 0.5 || h > 16 || T.roadDist(x, z) < 3 || this.blocked(x, z)) continue;
      const sl = T.slopeAt(x, z);
      if (sl > 0.3) continue; // no rocks glued to cliff faces
      const fm = T.forestMask(x, z);
      if (n < 700 && (sl > 0.15 || h > 12 || rng() < 0.15 || T.lakeDist(x, z) < 1.4)) {
        const s = rng() < 0.12 ? R(1.4, 2.6) : R(0.3, 1.1);
        dummy.position.set(x, h + s * (0.2 - sl * 1.5), z);
        dummy.rotation.set(R(0, PI), R(0, PI), R(0, PI));
        dummy.scale.set(s * R(0.9, 1.5), s * R(0.6, 1), s * R(0.9, 1.4));
        dummy.updateMatrix();
        im.setMatrixAt(n, dummy.matrix);
        im.setColorAt(n, c.setRGB(R(0.85, 1.1), R(0.85, 1.05), R(0.8, 1)));
        if (s > 1.3 && Math.max(Math.abs(x), Math.abs(z)) < T.PLAY_HALF + 1) this.physics.addCyl({ x, z, r: s * 1.1, y0: h - 1, y1: h + s * 0.9 });
        n++;
      } else if (b < 900 && fm > 0.25 && h > T.WATER_Y + 0.5 && sl < 0.2) {
        const s = R(0.5, 1.1);
        dummy.position.set(x, h + s * 0.3, z);
        dummy.rotation.set(0, R(0, PI), 0);
        dummy.scale.set(s * 1.3, s, s * 1.3);
        dummy.updateMatrix();
        bush.setMatrixAt(b, dummy.matrix);
        bush.setColorAt(b, c.setRGB(R(0.8, 1.15), R(0.85, 1.15), R(0.7, 1)));
        b++;
      }
    }
    im.count = n; bush.count = b;
    im.castShadow = true; im.receiveShadow = true; bush.castShadow = true; bush.receiveShadow = true;
    this.scene.add(im, bush);
  }

  buildFarScenery() {
    const ground = new THREE.Mesh(new THREE.RingGeometry(T.MAP_HALF * 1.2, 700, 48, 1), new THREE.MeshStandardMaterial({ color: '#5e7a48', roughness: 1 }));
    ground.rotation.x = -PI / 2;
    ground.position.y = 18;
    this.scene.add(ground);
    const b = new Batch();
    for (let i = 0; i < 40; i++) {
      const a = (i / 40) * PI * 2 + R(-0.05, 0.05), r = R(190, 290);
      const h = R(70, 150), rad = R(45, 80);
      b.add(GEO.cone8, i % 2 ? '#6f6a80' : '#7c7590', { x: Math.cos(a) * r, y: h / 2 + 5, z: Math.sin(a) * r, sx: rad, sy: h, sz: rad, ry: R(0, PI), jitter: 0.05 });
      if (h > 105) b.add(GEO.cone8, '#f2f0f6', { x: Math.cos(a) * r, y: h - h * 0.12 + 5, z: Math.sin(a) * r, sx: rad * 0.26, sy: h * 0.27, sz: rad * 0.26, jitter: 0.02 });
    }
    this.scene.add(b.build(new THREE.MeshStandardMaterial({ vertexColors: true, flatShading: true, roughness: 1 }), false));
  }

  update(dt) {
    this.time += dt;
    for (const f of this.flames) {
      if (Math.random() < 0.7) {
        this.vfx.puff({ x: f.x + R(-0.15, 0.15), y: f.y, z: f.z + R(-0.15, 0.15) }, Math.random() < 0.5 ? '#ff7a20' : '#ffc040', R(0.35, 0.6), R(0.3, 0.6), { x: R(-0.15, 0.15), y: R(1.2, 2.2), z: R(-0.15, 0.15) });
      }
    }
    const flick = (l, base) => { if (l) l.intensity = base + Math.sin(this.time * 13 + base) * 0.7 + Math.sin(this.time * 7.3) * 0.6; };
    this.gateLights.forEach((l) => flick(l, 5));
    flick(this.forgeLight, 6);
    flick(this.campLight, 5);
    for (const a of this.animated) a(dt);
    for (const c of this.clouds) { c.position.x += dt * 1.5; if (c.position.x > 330) c.position.x = -330; }
    this.waterTex.offset.set(this.time * 0.01, this.time * 0.006);
    if (this.grassMat.userData.shader) this.grassMat.userData.shader.uniforms.uTime.value = this.time;
  }
}
