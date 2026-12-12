"""Pick CC0 sounds from the OpenGameArt packs in assets/src/sfx_raw/x and write them as short,
trimmed, loudness-matched mono .ogg files to assets/sfx/<category>_<n>.ogg.
The packs are not in git and no script downloads them. Download the CC0 packs listed in
assets/CREDITS.md from opengameart.org by hand, put each archive in assets/src/sfx_raw/ and
extract it to assets/src/sfx_raw/x/<archive name>/. Needs ffmpeg."""
import glob, os, subprocess, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets')
X = os.path.join(ROOT, 'src', 'sfx_raw', 'x')
OUT = os.path.join(ROOT, 'sfx')
M = '150gameeffectsounds/04_magic_spells/'
E = '150gameeffectsounds/03_explosions_destruction/'
C = '150gameeffectsounds/01_combat_melee/'
R = '150gameeffectsounds/02_combat_ranged/'
FS = 'legit_audio_fire_staff_-_free_0/LEGIT Audio_FIRE STAFF - FREE/Wavs/LEGIT_FIR_Fire_Staff %d-Audio.wav'

# category: (files, max seconds, loudness target LUFS)
CATS = {
    'imp_fire': ([M + 'Fire Spell Impact %d_s06.wav' % i for i in range(1, 6)], 2.5, -14),
    'imp_ice': ([M + 'Ice Spell Impact %d_s06.wav' % i for i in range(1, 6)], 2.5, -14),
    'imp_lightning': ([M + 'Lightning Spell Impact %d_s06.wav' % i for i in range(1, 6)], 2.5, -14),
    'imp_earth': ([M + 'Earth Spell Impact %d_s07.wav' % i for i in range(1, 6)], 2.5, -14),
    'imp_nature': ([M + 'Plant Spell Impact %d_s07.wav' % i for i in range(1, 6)], 2.5, -14),
    'imp_water': ([M + 'Water Spell Impact %d_s06.wav' % i for i in range(1, 6)], 2.5, -14),
    'imp_wind': ([M + 'Wind Spell Impact %d_s07.wav' % i for i in range(1, 6)], 2.5, -14),
    'imp_arcane': ([M + 'EMP_0%d_s01.wav' % i for i in range(1, 4)] + [M + 'Retro Charge Magic 11_s05.wav', '80-CC0-RPG-SFX_0/spell_01.ogg', '80-CC0-RPG-SFX_0/spell_02.ogg'], 2.0, -15),
    'imp_shadow': (['dark_magic/dark_magic/fout-0%d.flac' % i for i in range(1, 4)] + [E + 'GravityBomb_0%d_s01.wav' % i for i in range(1, 4)], 2.5, -14),
    'heal': ([M + 'Healing Spell Impact %d_s08.wav' % i for i in (1, 3, 5, 7, 10, 12)] + ['curemagic/Cure%d.wav' % i for i in (1, 3, 5)], 2.5, -16),
    'shatter': (['IceShatters_0/IceShatters/LedasLuzta%s.ogg' % s for s in ('', '2', '33', '4', '5')] + [E + 'BreakGlass_0%d_s01.wav' % i for i in range(1, 4)], 1.8, -15),
    'zap': ([M + n for n in ('ElectroZap_s01.wav', 'EnergyZap_s01.wav', 'HeavyZap_s01.wav', 'PowerZap_01_s01.wav', 'Retro Electric Sparks 01_s05.wav', 'Retro Electric Sparks 22_s05.wav')], 1.5, -16),
    'thunder': (['sfx_100_v2/sfx100v2_thunder_01.ogg', E + 'ElectricExplosion_s01.wav'], 5.0, -14),
    'boom': ([E + 'low_frequency_explosion_000_48kHz_16bit_2s_84586419_s04.wav', E + 'low_frequency_explosion_001_48kHz_16bit_1s_a63b8c61_s04.wav',
              E + 'BlastImpact_01_s01.wav', E + 'BlastImpact_02_s01.wav', E + 'BlastImpact_03_s01.wav', '100-CC0-SFX_0/explosion.ogg'], 3.0, -12),
    'crunch': ([E + 'explosion_crunch_00%d_48kHz_16bit_%s.wav' % (i, s) for i, s in ((0, '0.78s_e875be4e_s04'), (1, '1.36s_5803a7f0_s04'), (2, '1.26s_e0852ce0_s04'), (3, '1.55s_4b973e9c_s04'))], 2.0, -14),
    'debris': (['80-CC0-RPG-SFX_0/stones_0%d.ogg' % i for i in range(1, 5)] + [E + 'Break_01_s01.wav', E + 'Break_02_s01.wav'], 1.5, -16),
    'fire_cast': ([FS % i for i in (1, 3, 5, 7, 9, 11)] + ['80-CC0-RPG-SFX_0/spell_fire_0%d.ogg' % i for i in (1, 3, 5)], 2.2, -15),
    'whoosh': (['swishes/swishes/swish-%d.wav' % i for i in range(1, 14)], 0.8, -16),
    'charge': ([M + 'Retro Charge StereoUP 01_s05.wav', M + 'Retro Charge StereoUP 12_s05.wav'], 2.0, -18),
    'beam': ([R + 'Laser Beam %d_s09.wav' % i for i in range(1, 6)], 2.0, -18),
    'flesh': ([C + 'impact_punch_heavy_00%d_48kHz_16bit_%s_s02.wav' % (i, s) for i, s in ((0, '0.65s_8fb58ba7'), (1, '0.54s_fb104b0a'), (2, '0.46s_565485a1'))]
              + [C + 'impact_punch_medium_00%d_48kHz_16bit_%s_s02.wav' % (i, s) for i, s in ((0, '0.36s_bd322da3'), (1, '0.35s_bfeb7339'))], 0.8, -15),
    'blade': (['80-CC0-RPG-SFX_0/blade_0%d.ogg' % i for i in range(1, 4)] + [C + 'knife_slice_48kHz_16bit_0.51s_9438a1db_s03.wav'], 0.8, -16),
    'metal': (['80-CC0-RPG-SFX_0/metal_0%d.ogg' % i for i in range(1, 4)] + ['sfx_100_v2/sfx100v2_metal_hit_0%d.ogg' % i for i in (1, 2)], 1.0, -16),
    'wood': (['sfx_100_v2/sfx100v2_wood_hit_0%d.ogg' % i for i in (1, 2, 3)], 0.8, -17),
    'page': (['80-CC0-RPG-SFX_0/book_0%d.ogg' % i for i in range(1, 5)], 1.2, -18),
    'step': (['sfx_100_v2/sfx100v2_footstep_0%d.ogg' % i for i in (1, 2)] + ['sfx_100_v2/sfx100v2_footstep_wood_0%d.ogg' % i for i in (1, 2, 3, 4)], 0.5, -24),
    'gong': (['100-CC0-SFX_0/gong_01.ogg', '100-CC0-SFX_0/gong_02.ogg'], 4.0, -16),
    'splash': (['100-CC0-SFX_0/splash_01.ogg', '100-CC0-SFX_0/splash_02.ogg'], 1.5, -17),
    'fire_loop': (['../fire-1.ogg'], 3.5, -20),
}


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        print('ffmpeg failed:', r.stderr[-400:])
        return False
    return True


def main():
    os.makedirs(OUT, exist_ok=True)
    for f in glob.glob(os.path.join(OUT, '*.ogg')):
        os.remove(f)
    n = 0
    for cat, (files, mx, lufs) in CATS.items():
        k = 0
        for f in files:
            src = os.path.join(X, f)
            if not os.path.exists(src):
                print('missing', f)
                continue
            k += 1
            dst = os.path.join(OUT, '%s_%d.ogg' % (cat, k))
            th = -75 if cat in ('whoosh', 'step', 'metal', 'debris') else -50
            trim = 'silenceremove=start_periods=1:start_threshold=%ddB,areverse,silenceremove=start_periods=1:start_threshold=%ddB,areverse' % (th, th - 5)
            if cat == 'fire_loop':
                trim = 'anull'
            af = '%s,atrim=0:%g,afade=t=out:st=%g:d=0.12,loudnorm=I=%d:TP=-1.5:LRA=11' % (trim, mx, max(0.0, mx - 0.12), lufs)
            if run(['ffmpeg', '-v', 'error', '-y', '-i', src, '-ac', '1', '-ar', '44100', '-af', af, '-c:a', 'libvorbis', '-q:a', '4', dst]):
                n += 1
        print('%-14s %d' % (cat, k))
    print('wrote', n, 'sounds to', OUT)


if __name__ == '__main__':
    sys.exit(main())
