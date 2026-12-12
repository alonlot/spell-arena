class_name SpellShader
extends RefCounted
## Surface formulas: turns small, safe math expressions (from the spell JSON, written by the AI or
## received from other players) into Godot shader code inside fixed templates.
##   surface = {"color": expr, "alpha": expr, "glow": expr, "distort": expr}   (all optional)
## Security: the tokenizer accepts only numbers, whitelisted names and + - * / ( ) , . ; the parser
## type-checks everything and the code generator writes only its own text (numbers are re-printed,
## names are mapped to fixed identifiers). No loops, arrays, assignments or user identifiers.
## Limits: 300 chars per expression, 150 nodes, about 12 nesting levels, numbers <= 10000.
## The same grammar is in public/js/vfx-surface.js (server side); shared cases: scripts/vfx-surface-cases.json.
##
## Use:  var m := SpellShader.material_for(spell.vfx.surface, palette, "sphere")   # null = use the normal look
## Variants: "sphere" (cores, auras, shields), "billboard" (camera-facing glow quad), "beam" (cylinder along Y),
## "disc" (ground zone, plane), "wall" (energy wall). Add "_lit" for a lit, alpha-blended look (shape parts).

const MAX_LEN := 300
const MAX_NODES := 150
const MAX_DEPTH := 64     # grammar recursion (about 5 per nesting level)
const MAX_NUM := 10000.0
const VARIANTS := ["sphere", "billboard", "beam", "disc", "wall"]

const VARS := {"uv": 2, "p": 3, "t": 1, "r": 1, "a": 1, "fres": 1, "seed": 1, "c1": 3, "c2": 3, "c3": 3, "pi": 1}
const VAR_CODE := {"uv": "s_uv", "p": "s_p", "t": "s_t", "r": "s_r", "a": "s_a", "fres": "s_fres", "seed": "s_seed",
	"c1": "s_c1", "c2": "s_c2", "c3": "s_c3", "pi": "3.14159265"}
# kind: comp = componentwise (floats are widened to the vector size), any1 = anything -> float,
# fixed = exact argument sizes, ctor = vec2/vec3 constructor.
const FUNCS := {
	"sin": ["comp", 1], "cos": ["comp", 1], "tan": ["comp", 1], "abs": ["comp", 1], "sign": ["comp", 1],
	"fract": ["comp", 1], "floor": ["comp", 1], "ceil": ["comp", 1], "sqrt": ["comp", 1], "exp": ["comp", 1],
	"min": ["comp", 2], "max": ["comp", 2], "pow": ["comp", 2], "step": ["comp", 2], "mix": ["comp", 3],
	"clamp": ["comp", 3], "smoothstep": ["comp", 3], "normalize": ["comp", 1],
	"length": ["any1", 1], "dot": ["dot", 2], "noise": ["any1", 1], "fbm": ["any1", 1], "voronoi": ["any1", 1], "ridged": ["any1", 1],
	"cracks": ["any1", 1],
	"swirl": ["fixed", [2, 1], 2], "polar": ["fixed", [2], 2], "rot": ["fixed", [2, 1], 2], "stripes": ["fixed", [1, 1], 1],
	"rings": ["fixed", [1, 1], 1], "pulse": ["fixed", [1, 1], 1], "hue": ["fixed", [1], 3],
	"vec2": ["ctor", 2], "vec3": ["ctor", 3],
}
const SLOTS := {"color": [1, 3], "alpha": [1], "glow": [1], "distort": [1]}
const DEFAULTS := {"color": "c1", "alpha": "1", "glow": "1"}

static var _shaders := {}     # key -> Shader (null = failed)
static var _mats := {}        # key -> ShaderMaterial
static var _warned := {}
static var _checked_renderer := false
static var _can_check := false


# ---------------------------------------------------------------- tokenizer
static func _is_digit(c: int) -> bool:
	return c >= 48 and c <= 57


static func _is_alpha(c: int) -> bool:
	return (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95


## Returns {toks: Array} or {error: String}. A token is [kind, value].
static func tokenize(src: String) -> Dictionary:
	if src.length() > MAX_LEN:
		return {error = "too long"}
	var toks: Array = []
	var i := 0
	var n := src.length()
	while i < n:
		var c := src.unicode_at(i)
		if c == 32 or c == 9 or c == 10 or c == 13:
			i += 1
			continue
		if _is_digit(c) or (c == 46 and i + 1 < n and _is_digit(src.unicode_at(i + 1))):
			var j := i
			while j < n and _is_digit(src.unicode_at(j)):
				j += 1
			if j < n and src.unicode_at(j) == 46:
				j += 1
				while j < n and _is_digit(src.unicode_at(j)):
					j += 1
			var text := src.substr(i, j - i)
			if text.replace(".", "").length() > 8:
				return {error = "number too long"}
			var v := text.to_float()
			if v > MAX_NUM:
				return {error = "number too big"}
			toks.append(["num", v])
			i = j
			continue
		if _is_alpha(c):
			var j := i
			while j < n and (_is_alpha(src.unicode_at(j)) or _is_digit(src.unicode_at(j))):
				j += 1
			var name := src.substr(i, j - i)
			if name.length() > 12:
				return {error = "unknown name"}
			toks.append(["id", name])
			i = j
			continue
		var ch := char(c)
		if ch in ["+", "-", "*", "/", "(", ")", ",", "."]:
			toks.append([ch, null])
			i += 1
			continue
		return {error = "bad character"}
	toks.append(["end", null])
	return {toks = toks}


# ---------------------------------------------------------------- parser + type checker
class _Parser:
	var toks: Array
	var pos := 0
	var nodes := 0
	var err := ""

	func peek() -> String:
		return toks[pos][0]

	func fail(m: String) -> Dictionary:
		if err == "":
			err = m
		return {}

	func node(d: Dictionary) -> Dictionary:
		nodes += 1
		if nodes > SpellShader.MAX_NODES:
			return fail("too complex")
		return d

	func expr(d: int) -> Dictionary:
		if d > SpellShader.MAX_DEPTH:
			return fail("too deep")
		var l := term(d + 1)
		while err == "" and (peek() == "+" or peek() == "-"):
			var op: String = toks[pos][0]
			pos += 1
			var r := term(d + 1)
			if err != "":
				return {}
			l = binary(op, l, r)
		return l if err == "" else {}

	func term(d: int) -> Dictionary:
		var l := unary(d + 1)
		while err == "" and (peek() == "*" or peek() == "/"):
			var op: String = toks[pos][0]
			pos += 1
			var r := unary(d + 1)
			if err != "":
				return {}
			l = binary(op, l, r)
		return l if err == "" else {}

	func binary(op: String, l: Dictionary, r: Dictionary) -> Dictionary:
		if l.dim != r.dim and l.dim != 1 and r.dim != 1:
			return fail("mixed vector sizes")
		return node({op = op, l = l, r = r, dim = maxi(l.dim, r.dim)})

	func unary(d: int) -> Dictionary:
		if d > SpellShader.MAX_DEPTH:
			return fail("too deep")
		if peek() == "-":
			pos += 1
			var e := unary(d + 1)
			if err != "":
				return {}
			return node({op = "neg", e = e, dim = e.dim})
		if peek() == "+":
			pos += 1
			return unary(d + 1)
		return postfix(d + 1)

	func postfix(d: int) -> Dictionary:
		var e := primary(d + 1)
		if err != "":
			return {}
		if peek() == ".":
			pos += 1
			if peek() != "id":
				return fail("bad swizzle")
			var sw: String = toks[pos][1]
			pos += 1
			if sw.length() > 3 or e.dim == 1:
				return fail("bad swizzle")
			var set_xyz := true
			var set_rgb := true
			for ch in sw:
				if not ch in ["x", "y", "z"]:
					set_xyz = false
				if not ch in ["r", "g", "b"]:
					set_rgb = false
			if not (set_xyz or set_rgb):
				return fail("bad swizzle")
			var norm := sw.replace("r", "x").replace("g", "y").replace("b", "z")
			for ch in norm:
				if "xyz".find(ch) >= e.dim:
					return fail("swizzle out of range")
			e = node({op = "swz", e = e, sw = norm, dim = norm.length()})
		return e

	func primary(d: int) -> Dictionary:
		var tk: Array = toks[pos]
		pos += 1
		match tk[0]:
			"num":
				return node({op = "num", v = float(tk[1]), dim = 1})
			"(":
				var e := expr(d + 1)
				if err != "":
					return {}
				if peek() != ")":
					return fail("expected )")
				pos += 1
				return e
			"id":
				pass
			_:
				pos -= 1 if tk[0] == "end" else 0
				return fail("unexpected symbol")
		var name: String = tk[1]
		if peek() == "(":
			if not SpellShader.FUNCS.has(name):
				return fail("unknown function")
			pos += 1
			var args: Array = []
			if peek() != ")":
				args.append(expr(d + 1))
				while err == "" and peek() == ",":
					pos += 1
					args.append(expr(d + 1))
					if args.size() > 4:
						return fail("too many arguments")
			if err != "":
				return {}
			if peek() != ")":
				return fail("expected )")
			pos += 1
			return make_call(name, args)
		if not SpellShader.VARS.has(name):
			return fail("unknown name")
		return node({op = "var", name = name, dim = SpellShader.VARS[name]})

	func make_call(name: String, args: Array) -> Dictionary:
		var f: Array = SpellShader.FUNCS[name]
		var kind: String = f[0]
		var dim := 1
		match kind:
			"comp", "any1", "dot":
				if args.size() != int(f[1]):
					return fail("wrong argument count")
				var m := 1
				for x in args:
					m = maxi(m, x.dim)
				for x in args:
					if x.dim != 1 and x.dim != m:
						return fail("mixed vector sizes")
				dim = m if kind == "comp" else 1
			"fixed":
				var want: Array = f[1]
				if args.size() != want.size():
					return fail("wrong argument count")
				for i in want.size():
					if args[i].dim != int(want[i]):
						return fail("wrong argument type")
				dim = int(f[2])
			"ctor":
				var total := 0
				for x in args:
					total += int(x.dim)
				dim = int(f[1])
				if not (args.size() == 1 and args[0].dim == 1) and total != dim:
					return fail("wrong number of components")
		return node({op = "call", name = name, args = args, dim = dim})


## Parses and type-checks. Returns {ast, nodes} or {error}.
static func parse(src: String) -> Dictionary:
	var tk := tokenize(src)
	if tk.has("error"):
		return {error = tk.error}
	var ps := _Parser.new()
	ps.toks = tk.toks
	var ast := ps.expr(0)
	if ps.err == "" and ps.peek() != "end":
		ps.err = "unexpected text after the expression"
	if ps.err != "":
		return {error = ps.err}
	return {ast = ast, nodes = ps.nodes}


## "" when the expression is valid for the slot, else the reason.
static func validate(src, slot := "color") -> String:
	if not (src is String):
		return "not a string"
	var r := parse(src)
	if r.has("error"):
		return r.error
	if not int(r.ast.dim) in SLOTS.get(slot, [1]):
		return "wrong type for " + slot
	return ""


# ---------------------------------------------------------------- code generation
static func _widen(code: String, from: int, to: int) -> String:
	if from == to or to == 1:
		return code
	return "vec%d(%s)" % [to, code]


static func _to3(n: Dictionary) -> String:
	var c := _gen(n)
	match int(n.dim):
		1: return "vec3(%s, 0.0, 0.0)" % c
		2: return "vec3(%s, 0.0)" % c
	return c


static func _num(v: float) -> String:
	var s := "%.6f" % clampf(v, -MAX_NUM, MAX_NUM)
	return s


static func _gen(n: Dictionary) -> String:
	match n.op:
		"num":
			return _num(n.v)
		"var":
			return VAR_CODE[n.name]
		"neg":
			return "(-%s)" % _gen(n.e)
		"swz":
			return "(%s).%s" % [_gen(n.e), n.sw]
		"+", "-", "*":
			return "(%s %s %s)" % [_gen(n.l), n.op, _gen(n.r)]
		"/":
			return "(%s / sf_nz%d(%s))" % [_gen(n.l), int(n.r.dim), _gen(n.r)]
		"call":
			return _gen_call(n)
	return "0.0"


static func _gen_call(n: Dictionary) -> String:
	var name: String = n.name
	var args: Array = n.args
	var f: Array = FUNCS[name]
	var parts: Array = []
	match f[0]:
		"comp":
			for x in args:
				parts.append(_widen(_gen(x), x.dim, n.dim))
			match name:
				"sqrt": return "sqrt(abs(%s))" % parts[0]
				"pow": return "pow(abs(%s) + 0.0001, clamp(%s, -8.0, 8.0))" % [parts[0], parts[1]]
				"tan": return "clamp(tan(%s), -50.0, 50.0)" % parts[0]
				"exp": return "exp(min(%s, 8.0))" % parts[0]
			return "%s(%s)" % [name, ", ".join(parts)]
		"dot":
			var m := maxi(args[0].dim, args[1].dim)
			return "dot(%s, %s)" % [_widen(_gen(args[0]), args[0].dim, m), _widen(_gen(args[1]), args[1].dim, m)]
		"any1":
			if name == "length":
				return "length(%s)" % _gen(args[0])
			return "sf_%s(%s)" % [name, _to3(args[0])]
		"fixed":
			for x in args:
				parts.append(_gen(x))
			return "sf_%s(%s)" % [name, ", ".join(parts)]
		"ctor":
			for x in args:
				parts.append(_gen(x))
			return "%s(%s)" % [name, ", ".join(parts)]
	return "0.0"


## Translates one expression to shader code for a slot. Returns {code} or {error}.
static func translate(src, slot: String) -> Dictionary:
	if not (src is String):
		return {error = "not a string"}
	var r := parse(src)
	if r.has("error"):
		return {error = r.error}
	var d := int(r.ast.dim)
	if not d in SLOTS[slot]:
		return {error = "wrong type for " + slot}
	var code := _gen(r.ast)
	if slot == "color" and d == 1:
		code = "vec3(%s)" % code
	return {code = code, nodes = r.nodes}


# ---------------------------------------------------------------- templates
const LIB := """
float sf_nz1(float x) { return x >= 0.0 ? max(x, 0.001) : min(x, -0.001); }
vec2 sf_nz2(vec2 x) { return mix(min(x, vec2(-0.001)), max(x, vec2(0.001)), step(vec2(0.0), x)); }
vec3 sf_nz3(vec3 x) { return mix(min(x, vec3(-0.001)), max(x, vec3(0.001)), step(vec3(0.0), x)); }
float sf_h3(vec3 p) { p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3)); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float sf_noise(vec3 x) {
	x = clamp(x, vec3(-5000.0), vec3(5000.0));
	vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(sf_h3(i), sf_h3(i + vec3(1.0, 0.0, 0.0)), f.x), mix(sf_h3(i + vec3(0.0, 1.0, 0.0)), sf_h3(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(sf_h3(i + vec3(0.0, 0.0, 1.0)), sf_h3(i + vec3(1.0, 0.0, 1.0)), f.x), mix(sf_h3(i + vec3(0.0, 1.0, 1.0)), sf_h3(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}
float sf_fbm(vec3 x) { float s = 0.0; float k = 0.5; for (int i = 0; i < 4; i++) { s += k * sf_noise(x); x = x * 2.03 + vec3(1.7, 9.2, 3.1); k *= 0.5; } return s / 0.9375; }
float sf_ridged(vec3 x) { float s = 0.0; float k = 0.5; for (int i = 0; i < 4; i++) { s += k * (1.0 - abs(sf_noise(x) * 2.0 - 1.0)); x = x * 2.03 + vec3(4.1, 1.3, 7.7); k *= 0.5; } return s / 0.9375; }
float sf_voronoi(vec3 x) {
	x = clamp(x, vec3(-5000.0), vec3(5000.0));
	vec3 i = floor(x); vec3 f = fract(x); float d = 8.0;
	for (int z = -1; z <= 1; z++) { for (int y = -1; y <= 1; y++) { for (int k = -1; k <= 1; k++) {
		vec3 g = vec3(float(k), float(y), float(z));
		vec3 o = vec3(sf_h3(i + g), sf_h3(i + g + vec3(7.1, 3.3, 1.7)), sf_h3(i + g + vec3(2.9, 8.1, 5.3)));
		d = min(d, length(g + o - f));
	} } }
	return clamp(d, 0.0, 1.5);
}
float sf_cracks(vec3 x) {
	x = clamp(x, vec3(-5000.0), vec3(5000.0));
	vec3 i = floor(x); vec3 f = fract(x); float d1 = 8.0; float d2 = 8.0;
	for (int z = -1; z <= 1; z++) { for (int y = -1; y <= 1; y++) { for (int k = -1; k <= 1; k++) {
		vec3 g = vec3(float(k), float(y), float(z));
		vec3 o = vec3(sf_h3(i + g), sf_h3(i + g + vec3(7.1, 3.3, 1.7)), sf_h3(i + g + vec3(2.9, 8.1, 5.3)));
		float d = length(g + o - f);
		if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
	} } }
	return 1.0 - smoothstep(0.0, 0.12, d2 - d1);
}
vec2 sf_rot(vec2 v, float an) { float c = cos(an); float s = sin(an); return vec2(v.x * c - v.y * s, v.x * s + v.y * c); }
vec2 sf_swirl(vec2 v, float k) { return sf_rot(v, k * length(v)); }
vec2 sf_polar(vec2 v) { return vec2(length(v), atan(v.y, v.x) / 6.2831853 + 0.5); }
float sf_stripes(float x, float n) { return 0.5 + 0.5 * sin(x * n * 6.2831853); }
float sf_rings(float r, float n) { return 0.5 + 0.5 * cos(r * n * 6.2831853); }
float sf_pulse(float t, float hz) { return 0.5 + 0.5 * sin(t * hz * 6.2831853); }
vec3 sf_hue(float x) { return clamp(abs(fract(x + vec3(0.0, 0.6666667, 0.3333333)) * 6.0 - 3.0) - 1.0, 0.0, 1.0); }
float sf_okf(float x) { return isnan(x) ? 0.0 : clamp(x, -64.0, 64.0); }
vec3 sf_ok3(vec3 v) { return vec3(sf_okf(v.x), sf_okf(v.y), sf_okf(v.z)); }
"""

const ARGS := "vec2 s_uv, vec3 s_p, float s_t, float s_r, float s_a, float s_fres, float s_seed, vec3 s_c1, vec3 s_c2, vec3 s_c3"
const UNIFORMS := """
uniform vec4 c1 : source_color = vec4(1.0, 0.5, 0.2, 1.0);
uniform vec4 c2 : source_color = vec4(1.0, 0.9, 0.5, 1.0);
uniform vec4 c3 : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float seed = 0.0;
uniform float energy = 1.0;
uniform float fade = 1.0;
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform float distort_amount = 0.25;
varying vec3 v_p;
"""


static func _template(variant: String, lit: bool, fns: Dictionary) -> String:
	var head := "shader_type spatial;\n"
	if lit:
		head += "render_mode blend_mix, cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx%s;\n" % \
			(", depth_prepass_alpha" if fns.has("alpha") else "")
	else:
		var cull := "cull_disabled" if variant in ["billboard", "disc", "wall", "beam"] else "cull_back"
		head += "render_mode blend_add, unshaded, %s, depth_draw_never, shadows_disabled;\n" % cull
	var code := head + UNIFORMS + LIB
	for slot in ["color", "alpha", "glow", "distort"]:
		if fns.has(slot):
			var ret := "vec3" if slot == "color" else "float"
			var wrap := "sf_ok3" if slot == "color" else "sf_okf"
			code += "%s u_%s(%s) { return %s(%s); }\n" % [ret, slot, ARGS, wrap, fns[slot]]
	var call_args := "s_uv, s_p, TIME, s_r, s_a, s_fres, seed, c1.rgb, c2.rgb, c3.rgb"
	# vertex
	code += "void vertex() {\n\tv_p = VERTEX;\n"
	if variant == "billboard":
		code += """	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
"""
	elif fns.has("distort"):
		code += "\tvec2 s_uv = UV * uv_scale; vec3 s_p = VERTEX; float s_r = clamp(length(VERTEX), 0.0, 4.0); float s_a = atan(VERTEX.y, VERTEX.x); float s_fres = 0.0;\n"
		code += "\tVERTEX += NORMAL * clamp(u_distort(%s), -1.0, 1.0) * distort_amount;\n" % call_args
	code += "}\n"
	# fragment
	code += "void fragment() {\n\tfloat nv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);\n\tvec3 s_p = v_p;\n"
	match variant:
		"billboard":
			code += "\tvec2 q = UV * 2.0 - 1.0; float s_r = length(q); float s_a = atan(q.y, q.x); vec2 s_uv = UV * uv_scale;\n"
			code += "\ts_p = vec3(q, 0.0); float s_fres = smoothstep(0.4, 1.0, s_r); float mask = smoothstep(1.0, 0.75, s_r);\n"
		"disc":
			code += "\tvec2 q = UV * 2.0 - 1.0; float s_r = length(q); float s_a = atan(q.y, q.x); vec2 s_uv = UV * uv_scale;\n"
			code += "\tfloat s_fres = pow(clamp(s_r, 0.0, 1.0), 3.0); float mask = smoothstep(1.0, 0.9, s_r);\n"
		"wall":
			code += "\tvec2 q = UV * 2.0 - 1.0; float s_r = length(q) * 0.7071; float s_a = atan(q.y, q.x); vec2 s_uv = UV * uv_scale;\n"
			code += "\tfloat s_fres = pow(1.0 - nv, 2.0); float mask = 1.0;\n"
		"beam":
			# soft silhouette: a column of light, not a hard-edged tube
			code += "\tfloat s_r = sqrt(max(0.0, 1.0 - nv * nv)); float s_a = UV.x * 6.2831853 - 3.14159265; vec2 s_uv = UV * uv_scale;\n"
			code += "\tfloat s_fres = pow(1.0 - nv, 2.0); float mask = smoothstep(0.0, 0.75, nv);\n"
		_:
			code += "\tfloat s_r = sqrt(max(0.0, 1.0 - nv * nv)); float s_a = atan(NORMAL.y, NORMAL.x); vec2 s_uv = UV * uv_scale;\n"
			code += "\tfloat s_fres = pow(1.0 - nv, 2.0); float mask = 1.0;\n"
	code += "\tvec3 col = max(u_color(%s), vec3(0.0));\n" % call_args
	code += "\tfloat al = %s;\n" % ("clamp(u_alpha(%s), 0.0, 1.0) * mask * fade" % call_args if fns.has("alpha") else "mask * fade")
	code += "\tfloat gl = %s * energy;\n" % ("clamp(u_glow(%s), 0.0, 16.0)" % call_args if fns.has("glow") else "1.0")
	if variant == "beam" and not lit:
		# a white-hot thread inside a coloured shaft: the rim takes the second palette colour and the glow is
		# capped there, so a pale palette does not turn into a flat blown-out tube
		code += "\tfloat core = pow(nv, 4.0);\n\tcol = mix(mix(c2.rgb, col, 0.25), col, core);\n"
		code += "\tgl = min(gl, 3.0) * (0.22 + 0.78 * core);\n\tal *= 0.35 + 0.65 * nv;\n"
	if lit:
		code += "\tALBEDO = clamp(col, vec3(0.0), vec3(1.0));\n\tEMISSION = col * gl * 0.5;\n\tROUGHNESS = 0.45;\n"
		if fns.has("alpha") or variant != "sphere":
			code += "\tALPHA = al;\n"
	else:
		code += "\tALBEDO = col * gl * al;\n"
	code += "}\n"
	return code


# ---------------------------------------------------------------- compile + cache
static func _warn(key: String, msg: String) -> void:
	if _warned.size() > 64 or _warned.has(key):
		return
	_warned[key] = true
	push_warning("SpellShader: " + msg)


## Builds (or returns the cached) Shader for a surface and variant. null = invalid (use the normal look).
static func compile(surface, variant := "sphere") -> Shader:
	if not (surface is Dictionary) or surface.is_empty():
		return null
	var lit := variant.ends_with("_lit")
	var base := variant.trim_suffix("_lit")
	if not base in VARIANTS:
		base = "sphere"
	var fns := {}
	var total := 0
	for slot in SLOTS:
		var src = surface.get(slot, null)
		if src == null:
			continue
		if src is float or src is int:
			src = str(clampf(float(src), -MAX_NUM, MAX_NUM))
		var tr := translate(src, slot)
		if tr.has("error"):
			_warn(str(src).md5_text(), "invalid %s formula (%s), using the normal look" % [slot, tr.error])
			return null
		total += int(tr.nodes)
		fns[slot] = tr.code
	if fns.is_empty() or total > MAX_NODES * 2:
		return null
	if not fns.has("color"):
		fns.color = "s_c1"
	var code := _template(base, lit, fns)
	var key := (base + ("L" if lit else "")) + code.md5_text()
	if _shaders.has(key):
		return _shaders[key]
	var sh := Shader.new()
	sh.code = code
	if not _compiled_ok(sh):
		_warn(key, "shader for a surface formula failed to compile, using the normal look")
		sh = null
	_shaders[key] = sh
	return sh


## The final safety net: a shader that the renderer rejected has no uniforms.
static func _compiled_ok(sh: Shader) -> bool:
	if not _checked_renderer:
		_checked_renderer = true
		var probe := Shader.new()
		probe.code = "shader_type spatial;\nuniform float probe_u = 1.0;\nvoid fragment() { ALBEDO = vec3(probe_u); }\n"
		_can_check = probe.get_shader_uniform_list().size() > 0
	if not _can_check:
		return true
	return sh.get_shader_uniform_list().size() > 0


static func _col(v, def: Color) -> Color:
	if v is Color:
		return v
	if v is String and v.begins_with("#") and (v.length() == 7 or v.length() == 4) and v.substr(1).is_valid_hex_number():
		return Color.html(v)
	return def


## A material for the surface, or null (then use the element's normal look). Materials are cached and
## shared: pass unique = true when you animate "fade"/"energy" per node.
static func material_for(surface, palette: Array, variant := "sphere", seed := 0, unique := false) -> ShaderMaterial:
	var sh := compile(surface, variant)
	if sh == null:
		return null
	var c1 := _col(palette[0] if palette.size() > 0 else null, Color(1, 0.5, 0.2))
	var c2 := _col(palette[1] if palette.size() > 1 else null, c1.lightened(0.4))
	var c3 := _col(palette[2] if palette.size() > 2 else null, c1.lerp(Color.WHITE, 0.6))
	var key := "%d|%s|%s|%s|%d" % [sh.get_instance_id(), c1.to_html(), c2.to_html(), c3.to_html(), seed]
	if not unique and _mats.has(key):
		return _mats[key]
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("c1", c1)
	m.set_shader_parameter("c2", c2)
	m.set_shader_parameter("c3", c3)
	m.set_shader_parameter("seed", float(seed % 1000) / 1000.0)
	if not unique:
		if _mats.size() > 512:
			_mats.clear()
		_mats[key] = m
	return m


static func clear_cache() -> void:
	_shaders.clear()
	_mats.clear()
