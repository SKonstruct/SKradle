#!/usr/bin/env bash
# Drives a separate, off-screen SKradle by commands (docs/automation.md): builds the release binary when starting, then
# runs `skradle ctl`. `scripts/ctl.sh mcp` is the MCP server .mcp.json registers.
#   scripts/ctl.sh start --sample ; scripts/ctl.sh snapshot ; scripts/ctl.sh click "Mods" ; scripts/ctl.sh stop
set -euo pipefail
. "$(dirname "$0")/env.sh"
bin=$(bin_path release)
case " $* " in
  *" start "*) (cd "$ROOT" && cargo build -q -p skradle-app --release 2>/dev/null) || { echo "ctl.sh: the build failed; run scripts/build.sh --release" >&2; exit 1; } ;;
esac
# A binary from before control mode would open a normal window instead.
if [ ! "$bin" -nt "$ROOT/app/src/control/mod.rs" ]; then
  echo "ctl.sh: build first: scripts/build.sh --release" >&2
  exit 1
fi
if [ "${1:-}" = mcp ]; then exec "$bin" mcp; fi
exec "$bin" ctl "$@"
