"""Creature sounds (monsters of the dungeons and summons) with the ElevenLabs Sound Effects API,
processed like tools/gen_sfx.py into assets/sfx/<category>_g<n>.ogg. The audio bank picks every
category up by file name (GameAudio.sfx("<category>", pos)).

  python3 tools/gen_creature_sfx.py gen [names...]    generate missing raw takes (costs credits)
  python3 tools/gen_creature_sfx.py process           encode the raw takes (only this file's categories)

Raw takes go to assets/src/sfx_gen/creatures/ (not in git). Same entry format as gen_sfx.py:
name -> (takes, seconds, prompt influence, kind, prompt).
"""
import glob, json, os, re, sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_sfx as G  # noqa: E402  (shared decode/trim/normalize helpers)

RAW = os.path.join(G.ASSETS, 'src', 'sfx_gen', 'creatures')
OUT = G.OUT
DRY = ' Close, dry, no music, no voice.'
MON = ' Fantasy monster sound effect, clean, no music, no human voice.'

E = {}


def add(name, takes, dur, infl, kind, text):
    E[name] = (takes, dur, infl, kind, text)


add('bone_rattle', 2, 4.0, 0.55, 'slice:4', 'Dry bones rattling and clattering: an animated skeleton shaking, several short separate rattles of hollow bones knocking together.' + DRY)
add('bone_collapse', 1, 1.6, 0.5, 'one', 'A skeleton collapsing into a pile of bones on a stone floor: a cascade of dry bones clattering down and a skull rolling.' + DRY)
add('bone_rise', 1, 2.2, 0.45, 'one', 'Undead skeleton reassembling and rising: bones scraping and clicking together, dirt crumbling, a hollow magical whoosh.' + MON)
add('spider_hiss', 2, 1.4, 0.5, 'one', 'Giant spider hissing and chittering aggressively: wet clicking mandibles and a sharp hiss.' + MON)
add('spider_skitter', 1, 3.0, 0.55, 'slice:4', 'Many hard spider legs skittering fast on stone: short bursts of chitinous clicking taps.' + DRY)
add('web_shot', 1, 0.9, 0.5, 'one', 'A giant spider spitting a sticky web strand: a wet thwip and a stretchy gooey snap.' + MON)
add('acid_spit', 1, 1.0, 0.5, 'one', 'A monster spitting a glob of poison acid: a wet hocking spit and a sizzling splash.' + MON)
add('wolf_howl', 2, 3.0, 0.5, 'one', 'A single wild wolf howling at night, long eerie mournful howl, slight distance.' + ' No music.')
add('wolf_growl', 1, 4.0, 0.5, 'slice:3', 'Angry wolf snarls and growls: several short separate vicious snarls with bared teeth.' + DRY)
add('wolf_bite', 1, 3.0, 0.55, 'slice:4', 'A wolf snapping its jaws and biting: several short separate vicious snapping bites with teeth clacking.' + DRY)
add('golem_rumble', 2, 2.0, 0.5, 'one', 'A huge stone golem moving: deep grinding of heavy rocks rubbing together and a low earthy rumble.' + MON)
add('golem_slam', 1, 1.8, 0.5, 'one', 'A giant stone fist slamming the ground: massive heavy impact, ground shaking boom, rocks and gravel scattering.' + MON)
add('slime_squelch', 2, 3.0, 0.55, 'slice:4', 'A gelatinous slime monster moving: several short separate wet gooey squelches and slurps.' + DRY)
add('wraith_wail', 2, 2.5, 0.45, 'one', 'A ghostly wraith wailing: an eerie hollow ghostly moan rising into a chilling shriek with ethereal reverb.' + ' No music.')
add('bat_screech', 1, 3.0, 0.55, 'slice:4', 'Bats screeching: several short separate high pitched squeaky bat shrieks.' + DRY)
add('bat_flap', 1, 2.0, 0.5, 'loop', 'Leathery bat wings flapping fast and continuously, a small swarm of bats flying past.' + DRY)
add('treant_creak', 2, 2.4, 0.5, 'one', 'An ancient living tree creature moving: deep groaning creak of old wood bending and branches rustling with leaves.' + MON)
add('ghoul_snarl', 2, 3.0, 0.5, 'slice:3', 'A feral undead ghoul: several short separate raspy hissing snarls and guttural shrieks, inhuman, no words.' + DRY)
add('boss_roar', 2, 3.0, 0.45, 'one', 'An enormous ancient monster roaring: deep earth shaking roar with a rough rattling growl and long tail.' + MON)
add('lich_laugh', 1, 3.0, 0.45, 'one', 'An undead lich sorcerer laughing: a slow deep hollow menacing laugh with a ghostly echo, wordless.' + ' No music.')
add('queen_screech', 1, 2.0, 0.5, 'one', 'A gigantic spider queen screeching: a piercing chittering shriek mixed with a deep insectoid hiss.' + MON)

LUFS = [('wolf_howl', -17), ('boss_roar', -14), ('golem_slam', -13), ('queen_screech', -15), ('step', -24), ('bat_flap', -22),
        ('spider_skitter', -21), ('slime', -18), ('bone_rattle', -19), ('', -17)]
MAXLEN = [('wolf_howl', 3.2), ('boss_roar', 3.2), ('lich_laugh', 3.2), ('', 2.6)]


def cmd_gen(args):
    os.makedirs(RAW, exist_ok=True)
    G.RAW = RAW
    G.LEDGER = os.path.join(RAW, 'ledger.json')
    names = [a for a in args if not a.startswith('--')]
    jobs = []
    for name, (takes, dur, infl, kind, text) in E.items():
        if names and name not in names:
            continue
        for i in range(1, takes + 1):
            if not os.path.exists(os.path.join(RAW, '%s_%d.mp3' % (name, i))):
                jobs.append((name, i, dur, infl, text))
    led = G.ledger()
    print('generating', len(jobs), 'takes (calls so far: %d)' % led['calls'])
    with ThreadPoolExecutor(3) as ex:
        for name, i, n, err in ex.map(lambda j: G.generate_one(*j), jobs):
            led['calls'] += 1
            led['log'].append([name, i, n, err])
            print('%-16s %d  %s' % (name, i, err or '%d bytes' % n), flush=True)
    with open(G.LEDGER, 'w') as f:
        json.dump(led, f, indent=0)


def cmd_process(args):
    count = {}
    for name in E:
        for f in glob.glob(os.path.join(OUT, name + '_g*.ogg')):
            if re.search(r'_g\d+\.ogg$', f):
                os.remove(f)
    for name, (takes, dur, infl, kind, text) in E.items():
        target = G.pick(LUFS, name)
        mx = G.pick(MAXLEN, name)
        for i in range(1, takes + 1):
            src = os.path.join(RAW, '%s_%d.mp3' % (name, i))
            if not os.path.exists(src):
                continue
            x = G.decode(src)
            if len(x) < G.SR * 0.05:
                continue
            pieces = []
            mono = x.mean(axis=1)
            if kind == 'one':
                y = G.cut_gap(G.trim(mono))[:int(G.SR * mx)]
                pieces.append(G.fades(y, 0.003, 0.12 if len(y) > G.SR else 0.05))
            elif kind == 'loop':
                pieces.append(G.make_loop(G.steady_part(mono), 0.4))
            else:
                n = int(kind.split(':')[1])
                for s in G.slices(mono, n, 1.2):
                    pieces.append(G.fades(G.cut_gap(s, 0.2), 0.002, 0.04))
            for y in pieces:
                y = G.normalize(y, target)
                k = count.get(name, 0) + 1
                count[name] = k
                G.write_ogg(y, os.path.join(OUT, '%s_g%d.ogg' % (name, k)), 4)
    for c in sorted(count):
        print('%-16s %d' % (c, count[c]))


if __name__ == '__main__':
    a = sys.argv[1:]
    if not a:
        print(__doc__)
        print(len(E), 'entries,', sum(v[0] for v in E.values()), 'takes')
    else:
        {'gen': cmd_gen, 'process': cmd_process}[a[0]](a[1:])
