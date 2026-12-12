#!/bin/sh
# Checks that game/scripts/spell_rules.gd (the host's fallback copy of the spell rules)
# gives the same result as public/js/spell-schema.js on 300 random spells and enchantments.
# Run it after a change to spell-schema.js. Needs node, python3 and Godot.
G=${GODOT:-/opt/godot/Godot_v4.6.1-stable_linux.x86_64}
cd "$(dirname "$0")/.." || exit 1
D=$(mktemp -d)
node tools/spell_rules_check/gen.mjs "$D" || exit 1
SPELL_RULES_DIR="$D" "$G" --headless --path . --script tools/spell_rules_check/compare.gd > /dev/null 2>&1
python3 tools/spell_rules_check/diff.py "$D"; R=$?
rm -rf "$D"
exit $R
