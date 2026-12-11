import * as THREE from 'three';
import { STATUS_ICONS } from './actor.js';

const $ = (id) => document.getElementById(id);
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

// A light, readable version of a spell's color for text on dark panels.
function readable(spell) {
  const c = [spell.colors[0], spell.colors[1]].map((h) => new THREE.Color(h));
  const hsl = c.map((x) => x.getHSL({}));
  const best = hsl[0].l >= 0.45 || hsl[0].l >= hsl[1].l ? 0 : 1;
  const h = hsl[best];
  return '#' + new THREE.Color().setHSL(h.h, Math.max(0.55, h.s), Math.min(0.8, Math.max(0.62, h.l))).getHexString();
}

function describe(e, depth = 0) {
  const pad = depth ? '↳ ' : '';
  const st = e.status ? ` + ${STATUS_ICONS[e.status.type] || ''}${e.status.type}` : '';
  const rep = e.repeat > 1 ? ` ×${e.repeat}` : '';
  const del = e.delay ? ` after ${e.delay}s` : '';
  let s;
  switch (e.type) {
    case 'projectile': s = `${e.count > 1 ? e.count + ' ' : ''}${e.shape}${e.count > 1 ? 's' : ''} (${e.damage} dmg${e.homing ? ', homing' : ''}${e.pierce ? ', piercing' : ''}${e.bounces ? `, ${e.bounces} bounces` : ''}${e.path !== 'straight' ? ', ' + e.path : ''})`; break;
    case 'beam': s = `beam ${e.dps} dps for ${e.duration}s`; break;
    case 'explosion': s = `explosion r${e.radius} (${e.damage} dmg${e.knockback < 0 ? ', implodes' : ''})`; break;
    case 'zone': s = `zone r${e.radius} for ${e.duration}s${e.dps ? ` (${e.dps} dps)` : ''}${e.pull > 0 ? ', pulls' : e.pull < 0 ? ', repels' : ''}${e.heal ? `, heals ${e.heal}/s` : ''}${e.lift ? ', lifts' : ''}`; break;
    case 'chain': s = `chain ×${e.jumps} (${e.damage} dmg)`; break;
    case 'rain': s = `rain of ${e.count} ${e.shape}s (${e.damage} dmg each)`; break;
    case 'wall': s = `${e.shape === 'ring' ? 'ring wall' : 'wall'} ${e.length}m × ${e.height}m for ${e.duration}s`; break;
    case 'summon': s = `${e.count} ${e.kind}${e.count > 1 ? 's' : ''} for ${e.duration}s`; break;
    case 'heal': s = `heal ${e.amount}${e.duration ? ` over ${e.duration}s` : ''}`; break;
    case 'shield': s = `shield ${e.amount} for ${e.duration}s${e.reflect ? ', reflects' : ''}`; break;
    case 'blink': s = `blink ${e.distance}m ${e.direction}`; break;
    case 'buff': s = `+${Math.round(e.amount * 100)}% ${e.stat} for ${e.duration}s`; break;
    default: s = e.type;
  }
  let out = `<li>${pad}${esc(s + st + rep + del)}</li>`;
  for (const k of ['onHit', 'onExpire', 'fire']) {
    if (e[k] && e[k].length) {
      const label = { onHit: 'on hit', onExpire: 'on expire', fire: 'fires' }[k];
      out += `<li style="list-style:none;opacity:.7">${label}:</li><ul>${e[k].map((x) => describe(x, depth + 1)).join('')}</ul>`;
    }
  }
  return out;
}

export class UI {
  constructor(game) {
    this.game = game;
    this.hud = $('hud');
    this.numbers = $('numbers');
    this.nums = [];
    this.cardTimer = null;
    this.hpFill = $('hp').querySelector('.fill');
    this.hpShield = $('hp').querySelector('.shield');
    this.hpText = $('hp').querySelector('span');
    this.manaFill = $('mana').querySelector('.fill');
    this.manaText = $('mana').querySelector('span');
    this.slotsEl = $('slots');
    this.pttEl = $('ptt');
    this.pttText = $('ptt-text');
    this.hurt = 0;
    this.lastSlotsKey = '';
  }

  show(on) { this.hud.classList.toggle('hidden', !on); }

  ptt(state, html) {
    this.pttEl.className = state || '';
    this.pttText.innerHTML = html;
  }

  pttIdle() {
    const g = this.game;
    this.ptt('', g.voice.supported
      ? 'Hold <b>V</b> and speak a spell · <b>Enter</b> to type'
      : 'Voice needs Chrome or Edge · press <b>Enter</b> to type a spell');
  }

  weaving(color) {
    const cross = $('crosshair');
    cross.classList.toggle('weaving', !!color);
    document.documentElement.style.setProperty('--weave', color || '#b45cff');
    $('fx-weave').style.opacity = color ? 0.35 : 0;
  }

  feed(html) {
    const d = document.createElement('div');
    d.innerHTML = html;
    $('feed').prepend(d);
    while ($('feed').children.length > 7) $('feed').lastChild.remove();
  }

  card(spell, source, ms) {
    const el = $('card');
    el.classList.remove('hidden');
    el.style.setProperty('--glow', readable(spell) + '99');
    const src = source === 'claude' ? `forged by Claude · ${(ms / 1000).toFixed(1)}s` : source === 'cache' ? 'from your spellbook' : source === 'fallback' ? '⚠ offline fallback' : source;
    el.innerHTML = `<div class="src">${esc(src)}</div><div class="t" style="color:${readable(spell)}">${esc(spell.name)}</div>
      <div class="f">${esc(spell.flavor || '')}</div>
      <div class="q">“${esc(spell.incantation)}”</div>
      <ul>${spell.effects.map((e) => describe(e)).join('')}</ul>
      <div class="stats">◆ ${spell.manaCost} mana · ⟳ ${spell.cooldown}s · power ${spell.power}</div>`;
    // restart animation
    el.style.animation = 'none'; void el.offsetWidth; el.style.animation = '';
    clearTimeout(this.cardTimer);
    this.cardTimer = setTimeout(() => el.classList.add('hidden'), 7000);
  }

  hurtFlash(amount) { this.hurt = Math.min(1, this.hurt + amount / 25); }

  damageNumber(pos, amount, color, actor, heal = false) {
    if (amount < 0.5 || actor === this.game.player) return;
    // merge with a recent number on the same actor
    const recent = this.nums.find((n) => n.actor === actor && n.heal === heal && n.t < 0.25);
    if (recent) {
      recent.amount += amount;
      recent.el.textContent = (heal ? '+' : '') + Math.round(recent.amount);
      return;
    }
    if (this.nums.length > 40) return;
    const el = document.createElement('div');
    el.textContent = (heal ? '+' : '') + Math.round(amount);
    el.style.color = color;
    if (actor === this.game.player) el.style.fontSize = '16px';
    this.numbers.appendChild(el);
    this.nums.push({ el, pos: pos.clone().add(new THREE.Vector3((Math.random() - 0.5) * 0.6, 0, (Math.random() - 0.5) * 0.6)), t: 0, amount, actor, heal });
  }

  renderSlots() {
    const g = this.game;
    const p = g.player;
    const key = JSON.stringify(g.slots.map((s) => s && s.name)) + g.selected;
    if (key !== this.lastSlotsKey) {
      this.lastSlotsKey = key;
      this.slotsEl.innerHTML = g.slots.map((s, i) => s
        ? `<div class="slot ${i === g.selected ? 'sel' : ''}"><span class="k">${i + 1}</span>
            <div class="gem" style="background:radial-gradient(${s.colors[1]}, ${s.colors[0]});color:${readable(s)}"></div>
            <div class="n">${esc(s.name)}</div><div class="m">◆ ${s.manaCost}</div><div class="cd"></div></div>`
        : `<div class="slot empty ${i === g.selected ? 'sel' : ''}"><span class="k">${i + 1}</span>speak a spell</div>`).join('');
    }
    const els = this.slotsEl.children;
    g.slots.forEach((s, i) => {
      if (!s) return;
      const cd = p.cooldowns.get(s.name) || 0;
      const el = els[i];
      el.querySelector('.cd').style.transform = `scaleY(${Math.min(1, cd / Math.max(0.01, s.cooldown))})`;
      el.classList.toggle('nomana', s.manaCost > p.mana);
    });
  }

  renderBook() {
    const g = this.game;
    const list = Object.values(g.book);
    $('book-list').innerHTML = list.length
      ? list.map((s, i) => `<div class="bk" data-i="${i}"><b style="color:${readable(s)}">${esc(s.name)}</b>
          <i>“${esc(s.incantation)}”</i>${esc(s.flavor || '')}<div style="color:#8fb8ff;margin-top:4px">◆ ${s.manaCost} · ⟳ ${s.cooldown}s</div></div>`).join('')
      : '<p>No spells yet. Hold V and speak!</p>';
    $('book-list').querySelectorAll('.bk').forEach((el) => {
      el.onclick = () => { g.slots[g.selected] = list[+el.dataset.i]; g.ui.renderSlots(); g.ui.feed(`Slot ${g.selected + 1}: <b>${esc(list[+el.dataset.i].name)}</b>`); };
    });
  }

  update(dt) {
    const g = this.game;
    const p = g.player;
    this.hpFill.style.transform = `scaleX(${p.hp / p.maxHp})`;
    this.hpShield.style.transform = `scaleX(${Math.min(1, p.shield / p.maxHp)})`;
    this.hpText.textContent = `${Math.ceil(p.hp)} / ${p.maxHp}${p.shield > 0 ? `  (+${Math.ceil(p.shield)} shield)` : ''}`;
    this.manaFill.style.transform = `scaleX(${p.mana / p.maxMana})`;
    this.manaText.textContent = `${Math.floor(p.mana)} / ${p.maxMana} mana`;
    const st = [...p.statuses.entries()].map(([k, v]) => `<div>${STATUS_ICONS[k] || ''} ${k} ${v.time.toFixed(1)}s</div>`)
      .concat([...p.buffs.entries()].map(([k, v]) => `<div style="border-color:#7fffb0">▲ ${k} ${v.time.toFixed(1)}s</div>`));
    const stHtml = st.join('');
    if (stHtml !== this._st) { $('statuses').innerHTML = stHtml; this._st = stHtml; }
    this.renderSlots();

    this.hurt = Math.max(0, this.hurt - dt * 1.5);
    $('fx-damage').style.opacity = this.hurt;
    $('fx-frost').style.opacity = p.statuses.has('freeze') ? 0.9 : p.statuses.has('slow') ? 0.35 : 0;
    const blind = p.statuses.get('blind');
    $('fx-blind').style.opacity = blind ? Math.min(0.92, blind.time * 0.6) * blind.strength + 0.05 : 0;
    $('fx-shield').style.opacity = p.shield > 0 ? 0.8 : 0;

    // floating numbers
    const cam = g.camera;
    const w = window.innerWidth, h = window.innerHeight;
    const v = new THREE.Vector3();
    this.nums = this.nums.filter((n) => {
      n.t += dt;
      if (n.t > 1) { n.el.remove(); return false; }
      v.copy(n.pos); v.y += n.t * 1.2;
      v.project(cam);
      if (v.z > 1) { n.el.style.display = 'none'; return true; }
      n.el.style.display = '';
      n.el.style.left = `${(v.x * 0.5 + 0.5) * w}px`;
      n.el.style.top = `${(-v.y * 0.5 + 0.5) * h}px`;
      n.el.style.opacity = String(1 - Math.max(0, n.t - 0.6) / 0.4);
      return true;
    });

    if (g.mode === 'battle') {
      $('wave').textContent = `WAVE ${g.wave}`;
      const left = g.actors.filter((a) => a.team === 'enemy' && a.alive).length;
      $('enemies').textContent = g.intermission > 0 ? `Next wave in ${Math.ceil(g.intermission)}…` : `${left} wizard${left === 1 ? '' : 's'} remain · ${g.kills} defeated`;
    } else {
      $('wave').textContent = 'PRACTICE';
      $('enemies').textContent = 'Dummies respawn · you cannot die';
    }
  }

  clearNumbers() { this.nums.forEach((n) => n.el.remove()); this.nums = []; }
}
