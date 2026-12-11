import * as THREE from 'three';
import { STATUS_ICONS } from './actor.js';
import { WEAPONS } from './weapons.js';
import { ENCHANT_COST } from './spell-schema.js';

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

// A dark version of a spell color for text on parchment.
function ink(spell) {
  const h = new THREE.Color(spell.colors[0]).getHSL({});
  return '#' + new THREE.Color().setHSL(h.h, Math.min(0.8, Math.max(0.5, h.s)), 0.3).getHexString();
}

function enchantLines(en) {
  const out = [];
  if (en.bonusDamage) out.push(`<li>+${en.bonusDamage} weapon damage</li>`);
  if (en.onHit.length) out.push(`<li style="list-style:none;opacity:.7">on hit:</li><ul>${en.onHit.map((x) => describe(x, 1)).join('')}</ul>`);
  if (en.onSwing.length) out.push(`<li style="list-style:none;opacity:.7">on every swing:</li><ul>${en.onSwing.map((x) => describe(x, 1)).join('')}</ul>`);
  if (en.passive) out.push(`<li>while held: +${Math.round(en.passive.amount * 100)}% ${esc(en.passive.stat)}</li>`);
  return out;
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
    this.bookTab = 'spells';
    this.bookSel = null;
    this.toastTimer = null;
  }

  toast(html) {
    const el = $('toast');
    el.innerHTML = html;
    el.classList.remove('hidden');
    el.style.animation = 'none'; void el.offsetWidth; el.style.animation = '';
    clearTimeout(this.toastTimer);
    this.toastTimer = setTimeout(() => el.classList.add('hidden'), 3500);
  }

  prompt(html) {
    const el = $('prompt');
    if (!html) { if (!el.classList.contains('hidden')) el.classList.add('hidden'); return; }
    if (el.innerHTML !== html) el.innerHTML = html;
    el.classList.remove('hidden');
  }

  enchantCard(en, source) {
    const el = $('card');
    el.classList.remove('hidden');
    el.style.setProperty('--glow', readable(en) + '99');
    const src = source === 'claude' ? 'forged by Claude' : source === 'cache' ? 'from your spellbook' : source === 'fallback' ? '⚠ offline fallback' : source;
    el.innerHTML = `<div class="src">${esc(src)}</div><div class="t" style="color:${readable(en)}">${esc(en.name)}</div>
      <div class="f">${esc(en.flavor || '')}</div>
      <div class="q">“${esc(en.incantation)}”</div>
      <ul>${enchantLines(en).join('')}</ul>
      <div class="stats">◆ ${ENCHANT_COST} mana to apply${en.swingMana ? ` · ${en.swingMana} mana per swing` : ''} · power ${en.power}</div>`;
    el.style.animation = 'none'; void el.offsetWidth; el.style.animation = '';
    clearTimeout(this.cardTimer);
    this.cardTimer = setTimeout(() => el.classList.add('hidden'), 7000);
  }

  renderWeapon() {
    const p = this.game.player;
    const w = p.weapon;
    const d = WEAPONS[w.type];
    const key = w.type + (w.enchant ? w.enchant.name : '');
    if (key === this._wk) return;
    this._wk = key;
    const el = $('weapon');
    el.querySelector('.ic').textContent = d.icon;
    el.querySelector('.wn').textContent = d.name;
    const we = el.querySelector('.we');
    if (w.enchant) {
      we.innerHTML = `✦ <span style="color:${readable(w.enchant)}">${esc(w.enchant.name)}</span>`;
      el.classList.add('ench');
      el.style.setProperty('--ench', readable(w.enchant));
    } else {
      we.innerHTML = '<i style="opacity:.7">Not enchanted · say "enchant …"</i>';
      el.classList.remove('ench');
    }
    const dmg = d.damage + (w.enchant ? w.enchant.bonusDamage : 0);
    el.querySelector('.ws').textContent = `${d.kind === 'bow' ? 'Arrows' : 'Melee'} · ${dmg} dmg · left click`;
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
    const tab = this.bookTab;
    document.querySelectorAll('#tabs .tab').forEach((t) => t.classList.toggle('on', t.dataset.tab === tab));
    const src = tab === 'spells' ? g.book : g.enchants;
    const entries = Object.entries(src).sort((a, b) => (b[1].createdAt || 0) - (a[1].createdAt || 0));
    $('book-title').textContent = tab === 'spells' ? 'Spells' : 'Enchantments';
    $('book-count').textContent = tab === 'spells'
      ? `${entries.length} spell${entries.length === 1 ? '' : 's'} written by Claude`
      : `${entries.length} enchantment${entries.length === 1 ? '' : 's'} · say "enchant …" to forge one`;
    if (!this.bookSel || !src[this.bookSel]) this.bookSel = entries[0]?.[0] || null;
    const list = $('book-list');
    list.innerHTML = entries.length ? entries.map(([k, s]) => {
      const isNew = g.newKeys.has((tab === 'spells' ? 'spell:' : 'enchant:') + k);
      const slot = tab === 'spells' ? g.slots.findIndex((x) => x === s) : -1;
      const tag = tab === 'spells' ? (slot >= 0 ? `slot ${slot + 1}` : `◆ ${s.manaCost}`) : (g.player.weapon.enchant === s ? 'on weapon' : '');
      return `<div class="bk ${k === this.bookSel ? 'sel' : ''} ${isNew ? 'new' : ''}" data-k="${esc(k)}">
        <div class="gem" style="background:radial-gradient(${s.colors[1]}, ${s.colors[0]})"></div>
        <div><div class="nm" style="color:${ink(s)}">${esc(s.name)}</div><div class="iq">“${esc(s.incantation)}”</div></div>
        <div class="tag">${esc(tag)}</div></div>`;
    }).join('') : `<div class="empty">${tab === 'spells' ? 'The pages are empty.<br>Hold V and speak a spell.' : 'No enchantments yet.<br>Find a weapon, then say<br>"enchant my sword with lightning".'}</div>`;
    list.querySelectorAll('.bk').forEach((el) => { el.onclick = () => { this.bookSel = el.dataset.k; this.game.audio.pageTurn(); this.renderBook(); }; });
    this.renderDetail();
  }

  renderDetail() {
    const g = this.game;
    const tab = this.bookTab;
    const det = $('book-detail');
    const s = this.bookSel && (tab === 'spells' ? g.book : g.enchants)[this.bookSel];
    if (!s) { det.innerHTML = '<div class="empty">Choose a page on the left.</div>'; return; }
    const sig = `background:radial-gradient(circle, ${s.colors[1]} 0 18%, ${s.colors[0]} 40%, transparent 70%)`;
    let body, acts;
    if (tab === 'spells') {
      body = `<ul>${s.effects.map((e) => describe(e)).join('')}</ul>
        <div class="st">◆ ${s.manaCost} mana · ⟳ ${s.cooldown}s · power ${s.power}</div>`;
      acts = `<div style="width:100%;text-align:center;font-size:13px">Put in slot:</div>`
        + g.slots.map((x, i) => `<button class="slotb" data-slot="${i}">${i + 1}</button>`).join('')
        + `<button class="danger" data-forget="1">Tear out page</button>`;
    } else {
      body = `<ul>${enchantLines(s).join('')}</ul>
        <div class="st">◆ ${ENCHANT_COST} mana to apply${s.swingMana ? ` · ${s.swingMana} per swing` : ''} · power ${s.power}</div>`;
      acts = `<button data-apply="1">Enchant my ${esc(WEAPONS[g.player.weapon.type].name)}</button><button class="danger" data-forget="1">Tear out page</button>`;
    }
    det.innerHTML = `<div class="detail"><div class="sig" style="${sig}"></div><h3 style="color:${ink(s)}">${esc(s.name)}</h3>
      <div class="fl">${esc(s.flavor || '')}</div><div class="iq">“${esc(s.incantation)}”</div>${body}<div class="acts">${acts}</div></div>`;
    det.querySelectorAll('[data-slot]').forEach((b) => {
      b.onclick = () => {
        const i = +b.dataset.slot;
        g.slots[i] = s; g.selected = i;
        this.feed(`Slot ${i + 1}: <b>${esc(s.name)}</b>`);
        this.renderBook();
      };
    });
    const ap = det.querySelector('[data-apply]');
    if (ap) ap.onclick = () => { g.applyEnchant(s, null); this.renderBook(); };
    det.querySelector('[data-forget]').onclick = async () => {
      const kind = tab === 'spells' ? 'spell' : 'enchant';
      const key = this.bookSel;
      try { await fetch(`/api/spellbook?kind=${kind}&incantation=${encodeURIComponent(s.incantation)}`, { method: 'DELETE' }); } catch { /* offline */ }
      if (kind === 'spell') {
        delete g.book[key];
        g.slots = g.slots.map((x) => (x === s ? null : x));
      } else delete g.enchants[key];
      this.bookSel = null;
      this.renderBook();
    };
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
      .concat([...p.buffs.entries()].map(([k, v]) => `<div style="border-color:#7fffb0">▲ ${k} ${v.passive ? '(weapon)' : v.time.toFixed(1) + 's'}</div>`));
    const stHtml = st.join('');
    if (stHtml !== this._st) { $('statuses').innerHTML = stHtml; this._st = stHtml; }
    this.renderSlots();
    this.renderWeapon();
    if ((this._areaT = (this._areaT || 0) - dt) <= 0) {
      this._areaT = 0.5;
      const name = g.minimap.areaName(p.pos);
      if (name !== this._area) { this._area = name; $('area').textContent = name; }
    }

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
      $('enemies').textContent = g.intermission > 0 ? `Next wave in ${Math.ceil(g.intermission)}…` : `${left} foe${left === 1 ? '' : 's'} remain · ${g.kills} defeated`;
    } else {
      $('wave').textContent = 'PRACTICE';
      $('enemies').textContent = 'Dummies respawn · you cannot die';
    }
  }

  clearNumbers() { this.nums.forEach((n) => n.el.remove()); this.nums = []; }
}
