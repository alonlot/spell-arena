#!/usr/bin/env bash
# Release builds of Spell Arena: the Godot game plus the spell server, ready to unzip and play.
#
#   game/tools/build_release.sh                 # linux windows macos
#   game/tools/build_release.sh linux           # one platform
#
# Each zip holds the exported game and server/ next to it (inside the .app on macOS):
#   server/app/   server.js, server/, the spell schema, and node_modules for that platform
#   server/node/  a portable Node.js (only the node binary and its license)
# Hosting starts server/app/server.js with that Node. The Whisper speech model (about 75 MB)
# is not bundled: the host downloads it on the first start, into the game's user folder.
#
# Needs: Godot 4.6.1 with its export templates, npm (registry access), curl, xz, zip, unzip.
# Env: GODOT (Godot binary), NODE_VERSION (default 22.23.5), NODE_CACHE (where Node archives are
#      kept; files named node-v<ver>-<os>-<arch>.<ext> there are used without downloading),
#      GODOT_LOCK (a lock file: Godot exports wait for it with flock, for shared machines).
# Output: build/ at the repo root (ignored by git).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="$ROOT/build"
GODOT="${GODOT:-$(command -v godot || echo /opt/godot/Godot_v4.6.1-stable_linux.x86_64)}"
NODE_VERSION="${NODE_VERSION:-22.23.5}"
NODE_CACHE="${NODE_CACHE:-$OUT/cache}"
NAME="SpellArena"
VERSION="$(node -p "require('$ROOT/package.json').version")"
TARGETS=("$@")
[ ${#TARGETS[@]} -eq 0 ] && TARGETS=(linux windows macos)

mkdir -p "$OUT" "$NODE_CACHE"
log() { printf '\n== %s\n' "$*"; }
size() { du -sh "$1" | cut -f1; }

# A Node.js archive for <os>-<arch>.<ext>, checked against the official SHASUMS256.txt.
node_archive() {
  local file="node-v$NODE_VERSION-$1"
  local path="$NODE_CACHE/$file"
  if [ ! -f "$path" ]; then
    echo "downloading $file" >&2
    curl -fsSL -o "$path.part" "https://nodejs.org/dist/v$NODE_VERSION/$file"
    mv "$path.part" "$path"
  fi
  if [ ! -f "$NODE_CACHE/SHASUMS256-$NODE_VERSION.txt" ]; then
    curl -fsSL -o "$NODE_CACHE/SHASUMS256-$NODE_VERSION.txt" "https://nodejs.org/dist/v$NODE_VERSION/SHASUMS256.txt"
  fi
  (cd "$NODE_CACHE" && grep " $file\$" "SHASUMS256-$NODE_VERSION.txt" | sha256sum -c --quiet - >&2)
  echo "$path"
}

# server/node: the node binary and its license only (no npm, headers or docs).
put_node() {  # <platform> <dest server dir>
  local tmp; tmp="$(mktemp -d)"
  case "$1" in
    linux)   tar -xJf "$(node_archive linux-x64.tar.xz)" -C "$tmp" --strip-components=1 ;;
    macos)   tar -xJf "$(node_archive darwin-arm64.tar.xz)" -C "$tmp" --strip-components=1 ;;
    windows) unzip -q "$(node_archive win-x64.zip)" -d "$tmp" && mv "$tmp"/node-v*/* "$tmp"/ ;;
  esac
  mkdir -p "$2/node"
  if [ "$1" = windows ]; then
    cp "$tmp/node.exe" "$2/node/node.exe"
  else
    mkdir -p "$2/node/bin" && cp "$tmp/bin/node" "$2/node/bin/node" && chmod +x "$2/node/bin/node"
  fi
  cp "$tmp/LICENSE" "$2/node/LICENSE"
  rm -rf "$tmp"
}

# server/app: the server sources and the node_modules it needs on that platform.
put_app() {  # <platform> <dest server dir>
  local os cpu ort app="$2/app"
  case "$1" in
    linux)   os=linux;  cpu=x64;   ort=linux/x64 ;;
    windows) os=win32;  cpu=x64;   ort=win32/x64 ;;
    macos)   os=darwin; cpu=arm64; ort=darwin/arm64 ;;
  esac
  mkdir -p "$app/public/js" "$app/server"
  cp "$ROOT/server.js" "$app/"
  cp "$ROOT"/server/*.js "$app/server/"
  for f in spell-schema.js vfx-ext.js vfx-surface.js; do cp "$ROOT/public/js/$f" "$app/public/js/"; done
  # only speech-to-text is installed (the server needs nothing else from npm)
  node -e '
    const p = require(process.argv[1]);
    const out = { name: p.name, version: p.version, private: true, type: "module",
      engines: p.engines, dependencies: p.optionalDependencies || {} };
    require("fs").writeFileSync(process.argv[2], JSON.stringify(out, null, 2) + "\n");
  ' "$ROOT/package.json" "$app/package.json"
  # --ignore-scripts: the prebuilt CPU runtime is in the package; its install script only adds GPU
  # libraries (hundreds of MB) that Whisper on the host does not use.
  (cd "$app" && npm install --omit=dev --ignore-scripts --no-audit --no-fund --no-package-lock \
      --os="$os" --cpu="$cpu" --loglevel=error >/dev/null)
  local nm="$app/node_modules"
  # onnxruntime-node ships every platform: keep this one. onnxruntime-web is the browser runtime.
  find "$nm/onnxruntime-node/bin/napi-v6" -mindepth 2 -maxdepth 2 -type d | while read -r d; do
    [ "${d#"$nm/onnxruntime-node/bin/napi-v6/"}" = "$ort" ] || rm -rf "$d"
  done
  rm -rf "$nm/onnxruntime-web" "$nm/@huggingface/transformers/dist/"*.web.* "$nm/@huggingface/transformers/src"
  find "$nm" \( -name '*.map' -o -name '*.d.ts' -o -name '*.md' -o -name '*.markdown' \) -type f -delete
  # sharp for other C libraries (musl) is not needed on desktop systems
  rm -rf "$nm"/@img/*linuxmusl* "$nm/@img/sharp-wasm32"
}

readme() {  # <platform> <dest file>
  {
    echo "Spell Arena $VERSION"
    echo
    echo "Play: run $( [ "$1" = windows ] && echo SpellArena.exe || ([ "$1" = macos ] && echo 'Spell Arena.app' || echo ./SpellArena.x86_64) )."
    echo "Play with friends on the same network: Host game or Join game in the menu."
    echo "Hosting needs Claude Code installed and logged in on the host's computer"
    echo "(https://claude.com/claude-code); guests need nothing else. Setup in the menu checks it."
    if [ "$1" = macos ]; then
      echo
      echo "The app is not signed. The first time: open it, then System Settings >"
      echo "Privacy & Security > Open Anyway. Or in Terminal:"
      echo "  xattr -dr com.apple.quarantine \"Spell Arena.app\""
      echo "Apple silicon Macs run the game with Rosetta 2 (macOS offers to install it)."
      echo "Hosting on an Intel Mac needs Node.js 18 or newer installed (https://nodejs.org)."
    fi
    if [ "$1" = windows ]; then
      echo
      echo "When Windows Firewall asks, allow Spell Arena on private networks (UDP 7777 and 7778)."
    fi
    echo
    echo "Bundled: Node.js (server/node, MIT license) and npm packages in server/app/node_modules,"
    echo "each with its own license file."
  } > "$2"
}

# The macOS preset is x86_64 (an arm64 export needs ETC2/ASTC textures, which the project does not
# import), but Godot ships a universal macOS template only: cut its x86_64 slice into a template
# zip of our own (the preset points at build/cache/macos_template_x86_64.zip).
mac_template() {
  local out="$OUT/cache/macos_template_x86_64.zip"
  [ -f "$out" ] && return
  local ver tdir tmp
  ver="$("$GODOT" --headless --version 2>/dev/null | tail -1 | cut -d. -f1-4)"
  for tdir in "${GODOT_TEMPLATES:-}" "$HOME/.local/share/godot/export_templates/$ver" \
      "$HOME/Library/Application Support/Godot/export_templates/$ver"; do
    [ -n "$tdir" ] && [ -f "$tdir/macos.zip" ] && break
  done
  [ -f "$tdir/macos.zip" ] || { echo "no macos.zip export template for Godot $ver" >&2; exit 1; }
  tmp="$(mktemp -d)"
  (cd "$tmp" && unzip -q "$tdir/macos.zip")
  local bin="$tmp/macos_template.app/Contents/MacOS"
  for kind in release debug; do
    python3 - "$bin/godot_macos_$kind.universal" "$bin/godot_macos_$kind.x86_64" <<'PY'
import struct, sys
src, dst = sys.argv[1], sys.argv[2]
with open(src, 'rb') as f:
    data = f.read()
magic, n = struct.unpack('>II', data[:8])
assert magic == 0xCAFEBABE, 'not a universal binary'
for i in range(n):
    cpu, sub, off, size, align = struct.unpack('>iiIII', data[8 + 20 * i: 28 + 20 * i])
    if cpu == 0x01000007:  # CPU_TYPE_X86_64
        open(dst, 'wb').write(data[off:off + size])
        break
else:
    sys.exit('no x86_64 slice')
PY
    chmod +x "$bin/godot_macos_$kind.x86_64"
    rm "$bin/godot_macos_$kind.universal"
  done
  mkdir -p "$(dirname "$out")"
  (cd "$tmp" && zip -qry "$out" macos_template.app)
  rm -rf "$tmp"
}

export_godot() {  # <preset> <output path>
  mkdir -p "$(dirname "$2")"
  local lock=(); [ -n "${GODOT_LOCK:-}" ] && lock=(flock "$GODOT_LOCK")
  "${lock[@]}" "$GODOT" --headless --path "$ROOT/game" --export-release "$1" "$2" 2>&1 | grep -vE '^\s*$' | tail -5
  [ -e "$2" ] || { echo "export of $1 failed" >&2; exit 1; }
}

for t in "${TARGETS[@]}"; do
  log "$t"
  dir="$OUT/$t/$NAME"
  rm -rf "$OUT/$t" && mkdir -p "$dir"
  case "$t" in
    linux)
      export_godot Linux "$dir/$NAME.x86_64"
      server="$dir/server" ;;
    windows)
      export_godot Windows "$dir/$NAME.exe"
      server="$dir/server" ;;
    macos)
      mac_template
      export_godot macOS "$OUT/$t/godot.zip"
      (cd "$dir" && unzip -q "$OUT/$t/godot.zip" && rm "$OUT/$t/godot.zip")
      app="$(find "$dir" -maxdepth 1 -name '*.app' | head -1)"
      server="$app/Contents/Resources/server" ;;
    *) echo "unknown platform $t (linux, windows, macos)" >&2; exit 1 ;;
  esac
  put_app "$t" "$server"
  put_node "$t" "$server"
  readme "$t" "$dir/README.txt"
  cp "$ROOT/game/assets/CREDITS.md" "$dir/CREDITS.md"
  zipf="$OUT/$NAME-$VERSION-$t.zip"
  rm -f "$zipf"
  (cd "$OUT/$t" && zip -qry "$zipf" "$NAME")
  echo "game: $(size "$dir") unpacked (server/app $(size "$server/app"), server/node $(size "$server/node"))"
  echo "zip:  $zipf ($(size "$zipf"))"
done
