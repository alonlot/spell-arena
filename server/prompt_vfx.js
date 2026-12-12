// Prompt text for the custom-look fields (vfx.layers, vfx.surface, vfx.form, sound).
// It is sent with every forge, so keep it short. server/prompt.js includes VFX_EXT_DOCS in the
// system prompt and VFX_EXT_EXAMPLE as one of the examples.

export const VFX_EXT_DOCS = `CUSTOM LOOK: you are also the VFX artist; make every spell look hand made
Palette: c1 c2 = "colors", c3 = vfx.accent. These go inside "vfx" (any effect may also have its own "vfx" with them):
"layers": up to 8 particle emitters {phase "cast"|"flight"(follows projectile/beam)|"impact"|"linger"(zone/wall/rain area),
 kind spark|ember|flame|smoke|mist|petal|leaf|feather|shard|crystal|rune|ash|bubble|droplet|ring|star|snowflake|arc|dust|mote,
 motion burst|spiral|orbit|rise|fall|swirl|trail|swarm|fountain|implode|vortex|wave, count 1-200 (one burst) OR rate 1-300 (per s),
 life 0.1-4, speed 0-30, spread 0-1 (cone), radius 0-8, size [start,end] m, colors 1-3 over life ("c1"|"c2"|"c3"|"#hex"),
 alpha 0-1, fade linear|late|in_out|flicker|pulse, gravity -20..20, drag 0-10, turbulence 0-5, spin -20..20, glow 0-8,
 blend add|alpha (alpha = lit smoke/leaves), light {energy 0-8, range 1-20} (sparingly)}
"surface": shader formulas for cores, beams, auras, zones, walls {color (vec3), alpha, glow, distort (vertex wobble)}.
 Vars uv(vec2) p(vec3 local) t r(0 center..1 rim) a(angle) fres(rim) seed pi c1 c2 c3. Funcs sin cos tan abs sign fract floor
 ceil min max mix clamp smoothstep step pow sqrt exp length dot normalize vec2 vec3 noise fbm voronoi ridged cracks (all ->0..1)
 swirl(v2,k) polar(v2) rot(v2,ang) stripes(x,n) rings(r,n) pulse(t,hz) hue(x). Only numbers, + - * / ( ) , .xyz; max 300 chars.
"form": up to 8 parts that build the projectile (-z is forward, size 1 = projectile size) {prim sphere|spike|ring|blade|horn|
 wing|cube|torus|crystal|tail|skull|eye|crown|rune, pos [x,y,z], rot [x,y,z] deg, scale, color, material core(glows, uses surface)
 |solid|glass|metal|stone, spin turns/s, pulse 0-1}.
Spell "sound": {"cast","impact","flight"(loop)}: short sound-designer prompts (concrete sources, no music).
`;

export const VFX_EXT_EXAMPLE = `Incantation: "a burning skull that screams across the field"
{"name":"Cinder Wraith","flavor":"It remembers how it died.","element":"fire","colors":["#ff5a10","#ffc040"],"vfx":{"intensity":1.3,"trail":"none","accent":"#401004","surface":{"color":"mix(c3, mix(c1, c2, fbm(p * 3.0 - vec3(0, t * 2.0, 0))), smoothstep(0.2, 0.6, fbm(p * 5.0 + t)))","glow":"1.5 + 2.0 * fres + pulse(t, 5.0)"},"form":[{"prim":"skull","scale":0.55,"material":"stone","color":"#2a1c16"},{"prim":"crown","pos":[0,0.32,0],"scale":0.5,"material":"core","color":"c2","spin":0.4},{"prim":"sphere","scale":0.9,"material":"core","color":"c1"}],"layers":[{"phase":"cast","kind":"ember","motion":"implode","count":40,"life":0.5,"radius":1.2,"size":[0.08,0.02],"colors":["c2","c1"],"glow":3},{"phase":"flight","kind":"flame","motion":"trail","rate":70,"life":0.45,"speed":0.6,"size":[0.55,0.1],"colors":["c2","c1","c3"],"turbulence":1},{"phase":"flight","kind":"smoke","motion":"trail","rate":18,"life":1.3,"size":[0.3,1],"colors":["#2a2220"],"blend":"alpha","alpha":0.5,"gravity":-1},{"phase":"impact","kind":"spark","motion":"burst","count":90,"life":0.7,"speed":14,"spread":1,"gravity":9,"size":[0.12,0.02],"colors":["#fff0c0","c1"],"glow":4,"light":{"energy":5,"range":10}},{"phase":"impact","kind":"ash","motion":"rise","count":40,"life":2.5,"radius":2,"speed":1,"turbulence":1.5,"size":[0.06,0.03],"colors":["#3a3030"],"blend":"alpha"}]},"sound":{"cast":"deep ghostly inhale with crackling embers","flight":"roaring fire whoosh with a low wailing moan","impact":"heavy fiery explosion with cracking bone and hissing embers"},"manaCost":30,"cooldown":1.5,"effects":[{"type":"projectile","speed":28,"size":0.6,"damage":16,"shape":"skull","status":{"type":"burn","duration":2,"strength":0.5},"onHit":[{"type":"explosion","radius":4,"damage":14,"knockback":10}]}]}`;
