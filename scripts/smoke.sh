#!/usr/bin/env bash
# Drives the release build through `skradle ctl` and `skradle mcp` with sample data (docs/automation.md): pages, a dialog,
# typing, a file drop, what control mode must hold back, and no element without a name in any screenshot state. No window.
#   scripts/smoke.sh        (build first; about half a minute)
set -euo pipefail
. "$(dirname "$0")/env.sh"
cd "$ROOT"
bin=$(bin_path release); [ -f "$bin.exe" ] && bin="$bin.exe"
work=$(mktemp -d)
session="smoke-$$"
ctl() { "$bin" ctl --session "$session" "$@"; }
finish() { ctl stop >/dev/null 2>&1 || true; rm -rf "$work"; }
trap finish EXIT
fail() { echo "smoke: FAILED: $1" >&2; tail -n 25 "$2" >&2; exit 1; }

running=$(ctl start --sample) || exit 1
samples="${running#*files in }/samples"

cat > "$work/flows" <<END
click button:Launch
go mods
wait "9 of 13 on"
click "checkbox:Enable Damage Numbers"
wait "Turn on 1 mod"
click Cancel
wait "Turn on 1 mod" --gone
wait "9 of 13 on"
click "checkbox:Enable Damage Numbers"
click "Allow and turn on"
wait "10 of 13 on"
type hud --into "Search mods"
wait "1 of 13 shown"
type "" --into "Search mods" --replace
click "Code mods [WIP]"
wait "1 of 3 on"
click "checkbox:Enable Room timer"
wait "Turn on 1 mod"
click Cancel
wait "Turn on 1 mod" --gone
wait "1 of 3 on"
click "checkbox:Enable Room timer"
click "Allow and turn on"
wait "2 of 3 on"
click "Settings of Tea break"
click "checkbox:Show the clock"
click Save
wait "Settings saved"
click "checkbox:Enable Quiet doors"
wait "1 of 3 on"
click "Mods, 13"
wait "10 of 13 on"
drop "$samples/Fanfare.zip"
wait "11 of 14 on"
click "Add mods"
wait "Choose mod files"
choose "$samples/Fanfare.zip"
wait "12 of 15 on"
key Ctrl+2
wait --get Window.current --equals 2
go settings
click "checkbox:Show the Servers page"
go servers
click "radiobutton:Friends only"
click "More actions for Friends only"
wait "Copy address"
key Escape
wait "Copy address" --gone
click "button:Start"
wait --get ServerHost.state --equals running
go settings
wait "Can't be hidden"
go servers
click "button:Stop"
wait --get ServerHost.state --equals stopped
go settings
wait "Can't be hidden" --gone
go servers
key Ctrl+5
wait --get Window.current --equals 4
go home
click "Buy me a coffee"
grab --of "Buy me a coffee"
END
ctl script "$work/flows" > "$work/flows.out" || fail "a step did not work" "$work/flows.out"
grep -q "held-back: start the game" "$work/flows.out" || fail "Launch was not held back" "$work/flows.out"
grep -q "would-open: https://buymeacoffee" "$work/flows.out" || fail "the link was not held back" "$work/flows.out"

sed -n 's/.*shotNames:.* : \[\(.*\)\]$/\1/p' app/qml/Main.qml | tr -d '" ' | tr ',' '\n' |
  while IFS= read -r state; do printf 'state %s\nwait "[unnamed]" --gone --timeout 0\n' "$state"; done > "$work/states"
[ "$(wc -l < "$work/states")" -gt 100 ] || fail "no states found in Main.qml" "$work/states"
ctl script "$work/states" > "$work/states.out" || fail "a state has an element screen readers cannot name" "$work/states.out"
# Each warning with the step it came after, then what the app itself printed.
if awk '/^> /{step=$0} /^! qml-warning/{print step ": " $0; found=1} END{exit !found}' "$work/flows.out" "$work/states.out" >&2; then
  fail "QML warnings" "${running#*files in }/output.log"
fi

"$bin" mcp > "$work/mcp.out" <<'END'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"skradle_start","arguments":{"sample":true}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"skradle_run","arguments":{"script":"go mods\nwait \"9 of 13\""}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"skradle_grab","arguments":{"of":"Search mods"}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"skradle_stop","arguments":{}}}
END
[ "$(grep -c '"isError":false' "$work/mcp.out")" = 4 ] && grep -q '"mimeType":"image/png"' "$work/mcp.out" ||
  fail "the MCP server" "$work/mcp.out"
echo "smoke: ok"
