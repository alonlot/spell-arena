#!/usr/bin/env python3
"""Spell Arena trailer: renders the shots of scripts/trailer.gd with Godot's Movie Maker and cuts them
together with ffmpeg (fades, title cards, one music track over the game sound).

  python3 tools/make_trailer.py OUT_DIR            # render missing clips, then edit
  python3 tools/make_trailer.py OUT_DIR --only vale,speak   # render only these again
  python3 tools/make_trailer.py OUT_DIR --edit     # edit only (clips must exist)

Linux: needs xvfb-run, a Vulkan driver (Mesa lavapipe works, at about 1 frame per second) and ffmpeg.
"""
import os, subprocess, sys

GAME = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GODOT = os.environ.get('GODOT', '/opt/godot/Godot_v4.6.1-stable_linux.x86_64')
FPS = 30
W, H = 1280, 720
CINZEL = os.path.join(GAME, 'assets/fonts/Cinzel.ttf')
GARAMOND = os.path.join(GAME, 'assets/fonts/EBGaramond.ttf')
MUSIC = os.path.join(GAME, 'assets/music/boss_fantasy_choir_3.ogg')

# The narrator: an old wizard by the fire (ElevenLabs text-to-speech, one file per line in
# tools/trailer_voice/<voice>_<line>.mp3; the lines are in tools/trailer_voice/lines.json).
VOICE_DIR = os.path.join(GAME, 'tools/trailer_voice')
VOICE = os.environ.get('TRAILER_VOICE', 'george')
NARR_AT = 0.5   # a line starts this far into its shot

# shot, seconds, captions, narration line: captions are (start, end, text, kind) with kind
# "line" | "name:<meaning>"; times are in the shot (the narration's word times are in the comments)
SHOTS = [
    ('vale', 7.0, [], 'vale'),                     # Ahh. Another apprentice. Sit, sit. Mind the cat.
    ('fizzle', 7.0, [(4.4, 6.9, 'Globulus Tristis', 'name:Sad Little Orb')], 'village'),   # ...one small fireball@5.9
    ('speak', 11.0, [], 'speak'),                  # the card in the game shows the name; In Latin@6.3
    ('montage', 10.0, [(0.5, 2.2, 'Hasta Glaciei Nigri', 'name:Spear of Black Ice'),
                       (2.6, 3.8, 'Corvi Ardentes', 'name:Burning Ravens'),
                       (4.3, 7.0, 'Galaxia Vorax', 'name:Devouring Galaxy'),
                       (7.9, 9.9, 'Grus Chartacea', 'name:Paper Crane')], 'montage'),
    ('swords', 10.5, [(5.8, 9.0, 'Mille Gladii Sacri', 'name:Thousand Holy Swords (24)')], 'swords'),   # twenty-four@6.1
    ('kinds', 10.5, [(0.4, 2.4, 'Clipeus Speculi', 'name:Mirror Shield'),
                     (2.8, 5.8, 'Legio Spectralis', 'name:Spectral Legion'),
                     (6.2, 7.9, 'Lupi Umbrae', 'name:Shadow Wolves'),
                     (8.3, 10.4, 'Ala Phoenicis', 'name:Wing of the Phoenix')], 'kinds'),
    ('ctf', 11.0, [], 'ctf'),
    ('battle', 7.0, [], 'battle'),                 # scream@5.9
    ('dungeon', 8.0, [], 'dungeon'),               # Take a light@5.3, Take two@6.8
    ('boss', 14.0, [], 'boss'),                     # (cut from 2.5 s) he wakes, reads, writes, shows the page; Librarians@cast
    ('finale', 7.0, [], None),
]
SKIP = {'boss': 2.5}                       # seconds cut from the start of a clip (his intro starts asleep)
SHOT_ARGS = {'boss': ['--boss', 'archivist']}   # extra game arguments of a shot
END_NARR = [('finale', 0.5), ('cat', 6.2)]   # over the end card: "Spell Arena. Speak... and it is so." / the cat
END_CARD = 8.5
FADE = 0.3


def render(out, shot, dur):
    avi = os.path.join(out, shot + '.avi')
    frames = int((dur + SKIP.get(shot, 0.0)) * FPS) + 2
    cmd = ['xvfb-run', '-a', '-s', '-screen 0 1280x720x24', GODOT, '--path', GAME, '--resolution', f'{W}x{H}',
           '--write-movie', avi, '--fixed-fps', str(FPS), '--quit-after', str(frames + 900),
           '--', '--trailer', shot, '--scale3d', os.environ.get('SCALE3D', '0.7'), '--quality', '2'] + SHOT_ARGS.get(shot, [])
    print('render', shot, flush=True)
    with open(os.path.join(out, shot + '.log'), 'w') as log:
        subprocess.run(cmd, cwd=GAME, stdout=log, stderr=subprocess.STDOUT, timeout=4 * 3600)
    return avi


def esc(t):
    return t.replace('\\', '\\\\').replace(':', '\\:').replace("'", '’').replace('%', '\\%')


def alpha(a, b, f=0.35):
    return f"if(lt(t,{a}),0,if(lt(t,{a + f}),(t-{a})/{f},if(lt(t,{b - f}),1,if(lt(t,{b}),({b}-t)/{f},0))))"


def captions(caps):
    out = []
    for a, b, text, kind in caps:
        al = alpha(a, b)
        if kind == 'line':
            out.append(f"drawtext=fontfile='{CINZEL}':text='{esc(text)}':fontsize=44:fontcolor=white:alpha='{al}'"
                       f":shadowcolor=black@0.8:shadowx=2:shadowy=2:x=(w-text_w)/2:y=h*0.78")
        elif kind.startswith('name:'):
            meaning = kind[5:]
            out.append(f"drawbox=x=60:y=h-190:w=4:h=96:color=0xd8b060@1.0:t=fill:enable='between(t,{a},{b})'")
            out.append(f"drawtext=fontfile='{CINZEL}':text='{esc(text)}':fontsize=50:fontcolor=0xf4e4bc:alpha='{al}'"
                       f":shadowcolor=black@0.8:shadowx=2:shadowy=2:x=82:y=h-192")
            out.append(f"drawtext=fontfile='{GARAMOND}':text='{esc(meaning)}':fontsize=32:fontcolor=0xd8c8a0:alpha='{al}'"
                       f":shadowcolor=black@0.8:shadowx=2:shadowy=2:x=84:y=h-128")
    return out


def voice_file(line):
    return os.path.join(VOICE_DIR, f'{VOICE}_{line}.mp3')


def duration(path):
    r = subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', path],
                       capture_output=True, text=True, check=True)
    return float(r.stdout.strip())


def edit(out):
    parts = []
    narr = []   # (absolute start, file)
    at = 0.0
    shots = [s for s in SHOTS if os.path.exists(os.path.join(out, s[0] + '.avi'))]
    for shot, dur, caps, line in SHOTS:
        if (shot, dur, caps, line) not in shots:
            print('TRAILER no clip for', shot, '(left out)', flush=True)
    for shot, dur, caps, line in shots:
        src = os.path.join(out, shot + '.avi')
        seg = os.path.join(out, shot + '_cut.mp4')
        sk = SKIP.get(shot, 0.0)
        vf = [f'scale={W}:{H}:flags=lanczos', f'fps={FPS}', f'trim={sk}:{sk + dur}', 'setpts=PTS-STARTPTS',
              f'fade=in:0:d={FADE}', f'fade=out:st={dur - FADE}:d={FADE}'] + captions(caps)
        af = f'atrim={sk}:{sk + dur},asetpts=PTS-STARTPTS,aresample=48000,afade=in:0:d={FADE},afade=out:st={dur - FADE}:d={FADE}'
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', src, '-vf', ','.join(vf), '-af', af, '-t', str(dur),
                        '-c:v', 'libx264', '-crf', '18', '-preset', 'medium', '-pix_fmt', 'yuv420p',
                        '-c:a', 'aac', '-b:a', '192k', '-ar', '48000', '-ac', '2', seg], check=True)
        parts.append(seg)
        if line:
            narr.append((at + NARR_AT, voice_file(line)))
        at += dur
    # end card: title on black, the narrator says the name and the last line
    card = os.path.join(out, 'end_cut.mp4')
    d = END_CARD
    for line, t0 in END_NARR:
        narr.append((at + t0, voice_file(line)))
    vf = ','.join([
        f"drawtext=fontfile='{CINZEL}':text='SPELL ARENA':fontsize=110:fontcolor=0xf4e4bc:alpha='{alpha(0.5, d - 0.2, 0.8)}':x=(w-text_w)/2:y=h*0.34",
        f"drawtext=fontfile='{GARAMOND}':text='{esc('Speak... and it is so.')}':fontsize=44:fontcolor=0xd8c8a0:alpha='{alpha(3.2, d - 0.2, 0.8)}':x=(w-text_w)/2:y=h*0.34+150",
        f"drawtext=fontfile='{GARAMOND}':text='{esc('The named spells in this video were forged by Claude from short phrases.')}':fontsize=24:fontcolor=0x9a8a70:alpha='{alpha(4.0, d - 0.2, 0.8)}':x=(w-text_w)/2:y=h*0.88",
    ])
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', f'color=c=0x080604:s={W}x{H}:r={FPS}:d={d}',
                    '-f', 'lavfi', '-i', f'anullsrc=r=48000:cl=stereo', '-t', str(d), '-vf', vf,
                    '-c:v', 'libx264', '-crf', '18', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-ar', '48000', '-ac', '2', card], check=True)
    parts.append(card)
    lst = os.path.join(out, 'parts.txt')
    with open(lst, 'w') as f:
        for p in parts:
            f.write(f"file '{p}'\n")
    body = os.path.join(out, 'body.mp4')
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'concat', '-safe', '0', '-i', lst, '-c', 'copy', body], check=True)
    total = at + END_CARD
    # the narration: every line at its time, a little warmth of a small stone room
    voice = os.path.join(out, 'narration.wav')
    ins, fc, labels = [], [], []
    for k, (t0, f) in enumerate(narr):
        ins += ['-i', f]
        ms = int(t0 * 1000)
        fc.append(f'[{k}:a]aresample=48000,aformat=channel_layouts=stereo,adelay={ms}|{ms}[n{k}]')
        labels.append(f'[n{k}]')
    fc.append(''.join(labels) + f'amix=inputs={len(labels)}:normalize=0,apad=whole_dur={total},'
              f'aecho=0.9:0.6:35|70:0.14|0.07,volume=1.25[v]')
    subprocess.run(['ffmpeg', '-v', 'error', '-y'] + ins + ['-filter_complex', ';'.join(fc), '-map', '[v]',
                    '-t', str(total), voice], check=True)
    final = os.path.join(out, 'spell_arena_trailer.mp4')
    # music and game sound go down while the old wizard speaks (sidechain on the narration)
    fc = (f"[1:a]atrim=0:{total},asetpts=PTS-STARTPTS,volume=0.75,afade=in:0:d=1.5,afade=out:st={total - 4}:d=4[m];"
          f"[0:a]volume=0.65[g];[g][m]amix=inputs=2:duration=first:normalize=0[bed];"
          f"[2:a]asplit=2[v1][v2];"
          f"[bed][v1]sidechaincompress=threshold=0.03:ratio=6:attack=40:release=450:makeup=1[duck];"
          f"[duck][v2]amix=inputs=2:duration=first:normalize=0,loudnorm=I=-15:TP=-1.5:LRA=11,aresample=48000[a]")
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', body, '-i', MUSIC, '-i', voice, '-filter_complex', fc,
                    '-map', '0:v', '-map', '[a]', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart', final], check=True)
    print('TRAILER', final, f'{total:.1f} s')


def main():
    out = os.path.abspath(sys.argv[1])
    os.makedirs(out, exist_ok=True)
    only = None
    if '--only' in sys.argv:
        only = sys.argv[sys.argv.index('--only') + 1].split(',')
    if '--edit' not in sys.argv:
        for shot, dur, _, _ in SHOTS:
            avi = os.path.join(out, shot + '.avi')
            if (only and shot in only) or (not only and not os.path.exists(avi)):
                render(out, shot, dur)
    if '--render-only' not in sys.argv:
        edit(out)


if __name__ == '__main__':
    main()
