#!/bin/sh
# Several screenshots in one run (see tools/multishot.gd). Usage: tools/multishot.sh /abs/prefix [yard,outside,...] [quality]
G=${GODOT:-/opt/godot/Godot_v4.6.1-stable_linux.x86_64}
OUT=$1; VIEWS=${2:-yard,outside,village,forest,lake}; Q=${3:-2}
cd "$(dirname "$0")/.." || exit 1
exec timeout 3000 xvfb-run -a -s "-screen 0 1280x720x24" "$G" --path . --resolution 960x540 -s tools/multishot.gd -- --out "$OUT" --views "$VIEWS" --start practice --quality "$Q" 2>&1 \
  | grep -vE "ALSA|audio_driver|audio_server|All audio drivers|^\s*$"
