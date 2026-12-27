# Per-machine settings from config/machine.json (role, skipped modules, NAS).
# Source it; machine_json may be preset to another file (tests do this).
# shellcheck shell=bash

machine_lib_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
if [[ -z ${machine_json:-} ]]; then
  machine_json="$machine_lib_dir/../../config/machine.json"
  [[ -f $machine_json ]] || machine_json="$machine_lib_dir/../../config/machine.example.json"
fi

# machine_get KEY.PATH [DEFAULT]: print a value; lists print one item per line.
machine_get() {
  python3 - "$machine_json" "$1" "${2-}" <<'PY'
import json, sys
path, key, default = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    value = json.load(open(path))
    for part in key.split("."):
        value = value[part]
except (OSError, KeyError, TypeError, ValueError):
    print(default)
    sys.exit(0)
if isinstance(value, list):
    print("\n".join(str(v) for v in value))
elif isinstance(value, bool):
    print("true" if value else "false")
else:
    print(value)
PY
}

machine_role() { machine_get role server; }

# module_enabled NAME: false when NAME is in the machine's skip list.
module_enabled() {
  local skipped
  while IFS= read -r skipped; do
    [[ -n $skipped && $skipped == "$1" ]] && return 1
  done < <(machine_get skip)
  return 0
}
