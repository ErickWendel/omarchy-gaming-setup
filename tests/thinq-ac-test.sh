#!/usr/bin/env bash
# LG air conditioner component: install copies the helper and widget and
# enables the widget once; check fails before install and passes after.
set -euo pipefail

repo_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
script="$repo_dir/components/thinq-ac/thinq-ac.sh"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$root/bin"
cat >"$root/bin/omarchy" <<STUB
#!/usr/bin/env bash
case "\$1 \$2" in
  "plugin list") if [[ -e "$root/plugin-on" ]]; then echo '[{"id":"erickwendel.thinq-ac","enabled":true}]'; else echo '[]'; fi ;;
  "plugin enable") touch "$root/plugin-on"; echo "\$3 \$4" >>"$root/enable-calls" ;;
esac
STUB
chmod +x "$root"/bin/*
export THINQ_OMARCHY="$root/bin/omarchy" THINQ_SHELL=true \
  THINQ_HELPER_DST="$root/home/bin/omarchy-thinq" \
  THINQ_PLUGIN_DST="$root/home/plugins/erickwendel.thinq-ac" \
  THINQ_CONFIG="$root/home/config/omarchy-thinq/config.json"

"$script" check >/dev/null && fail "check passed before install"
"$script" dry-run | grep -q 'omarchy-thinq setup' || fail "dry-run does not mention setup"
"$script" install >/dev/null
[[ -x $THINQ_HELPER_DST ]] || fail "helper not installed"
[[ -f $THINQ_PLUGIN_DST/BarWidget.qml && -f $THINQ_PLUGIN_DST/i18n/pt-BR.json ]] || fail "widget not installed"
[[ $(cat "$root/enable-calls") == "erickwendel.thinq-ac right" ]] || fail "widget not enabled on the right"
"$script" check >/dev/null || fail "check failed after install"
"$script" install >/dev/null
[[ $(wc -l <"$root/enable-calls") -eq 1 ]] || fail "second install enabled the widget again"
THINQ_PLUGIN_DST="$root/home/plugins/other" "$script" install >/dev/null 2>&1 && fail "installed into a foreign folder"

# The helper reports a missing account as JSON the widget can read.
out=$(XDG_CONFIG_HOME="$root/empty" "$THINQ_HELPER_DST" status || true)
[[ $(jq -r .error <<<"$out") == not-configured ]] || fail "unconfigured status: $out"
echo "thinq-ac: ok"
