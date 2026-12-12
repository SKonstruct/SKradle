#!/usr/bin/env bash
# Formats every source file in place: Rust (cargo fmt), C++ (clang-format), QML (qmlformat). check.sh verifies Rust only.
#   scripts/format.sh
set -euo pipefail
here=$(dirname "$0")
. "$here/env.sh"
cd "$ROOT"
cargo fmt --all
# rust_strings.cpp is generated (app/i18n/rust_strings.py) and CI compares it byte for byte.
find app -type f \( -name '*.cpp' -o -name '*.h' \) ! -name rust_strings.cpp -print0 | xargs -0 clang-format -i
QMLFORMAT=$(dirname "$QMAKE")/qmlformat
find app -type f -name '*.qml' -print0 | xargs -0 -n 20 "$QMLFORMAT" -i
echo "formatted"
