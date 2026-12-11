import { MAP_HALF, WATER_Y, LABELS, heightAt, slopeAt, colorAt, normalAt } from './terrain.js';

// Parchment-style map of the vale: a small rotating minimap in the corner and a
// full map on M. The terrain is drawn once into an offscreen canvas.
const RES = 520;
const S = RES / (MAP_HALF * 2); // pixels per meter

function toPx(x, z) { return [(x + MAP_HALF) * S, (z + MAP_HALF) * S]; }

export class MiniMap {
  constructor(world, mini, big) {
    this.world = world;
    this.mini = mini;
    this.big = big;
    this.base = document.createElement('canvas');
    this.base.width = this.base.height = RES;
    this.render();
  }

  render() {
    const c = this.base.getContext('2d');
    const img = c.createImageData(RES, RES);
    for (let py = 0; py < RES; py++) {
      for (let px = 0; px < RES; px++) {
        const x = px / S - MAP_HALF, z = py / S - MAP_HALF;
        const h = heightAt(x, z);
        let col;
        if (h < WATER_Y) {
          const d = Math.min(1, (WATER_Y - h) / 2.5);
          col = [0.36 - d * 0.12, 0.56 - d * 0.12, 0.62 - d * 0.04];
        } else {
          col = colorAt(x, z, h, slopeAt(x, z));
          const n = normalAt(x, z);
          const shade = 0.82 + (n.x * -0.6 + n.z * -0.4) * 0.9 + n.y * 0.12;
          col = col.map((v) => v * shade);
        }
        // parchment tint
        const i = (py * RES + px) * 4;
        img.data[i] = Math.min(255, (col[0] * 0.8 + 0.2 * 0.92) * 255);
        img.data[i + 1] = Math.min(255, (col[1] * 0.8 + 0.2 * 0.85) * 255);
        img.data[i + 2] = Math.min(255, (col[2] * 0.8 + 0.2 * 0.68) * 255);
        img.data[i + 3] = 255;
      }
    }
    c.putImageData(img, 0, 0);
    // trees
    c.fillStyle = 'rgba(30, 60, 25, 0.55)';
    for (const t of this.world.trees) {
      const [x, y] = toPx(t.x, t.z);
      c.beginPath(); c.arc(x, y, 1.3, 0, Math.PI * 2); c.fill();
    }
    // buildings and walls
    for (const s of this.world.mapShapes) {
      c.fillStyle = s.color;
      c.strokeStyle = 'rgba(40, 25, 10, 0.6)';
      c.lineWidth = 0.8;
      const [x, y] = toPx(s.x, s.z);
      if (s.kind === 'cyl') {
        c.beginPath(); c.arc(x, y, Math.max(1.2, s.r * S), 0, Math.PI * 2); c.fill(); c.stroke();
      } else {
        c.save();
        c.translate(x, y);
        c.rotate(-s.yaw);
        c.fillRect(-s.hx * S, -s.hz * S, s.hx * 2 * S, s.hz * 2 * S);
        c.strokeRect(-s.hx * S, -s.hz * S, s.hx * 2 * S, s.hz * 2 * S);
        c.restore();
      }
    }
  }

  markers(ctx, tf, scale, game) {
    // weapons
    for (const p of game.pickups) {
      const [x, y] = tf(p.pos.x, p.pos.z);
      ctx.fillStyle = p.weapon.enchant ? p.weapon.enchant.colors[0] : '#ffd27a';
      ctx.strokeStyle = '#3a2410';
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      ctx.moveTo(x, y - 5 * scale); ctx.lineTo(x + 4 * scale, y); ctx.lineTo(x, y + 5 * scale); ctx.lineTo(x - 4 * scale, y); ctx.closePath();
      ctx.fill(); ctx.stroke();
    }
    // enemies
    for (const a of game.actors) {
      if (a === game.player || !a.alive) continue;
      const [x, y] = tf(a.pos.x, a.pos.z);
      ctx.fillStyle = a.dummy ? '#e0c080' : a.knight ? '#e04030' : '#c040ff';
      ctx.strokeStyle = '#000';
      ctx.lineWidth = 1;
      ctx.beginPath(); ctx.arc(x, y, (a.boss ? 5 : 3.5) * scale, 0, Math.PI * 2); ctx.fill(); ctx.stroke();
    }
  }

  // Small map that turns with the player (forward is always up).
  drawMini(game) {
    const ctx = this.mini.getContext('2d');
    const W = this.mini.width;
    const p = game.player;
    const R = 55; // meters shown from center to edge
    const k = (W / 2) / R;
    ctx.save();
    ctx.clearRect(0, 0, W, W);
    ctx.beginPath(); ctx.arc(W / 2, W / 2, W / 2, 0, Math.PI * 2); ctx.clip();
    ctx.fillStyle = '#3a2a18'; ctx.fillRect(0, 0, W, W);
    ctx.translate(W / 2, W / 2);
    ctx.rotate(p.yaw);
    ctx.scale(k / S, k / S);
    const [px, py] = toPx(p.pos.x, p.pos.z);
    ctx.drawImage(this.base, -px, -py);
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    const cos = Math.cos(p.yaw), sin = Math.sin(p.yaw);
    const tf = (x, z) => {
      const dx = (x - p.pos.x) * k, dz = (z - p.pos.z) * k;
      return [W / 2 + dx * cos - dz * sin, W / 2 + dx * sin + dz * cos];
    };
    this.markers(ctx, tf, 1, game);
    // player arrow
    ctx.fillStyle = '#fff';
    ctx.strokeStyle = '#000';
    ctx.lineWidth = 1.5;
    ctx.beginPath(); ctx.moveTo(W / 2, W / 2 - 8); ctx.lineTo(W / 2 + 6, W / 2 + 6); ctx.lineTo(W / 2, W / 2 + 2); ctx.lineTo(W / 2 - 6, W / 2 + 6); ctx.closePath();
    ctx.fill(); ctx.stroke();
    // north marker
    const [nx, ny] = [W / 2 - Math.sin(-p.yaw) * (W / 2 - 12), W / 2 - Math.cos(-p.yaw) * (W / 2 - 12)];
    ctx.font = 'bold 14px Georgia, serif';
    ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
    ctx.fillStyle = '#ffe7a6'; ctx.strokeStyle = '#000'; ctx.lineWidth = 3;
    ctx.strokeText('N', nx, ny); ctx.fillText('N', nx, ny);
    ctx.restore();
  }

  drawBig(game) {
    const ctx = this.big.getContext('2d');
    const W = this.big.width;
    const k = W / RES;
    ctx.drawImage(this.base, 0, 0, W, W);
    // vignette
    const g = ctx.createRadialGradient(W / 2, W / 2, W * 0.3, W / 2, W / 2, W * 0.75);
    g.addColorStop(0, 'rgba(0,0,0,0)'); g.addColorStop(1, 'rgba(70,40,10,0.55)');
    ctx.fillStyle = g; ctx.fillRect(0, 0, W, W);
    const tf = (x, z) => { const [a, b] = toPx(x, z); return [a * k, b * k]; };
    ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
    ctx.font = 'italic bold 20px Georgia, serif';
    for (const l of LABELS) {
      const [x, y] = tf(l.x, l.z);
      ctx.lineWidth = 4; ctx.strokeStyle = 'rgba(245,230,200,0.85)'; ctx.strokeText(l.name, x, y);
      ctx.fillStyle = '#3a2410'; ctx.fillText(l.name, x, y);
    }
    this.markers(ctx, tf, 1.5, game);
    const p = game.player;
    const [x, y] = tf(p.pos.x, p.pos.z);
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(-p.yaw);
    ctx.fillStyle = '#fff'; ctx.strokeStyle = '#000'; ctx.lineWidth = 2;
    ctx.beginPath(); ctx.moveTo(0, -12); ctx.lineTo(9, 9); ctx.lineTo(0, 3); ctx.lineTo(-9, 9); ctx.closePath();
    ctx.fill(); ctx.stroke();
    ctx.restore();
    ctx.font = 'bold 26px Georgia, serif';
    ctx.fillStyle = '#3a2410';
    ctx.fillText('N', W / 2, 24);
  }

  // Name of the place nearest to a point (for the HUD).
  areaName(pos) {
    let best = null, bd = 30;
    for (const l of LABELS) {
      const d = Math.hypot(l.x - pos.x, l.z - pos.z);
      if (d < bd) { bd = d; best = l.name; }
    }
    return best || 'Greywatch Vale';
  }
}
