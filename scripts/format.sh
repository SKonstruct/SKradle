#!/usr/bin/env bash
# Formats every source file in place: Rust (cargo fmt), C++ (clang-format), QML (qmlformat). check.sh verifies Rust only.
#   scripts/format.sh
set -euo pipefail
here=$(dirname "$0")
. "$here/env.sh"
cd "$ROOT"
cargo fmt --all
find app -type f \( -name '*.cpp' -o -name '*.h' \) -print0 | xargs -0 clang-format -i
QMLFORMAT=$(dirname "$QMAKE")/qmlformat
find app -type f -name '*.qml' -print0 | xargs -0 -n 20 "$QMLFORMAT" -i
echo "formatted"
