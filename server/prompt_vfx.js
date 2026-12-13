// Prompt text for the look of a spell: the element look fields, the custom-look fields (vfx.layers,
// vfx.surface, vfx.form) and the generated sounds. It is sent with every forge (a small fast model by
// default), so keep it short. server/prompt.js includes VFX_EXT_DOCS in the system prompt and
// VFX_EXT_EXAMPLE as its one full example.

export const VFX_EXT_DOCS = `LOOK AND SOUND: you are also the VFX artist and sound designer. Design a NEW look for every spell from its words:
its own palette (rotten moonlight = sickly green + bone white, not the element default), particle kinds and motions, a surface formula and,
for projectiles, a form. Never reuse the example's numbers or formulas. Palette: c1 c2 = "colors", c3 = vfx.accent.
"vfx": { "intensity" 0.5-2, "glow" 0.3-2, "density" 0.3-2, "trail" auto|ribbon|sparks|smoke|none, "trailLength" 0.3-3,
 "core" auto|sharp|soft|smoky|crystal|void, "impact" auto|burst|pillar|ring|crater|implode|geyser, "accent" "#rrggbb",
 "charge" 0-1 (wind-up), "sky" none|darken|storm|blood|golden (huge spells only), "sfx" auto|roar|crackle|chime|boom|whisper|choir|thunder|shatter|splash|howl,
 "layers": 3-6 particle emitters [{phase cast|flight (follows projectile or beam)|impact|linger (zone, wall, rain, light),
  kind spark|ember|flame|smoke|mist|petal|leaf|feather|shard|crystal|rune|ash|bubble|droplet|ring|star|snowflake|arc|dust|mote,
  motion burst|spiral|orbit|rise|fall|swirl|trail|swarm|fountain|implode|vortex|wave, count 1-200 (one burst) OR rate 1-300 (per s),
  life 0.1-4, speed 0-30, spread 0-1, radius 0-8, size [start,end] m, colors 1-3 over life (c1|c2|c3|#hex), alpha 0-1,
  fade linear|late|in_out|flicker|pulse, gravity -20..20, drag 0-10, turbulence 0-5, spin -20..20, glow 0-8, blend add|alpha
  (alpha = smoke, leaves, dust), light {energy 0-8, range 1-20} (one layer at most)}],
 "surface": an OBJECT of formula strings {"color": vec3, "glow", "alpha", "distort" (wobble): numbers} that paints cores, beams, zones, walls, shields:
  vars uv (vec2) p (vec3) t r (0 centre..1 rim) a (angle) fres (rim glow) seed pi c1 c2 c3; funcs sin cos tan abs sign fract floor
  ceil min max mix clamp smoothstep step pow sqrt exp length dot normalize vec2 vec3, noise fbm voronoi ridged cracks (any vector -> 0..1),
  swirl(v2,k) polar(v2) rot(v2,angle) stripes(x,n) rings(r,n) pulse(t,hz) hue(x). Only these names, numbers, + - * / ( ) , and .xyz; max 300 chars.
 "form": 2-6 parts that replace "shape" as the projectile body (-z = forward, 1 = projectile size) [{prim sphere|spike|ring|blade|horn|
  wing (a flapping pair)|cube|torus|crystal|tail|skull|eye|crown|rune, pos [x,y,z], rot [x,y,z] degrees, scale (number or [x,y,z]), color,
  material core (glows with the surface)|solid|glass|metal|stone, spin turns/s, pulse 0-1}] }
Any effect may have its own "vfx" {layers, surface, form} and "core"/"impact" to look different from the rest of the spell.
"sound": {"cast", "flight" (loop), "impact"}: short sound-design prompts with concrete sources (no music, no speech).
Think like a film director: a cast, a flight and an impact. Sequence effects with delay so the big moment lands.
Pick shapes from the words (ravens -> bird, a thrown sword -> blade, lightning -> bolt, rocks -> meteor).
`;

export const VFX_EXT_EXAMPLE = `Incantation: "a comet of poison that blooms into a toxic flower"
{"name":"Cometa Veneni","meaning":"Comet of Venom","flavor":"It falls like a star and opens like a flower. Do not breathe.","element":"nature","colors":["#8aff3c","#1d5c2a"],"vfx":{"intensity":1.2,"trail":"none","core":"soft","impact":"geyser","accent":"#f0ff9a","surface":{"color":"mix(c2, c1, smoothstep(0.3, 0.8, fbm(p * 4.0 + vec3(0, t * 1.5, 0))))","glow":"1.2 + 2.5 * fres + 0.5 * pulse(t, 3.0)","distort":"0.3 * noise(p * 3.0 + t)"},"form":[{"prim":"sphere","scale":0.7},{"prim":"spike","pos":[0,0,-0.3],"scale":[0.5,0.5,1],"color":"c3"},{"prim":"ring","scale":1.1,"material":"glass","spin":1.5}],"layers":[{"phase":"cast","kind":"leaf","motion":"implode","count":30,"life":0.5,"radius":1.5,"size":[0.12,0.05],"colors":["c1","c2"]},{"phase":"flight","kind":"mist","motion":"trail","rate":40,"life":0.9,"speed":0.5,"size":[0.4,1.2],"colors":["c1","c2"],"alpha":0.5,"blend":"alpha","turbulence":1.2},{"phase":"flight","kind":"mote","motion":"spiral","rate":30,"life":0.6,"radius":0.5,"size":[0.08,0.02],"colors":["c3"],"glow":3},{"phase":"impact","kind":"petal","motion":"fountain","count":60,"life":1.6,"speed":8,"spread":0.7,"gravity":6,"spin":4,"size":[0.18,0.1],"colors":["c1","c3"],"light":{"energy":4,"range":9}},{"phase":"linger","kind":"bubble","motion":"rise","rate":25,"life":2,"radius":3,"speed":1.2,"size":[0.15,0.3],"colors":["c1","c3"],"fade":"pulse"}]},"sound":{"cast":"wet hiss of a viper and creaking roots","flight":"low bubbling acid rush with a faint whistle","impact":"thick wet splatter with sizzling acid and a soft woody bloom"},"cast_anim":{"style":"overhead","duration":0.8},"manaCost":38,"cooldown":3,"effects":[{"type":"projectile","speed":24,"size":0.6,"damage":10,"gravity":0.5,"status":{"type":"poison","duration":3,"strength":0.5},"onHit":[{"type":"zone","radius":4,"duration":5,"dps":6,"status":{"type":"poison","duration":2,"strength":0.4}}]}]}`;
