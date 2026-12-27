#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
script="$repo_dir/components/last-session/last-session.sh"
test_root=$(mktemp -d)
trap 'rm -rf -- "$test_root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# A local repository stands in for the plugin's GitHub repository: the pinned
# commit, then a newer one that install must not follow.
remote="$test_root/remote"
git init -q "$remote"
git -C "$remote" -c user.name=t -c user.email=t@t commit -q --allow-empty -m pinned
pinned=$(git -C "$remote" rev-parse HEAD)
git -C "$remote" -c user.name=t -c user.email=t@t commit -q --allow-empty -m newer

# Fake omarchy: plugin add clones the local repository, enable and list use a
# flag file, and every call is logged.
fake_bin="$test_root/bin"
mkdir -p "$fake_bin"
cat >"$fake_bin/omarchy" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$OMARCHY_LOG"
case "$1 $2" in
  "plugin add") git clone -q "$FAKE_REMOTE" "$LAST_SESSION_PLUGIN_DIR" ;;
  "plugin enable") : >"$FAKE_ENABLED" ;;
  "plugin list")
    enabled=false; [[ -e $FAKE_ENABLED ]] && enabled=true
    printf '[{"id":"io.github.asmyshlyaev177.last-session","enabled":%s}]\n' "$enabled" ;;
  *) exit 2 ;;
esac
FAKE
chmod +x "$fake_bin/omarchy"

export PATH="$fake_bin:$PATH"
export OMARCHY_LOG="$test_root/omarchy.log"
export FAKE_REMOTE="$remote"
export FAKE_ENABLED="$test_root/enabled"
export LAST_SESSION_COMMIT="$pinned"
export LAST_SESSION_PLUGIN_DIR="$test_root/plugins/io.github.asmyshlyaev177.last-session"
export LAST_SESSION_SNAPSHOT="$test_root/state/session.json"
: >"$OMARCHY_LOG"

output=$("$script" check) && fail "check passed before install"
grep -q 'FAIL last-session: plugin not installed' <<<"$output" || fail "missing plugin not reported"
grep -q 'FAIL last-session: plugin not enabled' <<<"$output" || fail "disabled plugin not reported"

# dry-run describes the change and makes none.
output=$("$script" dry-run)
grep -q "pin it to" <<<"$output" || fail "dry-run did not describe the install"
[[ ! -e $LAST_SESSION_PLUGIN_DIR ]] || fail "dry-run added the plugin"
grep -q 'plugin add' "$OMARCHY_LOG" && fail "dry-run called plugin add"

# Install adds through omarchy, pins the reviewed commit rather than the
# newest one, and enables the plugin. No snapshot yet is not a failure.
output=$("$script" install) || fail "install failed: $output"
[[ $(git -C "$LAST_SESSION_PLUGIN_DIR" rev-parse HEAD) == "$pinned" ]] || fail "plugin not at the pinned commit"
grep -q 'plugin enable io.github.asmyshlyaev177.last-session' "$OMARCHY_LOG" || fail "plugin not enabled"
grep -q 'INFO last-session: no snapshot yet' <<<"$output" || fail "missing snapshot not reported as info"

# A rerun changes nothing.
: >"$OMARCHY_LOG"
"$script" install >/dev/null || fail "second install failed"
grep -qE 'plugin (add|enable)' "$OMARCHY_LOG" && fail "second install added or enabled again"

# omarchy plugin update moves it off the pin: check fails, install restores it.
git -C "$LAST_SESSION_PLUGIN_DIR" -c advice.detachedHead=false checkout -q origin/HEAD
output=$("$script" check) && fail "check passed off the pinned commit"
grep -q 'plugin not at' <<<"$output" || fail "drift not reported"
"$script" install >/dev/null || fail "install did not restore the pin"
[[ $(git -C "$LAST_SESSION_PLUGIN_DIR" rev-parse HEAD) == "$pinned" ]] || fail "pin not restored"

mkdir -p "$(dirname "$LAST_SESSION_SNAPSHOT")"; echo '{}' >"$LAST_SESSION_SNAPSHOT"
output=$("$script" check) || fail "check failed after install: $output"
grep -q 'OK   last-session: snapshot saved' <<<"$output" || fail "snapshot not reported"

echo "last-session tests passed"
