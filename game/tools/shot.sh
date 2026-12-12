#!/bin/sh
# Headless screenshot test (Linux, needs xvfb-run and a Vulkan driver such as Mesa lavapipe).
# Usage: tools/shot.sh out.png [extra args: --cam x,y,z --look x,y,z --ground 1 --quality 2]
G=${GODOT:-/opt/godot/Godot_v4.6.1-stable_linux.x86_64}
OUT=$1; shift
cd "$(dirname "$0")/.." || exit 1
exec timeout 1500 xvfb-run -a -s "-screen 0 1280x720x24" "$G" --path . --resolution 960x540 --quit-after 400 -- --shot "$OUT" "$@" 2>&1 \
  | grep -vE "ALSA|audio_driver|audio_server|All audio drivers|^\s*$"
