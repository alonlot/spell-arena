// Surface formulas: small, safe math expressions that color spell cores, beams, auras, zones and walls.
// The native game (game/scripts/spell_shader.gd) translates them into shader code; this file is the
// same grammar for the server, so invalid or hostile expressions are dropped before a spell is saved.
// Keep the two in sync (shared test cases: scripts/vfx-surface-cases.json).
//
// Grammar:  expr := term (('+'|'-') term)* ; term := unary (('*'|'/') unary)* ;
//           unary := ('-'|'+') unary | postfix ; postfix := primary ('.' swizzle)? ;
//           primary := number | name | name '(' args ')' | '(' expr ')'
// Types: 1 = float, 2 = vec2, 3 = vec3. Only whitelisted names exist; there are no loops,
// arrays, assignments or user identifiers.

export const MAX_LEN = 300;
export const MAX_NODES = 150;
export const MAX_DEPTH = 64;   // grammar recursion (about 5 per nesting level)
export const MAX_NUM = 10000;

export const VARS = { uv: 2, p: 3, t: 1, r: 1, a: 1, fres: 1, seed: 1, c1: 3, c2: 3, c3: 3, pi: 1 };

// kind: 'comp' = componentwise (all args float or the same vector size, floats are widened),
// 'any1' = any input -> float, fixed = exact arg dims and result.
export const FUNCS = {
  sin: { kind: 'comp', n: 1 }, cos: { kind: 'comp', n: 1 }, tan: { kind: 'comp', n: 1 },
  abs: { kind: 'comp', n: 1 }, sign: { kind: 'comp', n: 1 }, fract: { kind: 'comp', n: 1 },
  floor: { kind: 'comp', n: 1 }, ceil: { kind: 'comp', n: 1 }, sqrt: { kind: 'comp', n: 1 },
  exp: { kind: 'comp', n: 1 }, min: { kind: 'comp', n: 2 }, max: { kind: 'comp', n: 2 },
  pow: { kind: 'comp', n: 2 }, step: { kind: 'comp', n: 2 }, mix: { kind: 'comp', n: 3 },
  clamp: { kind: 'comp', n: 3 }, smoothstep: { kind: 'comp', n: 3 },
  length: { kind: 'any1', n: 1 }, dot: { kind: 'dot', n: 2 }, normalize: { kind: 'comp', n: 1 },
  noise: { kind: 'any1', n: 1 }, fbm: { kind: 'any1', n: 1 }, voronoi: { kind: 'any1', n: 1 }, ridged: { kind: 'any1', n: 1 }, cracks: { kind: 'any1', n: 1 },
  swirl: { kind: 'fixed', args: [2, 1], ret: 2 }, polar: { kind: 'fixed', args: [2], ret: 2 },
  rot: { kind: 'fixed', args: [2, 1], ret: 2 }, stripes: { kind: 'fixed', args: [1, 1], ret: 1 },
  rings: { kind: 'fixed', args: [1, 1], ret: 1 }, pulse: { kind: 'fixed', args: [1, 1], ret: 1 },
  hue: { kind: 'fixed', args: [1], ret: 3 },
  vec2: { kind: 'ctor', ret: 2 }, vec3: { kind: 'ctor', ret: 3 },
};

// What each surface slot must produce (color may also be a float: it becomes grey).
export const SLOTS = { color: [1, 3], alpha: [1], glow: [1], distort: [1] };

class ExprError extends Error {}
const fail = (m) => { throw new ExprError(m); };

export function tokenize(src) {
  if (typeof src !== 'string') fail('not a string');
  if (src.length > MAX_LEN) fail('too long');
  const out = [];
  let i = 0;
  while (i < src.length) {
    const ch = src[i];
    if (ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r') { i++; continue; }
    if ((ch >= '0' && ch <= '9') || (ch === '.' && src[i + 1] >= '0' && src[i + 1] <= '9')) {
      let j = i;
      while (j < src.length && src[j] >= '0' && src[j] <= '9') j++;
      if (src[j] === '.') { j++; while (j < src.length && src[j] >= '0' && src[j] <= '9') j++; }
      const text = src.slice(i, j);
      if (text.replace('.', '').length > 8) fail('number too long');
      const v = parseFloat(text);
      if (!Number.isFinite(v) || v > MAX_NUM) fail('number too big');
      out.push({ k: 'num', v });
      i = j;
      continue;
    }
    if (/[A-Za-z_]/.test(ch)) {
      let j = i;
      while (j < src.length && /[A-Za-z0-9_]/.test(src[j])) j++;
      const name = src.slice(i, j);
      if (name.length > 12) fail('unknown name');
      out.push({ k: 'id', v: name });
      i = j;
      continue;
    }
    if ('+-*/(),.'.includes(ch)) { out.push({ k: ch }); i++; continue; }
    fail(`bad character "${ch}"`);
  }
  out.push({ k: 'end' });
  return out;
}

// Parses and type-checks. Returns the AST: {op, dim, ...}.
export function parse(src) {
  const toks = tokenize(src);
  let pos = 0;
  let nodes = 0;
  const peek = () => toks[pos];
  const eat = (k) => { if (toks[pos].k !== k) fail(`expected ${k}`); return toks[pos++]; };
  const node = (n) => { if (++nodes > MAX_NODES) fail('too complex'); return n; };

  function expr(d) {
    if (d > MAX_DEPTH) fail('too deep');
    let l = term(d + 1);
    while (peek().k === '+' || peek().k === '-') {
      const op = toks[pos++].k;
      l = binary(op, l, term(d + 1));
    }
    return l;
  }
  function term(d) {
    let l = unary(d + 1);
    while (peek().k === '*' || peek().k === '/') {
      const op = toks[pos++].k;
      l = binary(op, l, unary(d + 1));
    }
    return l;
  }
  function binary(op, l, r) {
    if (l.dim !== r.dim && l.dim !== 1 && r.dim !== 1) fail(`cannot ${op} vec${l.dim} and vec${r.dim}`);
    return node({ op, l, r, dim: Math.max(l.dim, r.dim) });
  }
  function unary(d) {
    if (d > MAX_DEPTH) fail('too deep');
    if (peek().k === '-') { pos++; const e = unary(d + 1); return node({ op: 'neg', e, dim: e.dim }); }
    if (peek().k === '+') { pos++; return unary(d + 1); }
    return postfix(d + 1);
  }
  function postfix(d) {
    let e = primary(d + 1);
    if (peek().k === '.') {
      pos++;
      const sw = eat('id').v;
      if (!/^([xyz]{1,3}|[rgb]{1,3})$/.test(sw)) fail('bad swizzle');
      if (e.dim === 1) fail('swizzle on a float');
      for (const c of sw) if ('xyzrgb'.indexOf(c) % 3 >= e.dim) fail('swizzle out of range');
      e = node({ op: 'swz', e, sw: sw.replace(/r/g, 'x').replace(/g/g, 'y').replace(/b/g, 'z'), dim: sw.length });
    }
    return e;
  }
  function primary(d) {
    const tk = toks[pos++];
    if (tk.k === 'num') return node({ op: 'num', v: tk.v, dim: 1 });
    if (tk.k === '(') { const e = expr(d + 1); eat(')'); return e; }
    if (tk.k !== 'id') fail('unexpected symbol');
    const name = tk.v;
    if (peek().k === '(') {
      const f = Object.prototype.hasOwnProperty.call(FUNCS, name) ? FUNCS[name] : null;
      if (!f) fail(`unknown function ${name}`);
      pos++;
      const args = [];
      if (peek().k !== ')') {
        args.push(expr(d + 1));
        while (peek().k === ',') { pos++; args.push(expr(d + 1)); if (args.length > 4) fail('too many arguments'); }
      }
      eat(')');
      return node(call(name, f, args));
    }
    if (!Object.prototype.hasOwnProperty.call(VARS, name)) fail(`unknown name ${name}`);
    return node({ op: 'var', name, dim: VARS[name] });
  }
  function call(name, f, args) {
    const want = f.kind === 'fixed' ? f.args.length : f.n;
    if (f.kind !== 'ctor' && args.length !== want) fail(`${name} takes ${want} argument(s)`);
    let dim;
    switch (f.kind) {
      case 'comp': {
        dim = Math.max(...args.map((x) => x.dim));
        if (args.some((x) => x.dim !== 1 && x.dim !== dim)) fail(`${name}: mixed vector sizes`);
        break;
      }
      case 'any1': dim = 1; break;
      case 'dot': {
        const m = Math.max(args[0].dim, args[1].dim);
        if (args.some((x) => x.dim !== 1 && x.dim !== m)) fail('dot: mixed vector sizes');
        dim = 1;
        break;
      }
      case 'fixed':
        f.args.forEach((w, i) => { if (args[i].dim !== w) fail(`${name}: argument ${i + 1} must be ${w === 1 ? 'a number' : 'vec' + w}`); });
        dim = f.ret;
        break;
      case 'ctor': {
        const total = args.reduce((s, x) => s + x.dim, 0);
        if (!(args.length === 1 && args[0].dim === 1) && total !== f.ret) fail(`${name}: wrong number of components`);
        dim = f.ret;
        break;
      }
      default: fail('bad function');
    }
    return { op: 'call', name, args, dim };
  }

  const ast = expr(0);
  if (peek().k !== 'end') fail('unexpected text after the expression');
  return { ast, nodes };
}

// Checks one expression for a slot. Returns {ok:true, nodes} or {ok:false, error}.
export function validateExpr(src, slot = 'color') {
  try {
    const { ast, nodes } = parse(src);
    const dims = SLOTS[slot] || [1];
    if (!dims.includes(ast.dim)) return { ok: false, error: `${slot} must be ${slot === 'color' ? 'a color (vec3) or a number' : 'a number'}` };
    return { ok: true, nodes };
  } catch (e) {
    if (e instanceof ExprError) return { ok: false, error: e.message };
    return { ok: false, error: 'invalid' };
  }
}

// Cleans a surface object (or a lone color formula): keeps the valid slots, drops the rest. Returns null when nothing usable is left.
// The whole surface is limited to MAX_NODES * 2 nodes in total.
export function normSurface(s) {
  if (typeof s === 'string') s = { color: s };   // a lone formula is the color
  if (!s || typeof s !== 'object' || Array.isArray(s)) return null;
  const out = {};
  let total = 0;
  for (const slot of Object.keys(SLOTS)) {
    let src = s[slot];
    if (typeof src === 'number' && Number.isFinite(src)) src = String(Math.min(MAX_NUM, Math.max(-MAX_NUM, src)));
    if (typeof src !== 'string' || !src.trim()) continue;
    src = src.trim();
    const v = validateExpr(src, slot);
    if (!v.ok || total + v.nodes > MAX_NODES * 2) continue;
    total += v.nodes;
    out[slot] = src;
  }
  return Object.keys(out).length ? out : null;
}
