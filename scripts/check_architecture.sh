#!/usr/bin/env bash
set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root_dir="${ARCHITECTURE_ROOT:-$(cd "$script_dir/.." && pwd)}"
args=(--root "$root_dir" --architecture)
policy="$root_dir/scripts/architecture/legacy-ai-policy.json"
if [[ "$root_dir" == "$(cd "$script_dir/.." && pwd)" || -f "$policy" ]]; then
  args+=(--legacy-policy "$policy")
fi
python3 "$script_dir/check_dart_graph.py" "${args[@]}"
