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

# shot, seconds, captions: (start, end, text, kind) with kind "title" | "line" | "name:<meaning>"
SHOTS = [
    ('vale', 7.0, [(2.0, 6.6, 'Every wizard needs a spell.', 'line')]),
    ('village', 4.5, []),
    ('speak', 6.0, [(0.3, 2.1, 'Say any spell.', 'line'), (2.3, 3.9, 'Claude forges it.', 'line'), (4.1, 5.9, 'Cast it.', 'line')]),
    ('montage', 15.0, [(0.9, 2.9, 'Hasta Glaciei Nigri', 'name:Spear of Black Ice'),
                       (3.9, 5.9, 'Corvi Ardentes', 'name:Burning Ravens'),
                       (6.8, 8.8, 'Galaxia Vorax', 'name:Devouring Galaxy'),
                       (9.8, 11.8, 'Flagellum Fulminis', 'name:Lightning Whip'),
                       (12.8, 14.8, 'Grus Chartacea', 'name:Paper Crane')]),
    ('kinds', 13.0, [(0.8, 3.0, 'Clipeus Speculi', 'name:Mirror Shield'),
                     (4.0, 6.2, 'Legio Spectralis', 'name:Spectral Legion'),
                     (7.2, 9.4, 'Velum Umbrae', 'name:Veil of Shadow'),
                     (10.3, 12.8, 'Ala Phoenicis', 'name:Wing of the Phoenix')]),
    ('battle', 8.0, [(0.6, 3.4, 'Defend the castle.', 'line')]),
    ('night', 6.0, [(0.6, 3.4, 'Light up the night.', 'line')]),
    ('dungeon', 8.0, [(0.6, 3.6, 'Delve into the crypts.', 'line')]),
    ('finale', 7.0, []),
]
END_CARD = 5.5
FADE = 0.3


def render(out, shot, dur):
    avi = os.path.join(out, shot + '.avi')
    frames = int(dur * FPS) + 2
    cmd = ['xvfb-run', '-a', '-s', '-screen 0 1280x720x24', GODOT, '--path', GAME, '--resolution', f'{W}x{H}',
           '--write-movie', avi, '--fixed-fps', str(FPS), '--quit-after', str(frames + 900),
           '--', '--trailer', shot, '--scale3d', os.environ.get('SCALE3D', '0.7'), '--quality', '2']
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


def edit(out):
    parts = []
    for shot, dur, caps in SHOTS:
        src = os.path.join(out, shot + '.avi')
        seg = os.path.join(out, shot + '_cut.mp4')
        vf = [f'scale={W}:{H}:flags=lanczos', f'fps={FPS}', f'trim=0:{dur}', 'setpts=PTS-STARTPTS',
              f'fade=in:0:d={FADE}', f'fade=out:st={dur - FADE}:d={FADE}'] + captions(caps)
        af = f'atrim=0:{dur},asetpts=PTS-STARTPTS,aresample=48000,afade=in:0:d={FADE},afade=out:st={dur - FADE}:d={FADE}'
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', src, '-vf', ','.join(vf), '-af', af, '-t', str(dur),
                        '-c:v', 'libx264', '-crf', '18', '-preset', 'medium', '-pix_fmt', 'yuv420p',
                        '-c:a', 'aac', '-b:a', '192k', '-ar', '48000', '-ac', '2', seg], check=True)
        parts.append(seg)
    # end card: title on black
    card = os.path.join(out, 'end_cut.mp4')
    d = END_CARD
    vf = ','.join([
        f"drawtext=fontfile='{CINZEL}':text='SPELL ARENA':fontsize=110:fontcolor=0xf4e4bc:alpha='{alpha(0.4, d - 0.2, 0.8)}':x=(w-text_w)/2:y=h*0.36",
        f"drawtext=fontfile='{GARAMOND}':text='{esc('Speak it. Claude forges it. Cast it.')}':fontsize=40:fontcolor=0xd8c8a0:alpha='{alpha(1.2, d - 0.2, 0.8)}':x=(w-text_w)/2:y=h*0.36+150",
        f"drawtext=fontfile='{GARAMOND}':text='{esc('The named spells in this video were forged by Claude from short phrases.')}':fontsize=24:fontcolor=0x9a8a70:alpha='{alpha(2.0, d - 0.2, 0.8)}':x=(w-text_w)/2:y=h*0.88",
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
    total = sum(s[1] for s in SHOTS) + END_CARD
    final = os.path.join(out, 'spell_arena_trailer.mp4')
    # music over the game sound (the game sound a little lower, so the choir carries the cut)
    fc = (f"[1:a]atrim=0:{total},asetpts=PTS-STARTPTS,volume=0.9,afade=in:0:d=1.5,afade=out:st={total - 4}:d=4[m];"
          f"[0:a]volume=0.75[g];[g][m]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.95[a]")
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', body, '-i', MUSIC, '-filter_complex', fc,
                    '-map', '0:v', '-map', '[a]', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart', final], check=True)
    print('TRAILER', final, f'{total:.1f} s')


def main():
    out = os.path.abspath(sys.argv[1])
    os.makedirs(out, exist_ok=True)
    only = None
    if '--only' in sys.argv:
        only = sys.argv[sys.argv.index('--only') + 1].split(',')
    if '--edit' not in sys.argv:
        for shot, dur, _ in SHOTS:
            avi = os.path.join(out, shot + '.avi')
            if (only and shot in only) or (not only and not os.path.exists(avi)):
                render(out, shot, dur)
    if '--render-only' not in sys.argv:
        edit(out)


if __name__ == '__main__':
    main()
