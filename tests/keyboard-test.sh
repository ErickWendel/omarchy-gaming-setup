#!/usr/bin/env bash
# Keyboard component: the accent table is current, compiles, maps only the
# PT/ES/EN accents, and install is idempotent and keeps the include last.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
dir="$repo_dir/components/keyboard"
test_root=$(mktemp -d)
trap 'rm -rf -- "$test_root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

python3 "$dir/generate_accents.py" | cmp -s - "$dir/accents.XCompose" ||
  fail "accents.XCompose is stale; run generate_accents.py > accents.XCompose"

# Resolve each sequence through libxkbcommon when it is available.
compiled="$test_root/compiled"
if [[ -x /usr/lib/xkbcommon/xkbcli-compile-compose ]]; then
  /usr/lib/xkbcommon/xkbcli-compile-compose --file "$dir/accents.XCompose" --locale en_US.UTF-8 \
    >"$compiled" 2>/dev/null || fail "accents.XCompose does not compile"
else
  cp "$dir/accents.XCompose" "$compiled"
fi
expect() {
  local line
  line=$(grep -F -m1 "<$1> <$2> :" "$compiled") || fail "<$1> <$2> is not defined"
  [[ $line == *" $3" || $line == *" $3 "* ]] || fail "<$1> <$2> should type $3, got: $line"
}
expect dead_acute a '"á"'; expect dead_acute E '"É"'; expect dead_acute c '"ç"'; expect dead_acute C '"Ç"'
expect dead_acute s "\"'s\""; expect dead_acute t "\"'t\""; expect dead_acute space "\"'\""
expect dead_acute dead_acute "\"''\""
expect dead_grave a '"à"'; expect dead_grave e '"`e"'; expect dead_grave dead_grave '"``"'
expect dead_circumflex o '"ô"'; expect dead_circumflex i '"^i"'
expect dead_tilde a '"ã"'; expect dead_tilde N '"Ñ"'; expect dead_tilde slash '"~/"'
expect dead_diaeresis u '"ü"'; expect dead_diaeresis a '"\"a"'; expect dead_diaeresis o '"\"o"'

# Install into a fake home.
home="$test_root/home"
mkdir -p "$home/.config/hypr"
echo 'require("hypr.input")' >"$home/.config/hypr/hyprland.lua"
printf 'include "%%L"\n<dead_acute> <c> : "ç"\n' >"$home/.XCompose"
export KEYBOARD_HOME="$home"
"$dir/keyboard.sh" check >/dev/null && fail "check passed before install"
"$dir/keyboard.sh" dry-run >/dev/null
[[ ! -e $home/.config/hypr/keyboard.lua ]] || fail "dry-run installed files"
"$dir/keyboard.sh" install >/dev/null || fail "install failed"
echo '<Multi_key> <x> : "x"' >>"$home/.XCompose"   # something appended later
"$dir/keyboard.sh" check >/dev/null && fail "check passed with the include no longer last"
"$dir/keyboard.sh" install >/dev/null || fail "reinstall failed"
include="include \"$home/.config/omarchy-gaming-setup/accents.XCompose\""
[[ $(grep -Fxc "$include" "$home/.XCompose") == 1 ]] || fail "include duplicated"
[[ $(tail -n1 "$home/.XCompose") == "$include" ]] || fail "include is not last"
grep -Fxq '<Multi_key> <x> : "x"' "$home/.XCompose" || fail "user line lost"
[[ $(grep -Fxc 'require("hypr.keyboard")' "$home/.config/hypr/hyprland.lua") == 1 ]] || fail "require duplicated"
"$dir/keyboard.sh" check >/dev/null || fail "check failed after install"
echo "keyboard tests passed"
