#!/usr/bin/env python3
"""Builds game/assets/music/ from the original downloads (see the Music section of
game/assets/CREDITS.md for authors and licenses).

  python3 game/tools/make_music.py              # download what is missing, then process
  python3 game/tools/make_music.py --generate   # also (re)make the three generated stings

Downloads go to game/assets/src/music_raw/ (not committed). Every track is converted to
Ogg Vorbis (quality 5, 44.1 kHz stereo) and loudness matched: -16 LUFS integrated for
music, -14 for stings, true peak at most -1 dBTP. Seamless loops keep their exact length
(only a gain change); other tracks get leading/trailing silence trimmed and a short fade.
A matching .ogg.import file sets `loop` for the seamless loops (music.gd reads it).

The stings were made with the ElevenLabs sound generation API (prompts below). The API key
is added by the network proxy of the build machine; it never appears in this file.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import urllib.request
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # game/
RAW = os.path.join(ROOT, "assets", "src", "music_raw")
OUT = os.path.join(ROOT, "assets", "music")
OGA = "https://opengameart.org/sites/default/files/"

# name: (url, file inside a zip or None, state, loop, target LUFS, cut (start, end) seconds or None)
TRACKS = {
	"menu_fantasy_orchestral_theme": (OGA + "FantasyOrchestralTheme_1.mp3", None, "menu", False, -16.0, None),
	"explore_bards_tale": (OGA + "Loop_The_Bards_Tale.wav", None, "explore", True, -16.0, None),
	"explore_old_tower_inn": (OGA + "Loop_The_Old_Tower_Inn.wav", None, "explore", True, -16.0, None),
	"explore_rising_moon": (OGA + "Rising_Moon_0.mp3", None, "explore", False, -16.0, None),
	"explore_field_of_dreams": (OGA + "the_field_of_dreams.mp3", None, "explore", False, -16.0, None),
	"battle_theme_a": (OGA + "battleThemeA.mp3", None, "battle", False, -16.0, None),
	"battle_determined_pursuit": (OGA + "determined_pursuit_loop.wav", None, "battle", True, -16.0, None),
	"battle_fantasy_choir_2": (OGA + "FantasyChoir24bit.zip", "Fantasy Choir 2.wav", "battle", False, -16.0, None),
	"battle_laments_of_the_war": (OGA + "Lament%20of%20the%20War%20-%20Lossless%20FLAC.flac", None, "battle", False, -16.0, None),
	"boss_epic_boss_battle": (OGA + "Juhani%20Junkala%20-%20Epic%20Boss%20Battle%20%5BSeamlessly%20Looping%5D.wav", None, "boss", True, -16.0, None),
	"boss_fantasy_choir_3": (OGA + "FantasyChoir24bit.zip", "Fantasy Choir 3.wav", "boss", False, -16.0, None),
	"dungeon_dungeon_ambience": (OGA + "dungeon002_0.ogg", None, "dungeon", False, -18.0, None),
	"dungeon_echoes_of_the_past": (OGA + "echoes_of_the_past.wav", None, "dungeon", False, -18.0, None),
	"sting_wave_start": ("gen:horn", None, "sting", False, -14.0, None),
	"sting_wave_clear": ("gen:clear", None, "sting", False, -14.0, None),
	"sting_defeat": ("gen:defeat", None, "sting", False, -14.0, None),
}

GEN = {
	"horn": (7.0, "Medieval war horn call: a deep ox horn blows one long powerful note then a second rising note, "
		"echoing across a wide mountain valley, followed by two heavy war drum hits. Cinematic, battle about to begin."),
	"clear": (7.0, "Short triumphant orchestral victory fanfare: bright trumpets and french horns play a rising heroic "
		"motif over a snare roll and timpani, ending on a big sustained major chord with cymbal. Medieval fantasy film score sting."),
	"defeat": (8.0, "Short sad orchestral defeat sting: low strings and muted french horns play a slow descending minor "
		"phrase, a soft low timpani roll and one deep gong, fading into silence. Solemn medieval fantasy film score."),
}


def run(cmd):
	return subprocess.run(cmd, capture_output=True, text=True, check=True)


def fetch(url, dest):
	if os.path.exists(dest) and os.path.getsize(dest) > 0:
		return
	print("download", url)
	req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (game asset build)"})
	with urllib.request.urlopen(req, timeout=600) as r, open(dest + ".part", "wb") as f:
		while True:
			b = r.read(1 << 20)
			if not b:
				break
			f.write(b)
	os.replace(dest + ".part", dest)


def generate(key, dest):
	dur, text = GEN[key]
	body = json.dumps({"text": text, "duration_seconds": dur, "prompt_influence": 0.6}).encode()
	req = urllib.request.Request("https://api.elevenlabs.io/v1/sound-generation?output_format=mp3_44100_192",
		data=body, headers={"Content-Type": "application/json"}, method="POST")
	with urllib.request.urlopen(req, timeout=300) as r, open(dest, "wb") as f:
		f.write(r.read())


def source(name, do_gen):
	url, member = TRACKS[name][0], TRACKS[name][1]
	os.makedirs(RAW, exist_ok=True)
	if url.startswith("gen:"):
		dest = os.path.join(RAW, "gen_%s.mp3" % url[4:])
		if do_gen or not os.path.exists(dest):
			if not do_gen:
				return None
			generate(url[4:], dest)
		return dest
	base = os.path.basename(url.split("?")[0]).replace("%20", " ").replace("%5B", "[").replace("%5D", "]")
	dest = os.path.join(RAW, base)
	fetch(url, dest)
	if member:
		xdir = os.path.join(RAW, os.path.splitext(base)[0])
		out = os.path.join(xdir, member)
		if not os.path.exists(out):
			with zipfile.ZipFile(dest) as z:
				z.extract(member, xdir)
		return out
	return dest


def loudness(path, pre=""):
	args = ["ffmpeg", "-nostdin", "-hide_banner", "-i", path, "-af", (pre + "," if pre else "") + "ebur128=peak=true", "-f", "null", "-"]
	err = subprocess.run(args, capture_output=True, text=True).stderr
	summ = err[err.rfind("Summary:"):]
	i = float(re.search(r"I:\s*(-?[\d.]+) LUFS", summ).group(1))
	tp = float(re.search(r"True peak:\s*Peak:\s*(-?[\d.inf]+) dBFS", summ, re.S).group(1))
	return i, tp


def process(name, src):
	_url, _m, _state, loop, target, cut = TRACKS[name]
	pre = []
	if cut:
		pre.append("atrim=%g:%g,asetpts=PTS-STARTPTS" % cut)
	if not loop:
		# trim silence at both ends (below -55 dB), then short fades
		pre.append("silenceremove=start_periods=1:start_threshold=-55dB:start_silence=0.05")
		pre.append("areverse,silenceremove=start_periods=1:start_threshold=-55dB:start_silence=0.3,areverse")
	pre.append("aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo")
	chain = ",".join(pre)
	i, tp = loudness(src, chain)
	gain = target - i
	post = "volume=%.2fdB" % gain
	if tp + gain > -1.0:
		post += ",alimiter=limit=%.4f:attack=5:release=80:level=false" % (10 ** (-1.2 / 20))
	if not loop:
		post += ",afade=t=in:d=0.03"
	dest = os.path.join(OUT, name + ".ogg")
	tmp = dest + ".tmp.wav"
	run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", src, "-af", chain + "," + post, "-c:a", "pcm_f32le", tmp])
	if not loop:
		# fade the last 1.5 s so a cut-off ending never clicks
		d = float(run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", tmp]).stdout)
		run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", tmp, "-af", "afade=t=out:st=%.3f:d=1.5" % max(0.0, d - 1.5),
			"-c:a", "libvorbis", "-q:a", "5", "-ar", "44100", "-ac", "2", dest])
	else:
		run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", tmp, "-c:a", "libvorbis", "-q:a", "5", "-ar", "44100", "-ac", "2", dest])
	os.remove(tmp)
	write_import(name, loop)
	fi, ftp = loudness(dest)
	d = float(run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", dest]).stdout)
	print("%-32s %6.1fs %5.2f MB  %.1f LUFS  TP %.1f dB  loop=%s" % (name, d, os.path.getsize(dest) / 1e6, fi, ftp, loop))


def write_import(name, loop):
	"""Keeps an existing .import (its uid) and only sets the loop flag; else writes a minimal one."""
	path = os.path.join(OUT, name + ".ogg.import")
	if os.path.exists(path):
		txt = open(path).read()
		txt = re.sub(r"(?m)^loop=.*$", "loop=%s" % ("true" if loop else "false"), txt)
		open(path, "w").write(txt)
		return
	open(path, "w").write("""[remap]

importer="oggvorbisstr"
type="AudioStreamOggVorbis"

[deps]

source_file="res://assets/music/%s.ogg"

[params]

loop=%s
loop_offset=0
bpm=0
beat_count=0
bar_beats=4
""" % (name, "true" if loop else "false"))


def main():
	ap = argparse.ArgumentParser()
	ap.add_argument("--generate", action="store_true", help="call the ElevenLabs API for the stings")
	ap.add_argument("only", nargs="*", help="track names to build (default: all)")
	a = ap.parse_args()
	os.makedirs(OUT, exist_ok=True)
	for name in a.only or TRACKS:
		src = source(name, a.generate)
		if src is None:
			print("skip %s (generated; run with --generate to remake it)" % name)
			continue
		process(name, src)
	total = sum(os.path.getsize(os.path.join(OUT, f)) for f in os.listdir(OUT) if f.endswith(".ogg"))
	print("total %.1f MB" % (total / 1e6))


if __name__ == "__main__":
	sys.exit(main())
