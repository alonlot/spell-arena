"""Generate the game's custom sound effects with the ElevenLabs Sound Effects API and turn
them into game-ready .ogg files in assets/sfx/<category>_g<n>.ogg.

  python3 tools/gen_sfx.py gen [names...]      generate missing raw takes (costs credits)
  python3 tools/gen_sfx.py gen --force NAME     generate NAME again (replaces its raw takes)
  python3 tools/gen_sfx.py process              cut, loop, normalize and encode every raw take
  python3 tools/gen_sfx.py check                measure the encoded files (length, peak, loudness, loop seam)

Raw takes (mp3 from the API) go to assets/src/sfx_gen/ (not in git). The API key is not in this
file: requests go through an HTTPS proxy that adds it. Outside that setup put the key in the
ELEVENLABS_API_KEY environment variable. Needs ffmpeg and numpy.

Every entry: name -> (takes, seconds, prompt influence, kind, prompt)
kind: 'one'  mono one-shot (3D)          'loop' mono seamless loop (3D)
      'ui'   stereo one-shot (2D)        'amb'  stereo seamless ambience loop (2D)
      'slice:N' mono, cut the take into up to N single sounds (footsteps, grunts, pages)
The category is the name without the variant letter; LUFS targets are per category group.
"""
import glob, json, os, re, subprocess, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ASSETS = os.path.join(HERE, '..', 'assets')
RAW = os.path.join(ASSETS, 'src', 'sfx_gen')
OUT = os.path.join(ASSETS, 'sfx')
SR = 44100
API = 'https://api.elevenlabs.io/v1/sound-generation?output_format=mp3_44100_128'

FX = ' Cinematic fantasy game sound effect, clean, no music, no voice.'
DRY = ' Close, dry, no music.'

# ---------------------------------------------------------------- prompt list
E = {}


def add(name, takes, dur, infl, kind, text):
    E[name] = (takes, dur, infl, kind, text)


CASTS = {
    'fire': 'Fire spell cast: a short breath of flame gathering in a hand with crackling sparks, then a powerful roaring burst of fire thrown forward, embers hissing out.',
    'ice': 'Ice spell cast: frosty shimmer and crackling ice crystals forming quickly, then a sharp cold whoosh release with glassy tinkling tail.',
    'lightning': 'Lightning spell cast: buzzing electric static charging up fast, then a loud sharp electric crack and zap discharge, sizzle tail.',
    'arcane': 'Arcane magic spell cast: shimmering mystical energy swelling up in pitch, then a bright resonant magical burst whoosh with a sparkling ringing tail.',
    'nature': 'Druid nature spell cast: leaves rustling and wood creaking as roots grow, earthy gust, then a soft organic whoosh release with rustling leaves.',
    'shadow': 'Dark shadow magic spell cast: low ominous breathy hiss gathering, then a deep sinister swoosh release with a ghostly reversed tail.',
    'holy': 'Holy light spell cast: warm radiant shimmer swelling with a soft wordless angelic pad, then a bright clear bell chime burst of light.',
    'water': 'Water magic spell cast: water swirling and bubbling as it gathers, then a forceful liquid whoosh and splash thrown forward.',
    'earth': 'Earth magic spell cast: deep rumble and grinding rocks gathering, small stones cracking, then a heavy stone thrust whoosh with gravel tail.',
    'wind': 'Wind magic spell cast: air swirling and howling as it gathers, then a fast powerful gust whoosh released forward with an airy tail.',
    'void': 'Void magic spell cast: deep warping sub bass hum and reversed suction pulling in, then an unsettling dark implosion pulse released.',
    'blood': 'Blood magic spell cast: wet visceral squelch and a dark pulsing throb gathering, then a sharp wet slashing whoosh release.',
    'chaos': 'Chaotic unstable magic spell cast: sputtering distorted energy, fire crackle and electric fizz rising erratically, then a wild violent burst release.',
}
for el, t in CASTS.items():
    add('cast_' + el, 2, 1.8, 0.5, 'one', t + FX)

IMPACTS = {
    'fire': 'Small fireball impact on the ground: punchy fiery thump, burst of flame and crackling embers fading quickly.',
    'ice': 'Small ice shard spell impact: sharp crack of ice hitting stone, splintering crystals and tinkling shards.',
    'lightning': 'Small lightning bolt impact: sharp electric snap and zap hitting the ground with a short sizzle and crackle.',
    'arcane': 'Small arcane magic bolt impact: punchy magical thump with a bright shimmering zing and sparkle tail.',
    'nature': 'Small nature magic impact: thorny vines and wood smacking the ground, crunch of leaves and twigs.',
    'shadow': 'Small dark magic impact: muffled deep thump with a hissing dark whoosh and a breathy ghostly tail.',
    'holy': 'Small holy light impact: bright radiant hit with a clear bell-like ring and a warm shimmer.',
    'water': 'Small water spell impact: heavy water ball splashing on the ground, wet slap and spray.',
    'earth': 'Small rock spell impact: heavy stone thud on the ground, cracking rock and pebbles scattering.',
    'wind': 'Small wind spell impact: sharp gust of air hitting with a punchy whump and swirling dust.',
    'void': 'Small void magic impact: deep warped thump with a short reversed suck and distorted low tail.',
    'blood': 'Small blood magic impact: wet visceral splat with a dark low thud.',
}
for el, t in IMPACTS.items():
    add('imp_' + el, 2, 1.2, 0.5, 'one', t + FX)

add('boom', 3, 3.5, 0.45, 'one', 'Huge magical explosion: deep powerful boom with sub bass punch, rolling blast, then rocks and debris falling and scattering, long tail.' + FX)
BLASTS = {
    'fire': 'Massive fireball explosion: deep boom, roaring burst of flames, crackling fire and falling debris tail.',
    'ice': 'Huge ice explosion: heavy impact, massive ice crystals shattering and spraying, glassy shards raining down.',
    'lightning': 'Massive lightning strike: blinding electric crack and huge thunderclap boom, sizzling static tail.',
    'arcane': 'Powerful arcane magic explosion: deep resonant magical boom with a bright shimmering burst and swirling energy fading.',
    'nature': 'Nature magic explosion: heavy earthy thump, wood cracking and splintering, branches and leaves thrashing.',
    'shadow': 'Dark shadow magic explosion: deep ominous boom with a sucking reversed whoosh and dark ghostly wind tail.',
    'holy': 'Holy light explosion: powerful radiant burst with a deep warm boom and a bright bell shimmer tail.',
    'water': 'Huge water explosion: massive wave crashing down, big heavy splash, spray raining down.',
    'earth': 'Massive earth explosion: ground shaking deep boom, boulders bursting and crumbling, gravel and dirt raining down.',
    'wind': 'Violent wind blast: deep air burst thump, roaring gust and swirling debris.',
    'void': 'Void implosion: reality tearing deep sub bass boom, sucking implosion and a warped distorted tail.',
    'blood': 'Blood magic explosion: heavy wet visceral burst, gory splash and splatter, dark thump.',
}
for el, t in BLASTS.items():
    add('blast_' + el, 1, 3.0, 0.45, 'one', t + FX)

FLY = {
    'fire': 'steady roaring fireball flying past, constant fire whoosh and crackling flames',
    'ice': 'steady icy magic projectile flying, cold airy whoosh with constant glassy shimmer',
    'lightning': 'steady buzzing ball of electricity, constant crackling sizzle and electric hum',
    'arcane': 'steady magical energy orb, constant shimmering hum with a soft airy whoosh',
    'dark': 'steady dark magic orb, constant low ominous whooshing hum with breathy hiss',
    'water': 'steady swirling water orb, constant sloshing and bubbling whoosh',
    'earth': 'steady heavy boulder flying through the air, constant low rumbling whoosh',
    'wind': 'steady small whirlwind, constant swirling airy gusts',
    'holy': 'steady orb of holy light, constant warm shimmering hum with soft bright tones',
}
for k, t in FLY.items():
    add('fly_' + k, 1, 5.0, 0.4, 'loop', 'Continuous seamless loop: ' + t + '. No start, no end, even level.' + DRY)
# the first takes of these were a fly-by and a pulsing whoosh; ask harder for a steady sound
add('fly_ice', 1, 5.0, 0.6, 'loop', 'Seamless loop of a sustained icy wind with a constant glassy crystalline shimmer, perfectly steady and even for the whole duration, no fly-by, no fade in or out.' + DRY)
add('fly_fire', 1, 5.0, 0.6, 'loop', 'Seamless loop of a sustained roaring torch flame in the wind, constant fire rumble and crackle, perfectly steady and even for the whole duration, no fly-by, no pulsing, no fade.' + DRY)

add('chain', 2, 1.4, 0.5, 'one', 'Chain lightning: rapid series of sharp electric arcs jumping between targets, crackling zaps and snaps.' + FX)
add('beam_fire', 1, 5.0, 0.4, 'loop', 'Continuous seamless loop: steady powerful flamethrower jet of fire, roaring and hissing, even level.' + DRY)
add('beam_energy', 1, 5.0, 0.4, 'loop', 'Continuous seamless loop: steady magical energy beam, intense humming with shimmering tones and buzzing, even level.' + DRY)
add('beam_lightning', 1, 5.0, 0.4, 'loop', 'Continuous seamless loop: steady stream of lightning, intense electric crackling and buzzing, even level.' + DRY)
add('shield_up', 2, 1.5, 0.5, 'one', 'Magic shield activating: rising energy whoosh into a resonant glassy force field hum that settles.' + FX)
add('shield_hit', 1, 0.9, 0.5, 'one', 'Attack hitting a magical force field: punchy resonant energy thump with a glassy ringing shimmer.' + FX)
add('heal', 2, 2.0, 0.45, 'one', 'Healing spell: warm soft shimmering chimes rising gently, sparkling light and a soothing airy glow.' + FX)
add('blink', 1, 1.0, 0.5, 'one', 'Teleport blink: quick reversed whoosh sucking in, then a sharp magical pop and airy sparkle.' + FX)
add('wall_stone', 1, 2.0, 0.5, 'one', 'Stone wall rising from the ground: heavy rumbling grind of rock bursting up, dirt and gravel falling.' + FX)
add('wall_ice', 1, 2.0, 0.5, 'one', 'Ice wall forming fast: crackling and creaking ice crystals growing upward, cold shimmer, ends with a solid crack.' + FX)
add('wall_energy', 1, 2.0, 0.5, 'one', 'Magical energy barrier rising: deep humming energy swelling up with a buzzing shimmer, settles to a steady hum.' + FX)
add('summon', 2, 2.0, 0.45, 'one', 'Summoning a creature: magical portal swirl rising, deep whoosh and a burst of energy as something appears.' + FX)
add('rain_fire', 1, 4.0, 0.4, 'one', 'Rain of fire: many small fireballs whistling down and hitting the ground one after another, fiery thumps and crackling.' + FX)
add('rain_ice', 1, 4.0, 0.4, 'one', 'Hail of ice shards: many ice crystals falling and smashing on the ground one after another, sharp cracks and tinkling.' + FX)
add('thunder', 2, 5.0, 0.4, 'one', 'Thunder from a storm sky: a sharp crack then a long deep rolling rumble of thunder echoing across a valley.' + DRY)
add('shatter', 2, 1.6, 0.5, 'one', 'Frozen body shattering: a big block of ice cracking and breaking into many pieces, glassy shards scattering on stone.' + FX)
add('freeze', 1, 1.2, 0.5, 'one', 'Someone freezing solid: quick crackling ice forming over a body, creaking frost and a cold crystalline finish.' + FX)
add('charge', 2, 1.4, 0.5, 'one', 'Wizard charging a spell: soft magical energy gathering and rising in pitch with a shimmering hum, no release.' + FX)

# combat
add('swing', 3, 0.6, 0.6, 'one', 'Single fast sword swing whoosh through the air, sharp blade swish.' + DRY)
add('hit_armor', 3, 0.8, 0.6, 'one', 'Sword striking plate armor: heavy metallic clang and ring of steel on steel.' + DRY)
add('hit_flesh', 2, 0.6, 0.6, 'one', 'Sword hitting a body: heavy fleshy thud with a cloth and leather impact, short.' + DRY)
add('hit_wood', 2, 0.7, 0.6, 'one', 'Axe or sword chopping into a wooden shield: solid wood thunk with a splintering crack.' + DRY)
add('bow', 2, 0.8, 0.6, 'one', 'Longbow shot: bowstring release twang and an arrow whooshing away.' + DRY)
add('bow_draw', 1, 0.8, 0.6, 'one', 'Drawing a wooden longbow: creaking wood and a tensing bowstring stretch.' + DRY)
add('step_stone', 1, 5.0, 0.6, 'slice:8', 'Footsteps of a person in leather boots walking on stone cobblestones, about eight clear separate steps at a steady pace.' + DRY)
add('step_grass', 1, 5.0, 0.6, 'slice:8', 'Footsteps of a person in leather boots walking on grass and soft dirt, about eight clear separate steps at a steady pace.' + DRY)
add('step_wood', 1, 5.0, 0.6, 'slice:8', 'Footsteps of a person in leather boots walking on old wooden planks, about eight clear separate steps at a steady pace.' + DRY)
add('step_armor', 1, 5.0, 0.6, 'slice:8', 'Footsteps of a knight in plate armor walking, heavy boots with clinking chainmail and armor plates, about eight separate steps.' + DRY)
add('bodyfall', 2, 1.4, 0.5, 'one', 'Armored knight body falling to the ground: heavy thud with clattering plate armor and chainmail.' + DRY)

# voices (wordless)
add('grunt', 2, 6.0, 0.5, 'slice:6', 'Medieval soldier battle effort grunts: several short aggressive male grunts and shouts while swinging a sword, no words, separated by pauses.' + DRY)
add('pain', 1, 6.0, 0.5, 'slice:6', 'Male warrior getting hit: several short pained grunts and groans, no words, separated by pauses.' + DRY)
add('death', 2, 2.0, 0.5, 'one', 'Male medieval knight death cry: a short agonized scream fading into a dying groan, no words.' + DRY)
add('chant', 2, 4.0, 0.35, 'one', 'Wizard murmuring a rapid magical incantation in an invented ancient language, deep male voice, rhythmic arcane syllables, no real words.' + DRY)
add('whisper', 2, 2.0, 0.4, 'one', 'Sinister evil sorcerer whispering a spell, breathy hissing whisper of unintelligible arcane syllables, no real words, ends with a sharp exhale.' + DRY)

# ui (stereo)
add('page', 1, 4.0, 0.6, 'slice:5', 'Turning pages of an old thick parchment spell book, several separate page turns with short pauses.' + DRY)
add('forged', 1, 2.5, 0.45, 'ui', 'Magical spell forged: a bright shimmering magical sting with a rising sparkle and a warm resonant chord, fantasy reward sound.')
add('horn', 1, 3.0, 0.5, 'ui', 'Medieval war horn blowing a single long deep call across a valley before battle, slight echo.')
add('fanfare', 1, 3.0, 0.45, 'ui', 'Short medieval victory fanfare on brass trumpets, triumphant, three seconds.')
add('pickup', 1, 0.8, 0.6, 'one', 'Picking up a metal sword from the ground: steel scraping and a short metallic ring.' + DRY)
add('enchant', 1, 2.0, 0.5, 'one', 'Enchanting a weapon with magic: rising shimmering magical hum and a bright metallic ring as the blade glows.' + FX)
add('heartbeat', 1, 4.0, 0.5, 'ui', 'Slow heavy human heartbeat, deep low thumps, steady rhythm, nothing else.' + DRY)
add('fizzle', 1, 0.9, 0.5, 'one', 'Failed magic spell fizzle: weak sputtering sparks and a dying puff of smoke.' + FX)

# ambience (stereo loops, 22 s is the API maximum)
AMB = {
    'amb_wind': 'Wind blowing through an open mountain valley, soft gusts rising and falling, grass rustling, no birds, no music.',
    'amb_forest': 'Forest daytime ambience, various songbirds chirping in the trees, leaves rustling gently, no music.',
    'amb_river': 'Gentle river stream flowing over rocks, calm steady water babbling, no birds, no music.',
    'amb_torch': 'Several torches and a brazier burning on stone castle walls, soft steady fire crackling, quiet, no music.',
    'amb_battle': 'Distant medieval battle far away across a valley, faint clashing swords, distant shouting crowd and war drums, muffled, no music.',
}
for k, t in AMB.items():
    add(k, 1, 22.0, 0.3, 'amb', t)

# dungeons (dungeon.gd, audio.gd): ambience per theme, drips, distant growls, traps, chests, portal
DUNGEON_AMB = {
    'amb_cave': 'Deep cave ambience: low hollow wind moaning softly through long rock tunnels, slow water drips echoing in a huge cavern, a faint distant rumble, no music.',
    'amb_crypt': 'Ancient underground crypt ambience: deep low droning air in stone halls, faint distant ghostly moaning wind, an occasional soft stone creak and slow echoing drips, no music, no words.',
    'amb_flood': 'Flooded underground stone ruins ambience: water lapping softly against old walls, steady trickling and dripping echoing in a large stone hall, no music.',
}
for k, t in DUNGEON_AMB.items():
    add(k, 1, 22.0, 0.3, 'amb', t)
add('drip', 1, 6.0, 0.6, 'slice:6', 'Single water drops falling into a small puddle in a quiet echoing stone cave, about six clear separate drips with pauses between them.')
add('growl', 1, 3.0, 0.5, 'one', 'A monster growling far away down dark dungeon corridors: deep guttural snarl, distant and muffled, long echoing cave reverb tail. No music.')
add('stone_grind', 1, 2.5, 0.5, 'one', 'Heavy stone coffin lid scraping and sliding open: deep stone grinding scrape then a dull thud.' + DRY)
add('spikes', 1, 1.2, 0.6, 'one', 'Spike trap springing up from a stone floor: a sharp metallic shing of many iron spikes shooting up at once with a mechanical clack.' + DRY)
add('firejet', 1, 2.2, 0.5, 'one', 'Fire trap: a gas hiss ignites into a roaring jet of flame blasting out of a stone wall nozzle for a second, then cutting off.' + FX)
add('rockfall', 1, 3.0, 0.5, 'one', 'Rocks breaking loose from a cave ceiling: a sharp crack of stone, then a heavy crash of boulders and gravel hitting a stone floor.' + FX)
add('chest', 1, 2.0, 0.6, 'one', 'Old heavy wooden treasure chest opening: rusty iron hinges creaking as the wooden lid lifts, a soft clink of gold coins inside.' + DRY)
add('pendulum', 1, 1.6, 0.6, 'one', 'A huge pendulum blade trap swinging past: a heavy deep whoosh of a large steel blade cutting the air and a creak of its iron chain.' + DRY)
add('beam_portal', 1, 5.0, 0.4, 'loop', 'Continuous seamless loop: a magical portal humming, deep swirling energy hum with soft shimmering tones, even level.' + DRY)

# loudness targets (LUFS) by category prefix; first match wins
LUFS = [('drip', -26), ('growl', -24), ('amb_', -24), ('fly_', -20), ('beam_', -18), ('step_', -24), ('boom', -13), ('blast_', -13), ('thunder', -15),
        ('cast_', -16), ('imp_', -15), ('rain_', -16), ('grunt', -18), ('pain', -18), ('death', -17), ('chant', -20),
        ('whisper', -19), ('page', -20), ('heartbeat', -18), ('horn', -15), ('fanfare', -16), ('forged', -16),
        ('hit_', -15), ('swing', -17), ('bow', -17), ('bodyfall', -16), ('', -16)]
MAXLEN = [('heartbeat', 0.95), ('boom', 4.0), ('blast_', 3.5), ('thunder', 5.5), ('rain_', 4.5), ('chant', 4.5), ('', 3.0)]


def pick(table, name):
    for p, v in table:
        if name.startswith(p):
            return v


def cat_of(name):
    return name.rstrip('_')


# ---------------------------------------------------------------- generation
LEDGER = os.path.join(RAW, 'ledger.json')


def ledger():
    try:
        with open(LEDGER) as f:
            return json.load(f)
    except Exception:
        return {'calls': 0, 'log': []}


def generate_one(name, i, dur, infl, text):
    dst = os.path.join(RAW, '%s_%d.mp3' % (name, i))
    body = json.dumps({'text': text, 'duration_seconds': dur, 'prompt_influence': infl}).encode()
    key = os.environ.get('ELEVENLABS_API_KEY', 'proxy-injected')
    req = urllib.request.Request(API, data=body, method='POST',
                                 headers={'Content-Type': 'application/json', 'xi-api-key': key})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                data = r.read()
            with open(dst, 'wb') as f:
                f.write(data)
            return name, i, len(data), None
        except urllib.error.HTTPError as e:
            msg = e.read()[:300].decode('utf8', 'replace')
            if e.code in (429, 500, 502, 503) and attempt < 2:
                time.sleep(5 + attempt * 10)
                continue
            return name, i, 0, '%d %s' % (e.code, msg)
        except Exception as e:  # network
            if attempt < 2:
                time.sleep(5)
                continue
            return name, i, 0, str(e)


def cmd_gen(args):
    os.makedirs(RAW, exist_ok=True)
    force = '--force' in args
    names = [a for a in args if not a.startswith('--')]
    jobs = []
    for name, (takes, dur, infl, kind, text) in E.items():
        if names and name not in names:
            continue
        for i in range(1, takes + 1):
            p = os.path.join(RAW, '%s_%d.mp3' % (name, i))
            if os.path.exists(p) and not force:
                continue
            jobs.append((name, i, dur, infl, text))
    led = ledger()
    print('generating', len(jobs), 'takes (calls so far: %d)' % led['calls'])
    stop = False
    with ThreadPoolExecutor(3) as ex:
        for name, i, n, err in ex.map(lambda j: generate_one(*j), jobs):
            led['calls'] += 1
            led['log'].append([name, i, n, err])
            print('%-16s %d  %s' % (name, i, err or '%d bytes' % n), flush=True)
            if err and ('quota' in err or '401' in err[:3] or '402' in err[:3]):
                stop = True
    with open(LEDGER, 'w') as f:
        json.dump(led, f, indent=0)
    if stop:
        print('API refused (quota or plan); stopped')


# ---------------------------------------------------------------- processing
def decode(path, ch=2):
    r = subprocess.run(['ffmpeg', '-v', 'error', '-i', path, '-f', 'f32le', '-ac', str(ch), '-ar', str(SR), '-'], capture_output=True)
    x = np.frombuffer(r.stdout, dtype=np.float32).copy()
    return x.reshape(-1, 2) if ch == 2 else x


def env_db(x, win=0.01):
    m = np.abs(x) if x.ndim == 1 else np.abs(x).max(axis=1)
    n = max(1, int(SR * win))
    k = np.ones(n) / n
    e = np.sqrt(np.convolve(m * m, k, mode='same'))
    return 20 * np.log10(e + 1e-9)


def trim(x, start_db=-45, end_db=-55):
    e = env_db(x)
    pk = e.max()
    on = np.where(e > pk + start_db)[0]
    if len(on) == 0:
        return x
    a = max(0, on[0] - int(SR * 0.004))
    on2 = np.where(e > pk + end_db)[0]
    b = min(len(x), on2[-1] + int(SR * 0.02))
    return x[a:b]


def fades(x, fin=0.003, fout=0.08):
    x = x.copy()
    n = min(len(x) // 3, int(SR * fin))
    if n > 0:
        x[:n] *= np.linspace(0, 1, n)[:, None] if x.ndim == 2 else np.linspace(0, 1, n)
    n = min(len(x) // 2, int(SR * fout))
    if n > 0:
        r = np.linspace(1, 0, n) ** 2
        x[-n:] *= r[:, None] if x.ndim == 2 else r
    return x


def loudness(x):
    """Integrated loudness (EBU R128) via ffmpeg; short sounds are padded with silence (gated out)."""
    pad = np.zeros((int(SR * 0.6),) + x.shape[1:], dtype=np.float32)
    y = np.concatenate([x.astype(np.float32), pad])
    ch = 1 if y.ndim == 1 else y.shape[1]
    r = subprocess.run(['ffmpeg', '-hide_banner', '-nostats', '-f', 'f32le', '-ac', str(ch), '-ar', str(SR), '-i', '-',
                        '-af', 'ebur128=peak=true', '-f', 'null', '-'], input=y.tobytes(), capture_output=True)
    s = r.stderr.decode('utf8', 'replace')
    m = re.findall(r'I:\s+(-?[\d.]+) LUFS', s)
    return float(m[-1]) if m else -70.0


def limit(x, ceiling=0.85):
    """Peak limiter: instant attack (2 ms look-ahead window), 60 ms release."""
    a = np.abs(x) if x.ndim == 1 else np.abs(x).max(axis=1)
    g = np.minimum(1.0, ceiling / np.maximum(a, 1e-9))
    if g.min() >= 1.0:
        return x
    w = int(SR * 0.002)
    from numpy.lib.stride_tricks import sliding_window_view
    gp = np.concatenate([np.ones(w), g, np.ones(w)])
    gm = sliding_window_view(gp, 2 * w + 1).min(axis=1)
    rel = np.exp(-1.0 / (SR * 0.06))
    out = np.empty_like(gm)
    cur = 1.0
    for i in range(len(gm)):  # release smoothing
        cur = gm[i] if gm[i] < cur else gm[i] + (cur - gm[i]) * rel
        out[i] = cur
    return x * (out[:, None] if x.ndim == 2 else out)


def normalize(x, target):
    """Static gain to the loudness target, but never more than 4 dB of peak limiting, so short hits keep
    their punch (they end up a bit under the target; the game sets the final level per category)."""
    lu = loudness(x)
    gain = 10 ** ((target - lu) / 20.0) if lu > -60 else 1.0
    pk = float(np.abs(x).max()) + 1e-9
    gain = min(gain, 10 ** (36 / 20.0), 0.85 * 10 ** (4 / 20.0) / pk)
    return np.clip(limit(x * gain), -1, 1)


def steady_part(x, drop=9.0):
    """For loops: drop the start and the end where the level is far under the median (fade in/out)."""
    m = x if x.ndim == 1 else x.mean(axis=1)
    w = int(SR * 0.25)
    r = np.array([20 * np.log10(np.sqrt((m[i:i + w] ** 2).mean()) + 1e-9) for i in range(0, len(m) - w + 1, w)])
    ok = np.where(r > np.median(r) - drop)[0]
    if len(ok) == 0:
        return x
    return x[ok[0] * w:(ok[-1] + 1) * w]


def cut_gap(x, gap=0.3, rel=-45):
    """One-shots: stop at the first long silence after the sound started (drops a stray second event)."""
    e = env_db(x, 0.01)
    q = e < e.max() + rel
    n = int(SR * gap)
    started = False
    run = 0
    for i in range(0, len(q), 64):
        if not q[i]:
            started = True
            run = 0
        elif started:
            run += 64
            if run >= n:
                return x[:i - run + int(SR * 0.05)]
    return x


def make_loop(x, xf=0.5):
    """Drop the first and last bit (start/end effects), then crossfade the tail into the head."""
    cut = int(SR * 0.25)
    x = x[cut:len(x) - cut]
    n = int(SR * xf)
    t = np.linspace(0, np.pi / 2, n)
    fi, fo = np.sin(t), np.cos(t)
    if x.ndim == 2:
        fi, fo = fi[:, None], fo[:, None]
    head = x[:n] * fi + x[-n:] * fo
    return np.concatenate([head, x[n:-n]])


def slices(x, maxn, maxlen=1.0):
    e = env_db(x, 0.006)
    pk = e.max()
    thr = pk - 22
    quiet = pk - 34
    on = []
    armed = True
    low_run = 0
    for i in range(0, len(e), 64):
        v = e[i]
        if v < quiet:
            low_run += 64
        else:
            low_run = 0
        if not armed and low_run > SR * 0.05:
            armed = True
        if armed and v > thr:
            on.append(i)
            armed = False
            low_run = 0
    out = []
    for k, a in enumerate(on):
        b = on[k + 1] if k + 1 < len(on) else len(x)
        a0 = max(0, a - int(SR * 0.012))
        b0 = min(b - int(SR * 0.01), a + int(SR * maxlen))
        s = trim(x[a0:b0], -45, -50)
        if len(s) > SR * 0.06:
            out.append(s)
    out.sort(key=lambda s: -np.abs(s).max())
    return out[:maxn]


def write_ogg(x, dst, q=5):
    ch = 1 if x.ndim == 1 else x.shape[1]
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'f32le', '-ac', str(ch), '-ar', str(SR), '-i', '-', '-c:a', 'libvorbis',
                    '-q:a', str(q), dst], input=x.astype(np.float32).tobytes(), check=True)


def cmd_process(args):
    """process [names...]: with names, only those entries are (re)written and nothing else is removed."""
    os.makedirs(OUT, exist_ok=True)
    only = [a for a in args if not a.startswith('--')]
    for f in glob.glob(os.path.join(OUT, '*_g*.ogg')):
        if re.search(r'_g\d+\.ogg$', f) and (not only or re.sub(r'_g\d+\.ogg$', '', os.path.basename(f)) in [cat_of(n) for n in only]):
            os.remove(f)
    reject = set()
    rj = os.path.join(HERE, 'gen_sfx_reject.txt')
    if os.path.exists(rj):
        reject = {l.strip() for l in open(rj) if l.strip() and not l.startswith('#')}
    count = {}
    for name, (takes, dur, infl, kind, text) in E.items():
        if only and name not in only:
            continue
        cat = cat_of(name)
        target = pick(LUFS, cat)
        mx = pick(MAXLEN, cat)
        for i in range(1, takes + 1):
            src = os.path.join(RAW, '%s_%d.mp3' % (name, i))
            if not os.path.exists(src) or '%s_%d' % (name, i) in reject:
                continue
            x = decode(src)
            if len(x) < SR * 0.05:
                print('empty', src)
                continue
            pieces = []
            if kind in ('one', 'ui'):
                y = cut_gap(trim(x if kind == 'ui' else x.mean(axis=1)))
                y = y[:int(SR * mx)]
                pieces.append(fades(y, 0.003, 0.12 if len(y) > SR else 0.05))
            elif kind == 'loop':
                pieces.append(make_loop(steady_part(x.mean(axis=1)), 0.6))
            elif kind == 'amb':
                pieces.append(make_loop(steady_part(x, 12.0), 2.5))
            elif kind.startswith('slice'):
                n = int(kind.split(':')[1])
                mono = x.mean(axis=1)
                ml = 0.55 if cat.startswith('step') else 1.4
                for s in slices(mono, n, ml):
                    pieces.append(fades(cut_gap(s, 0.2), 0.002, 0.04))
            for y in pieces:
                y = normalize(y, target)
                k = count.get(cat, 0) + 1
                count[cat] = k
                write_ogg(y, os.path.join(OUT, '%s_g%d.ogg' % (cat, k)), 5 if kind in ('amb', 'ui') else 4)
    for c in sorted(count):
        print('%-16s %d' % (c, count[c]))
    print('wrote', sum(count.values()), 'files')


def cmd_check(args):
    files = sorted(glob.glob(os.path.join(OUT, '*_g*.ogg')))
    total = 0
    bad = 0
    print('%-24s %6s %7s %7s %6s %s' % ('file', 'sec', 'peak', 'LUFS', 'gap', 'notes'))
    for f in files:
        total += os.path.getsize(f)
        name = os.path.basename(f)
        cat = name[:name.rfind('_')]
        stereo = cat.startswith('amb_') or cat in ('forged', 'horn', 'fanfare', 'heartbeat')
        y = decode(f, 2 if stereo else 1)
        pk = 20 * np.log10(np.abs(y).max() + 1e-9)
        lu = loudness(y)
        e = env_db(y, 0.02)
        silent = e < e.max() - 50
        gap = 0
        run = 0
        for v in silent[::441]:
            run = run + 1 if v else 0
            gap = max(gap, run)
        gap = gap * 0.01
        notes = []
        clip = int((np.abs(y) > 0.995).sum())
        if clip:
            notes.append('clip %d' % clip)
        if gap > 0.6:
            notes.append('long silence')
        if lu < -40:
            notes.append('too quiet')
        if cat.startswith(('fly_', 'beam_', 'amb_')):
            m = y if y.ndim == 1 else y.mean(axis=1)
            d = np.abs(np.diff(m))
            jump = abs(float(m[-1]) - float(m[0])) / (np.percentile(d, 99) + 1e-9)
            w = int(SR * 0.1)
            seam = np.concatenate([m[-w:], m[:w]])
            rs = np.sqrt((seam ** 2).mean())
            rb = np.median([np.sqrt((m[i:i + w] ** 2).mean()) for i in range(0, len(m) - w, w)])
            notes.append('seam step %.2f of p99, seam/median rms %.2f' % (jump, rs / (rb + 1e-9)))
            if jump > 1.5 or not (0.5 < rs / (rb + 1e-9) < 2.0):
                notes.append('SEAM?')
        if notes and any(n in ('long silence', 'too quiet', 'SEAM?') or n.startswith('clip') for n in notes):
            bad += 1
        print('%-24s %6.2f %7.1f %7.1f %6.2f %s' % (name, len(y) / SR, pk, lu, gap, ', '.join(notes)))
    print('%d files, %.2f MB, %d flagged' % (len(files), total / 1e6, bad))


if __name__ == '__main__':
    a = sys.argv[1:]
    if not a:
        print(__doc__)
        n = sum(v[0] for v in E.values())
        print(len(E), 'entries,', n, 'takes')
    else:
        {'gen': cmd_gen, 'process': cmd_process, 'check': cmd_check}[a[0]](a[1:])
