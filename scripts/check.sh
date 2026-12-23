#!/usr/bin/env bash
# The whole verification pass, once: format, clippy (warnings are errors), all tests, then on a release build the
# self-test in both motion modes and, next to it, the control-mode smoke test. Run it after a batch of changes, not after each one.
#   scripts/check.sh
set -euo pipefail
here=$(dirname "$0")
. "$here/env.sh"
cd "$ROOT"
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
"$here/test.sh" all
"$here/build.sh" --release
"$here/smoke.sh" &
smoke=$!
"$here/selftest.sh" --release || { wait "$smoke" || true; exit 1; }
wait "$smoke"
echo "all checks passed"
