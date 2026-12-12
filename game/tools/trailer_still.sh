#!/bin/sh
# One frame of a trailer shot: tools/trailer_still.sh <shot> <seconds> out.png
G=${GODOT:-/opt/godot/Godot_v4.6.1-stable_linux.x86_64}
cd "$(dirname "$0")/.." || exit 1
exec timeout 1500 xvfb-run -a -s "-screen 0 1280x720x24" "$G" --path . --resolution 960x540 --fixed-fps 10 -- \
  --trailer "$1" --still "$2" --out "$3" --quality 2 2>&1 | grep -E "TRAILER|SCRIPT ERROR|ERROR: .*trailer|at: " | head -40
