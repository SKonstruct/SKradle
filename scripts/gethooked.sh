#!/usr/bin/env bash
# Builds gethooked from the sibling checkout and installs it where SKradle looks for it
# (<data dir>/SKradle/gethooked/gethooked.jar), so a change can be tried without a release. SKradle never replaces a jar
# installed this way: delete it to go back to the released one.
#   scripts/gethooked.sh [--dest DIR]
# GETHOOKED_DIR points at another checkout (default: ../gethooked). Needs JDK 24+ on JAVA_HOME or PATH.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
src=${GETHOOKED_DIR:-$root/../gethooked}
case "$(uname -s)" in
  Darwin) data="$HOME/Library/Application Support" ;;
  MINGW* | MSYS* | CYGWIN*) data=${APPDATA:?APPDATA is not set} ;;
  *) data=${XDG_DATA_HOME:-$HOME/.local/share} ;;
esac
dest="$data/SKradle/gethooked"
[ "${1:-}" != --dest ] || dest=${2:?--dest needs a folder}
"$src/loader/build.sh"
mkdir -p "$dest"
cp "$src/loader/out/gethooked.jar" "$dest/gethooked.jar"
rm -f "$dest/gethooked.json"
echo "gethooked $(cat "$src/VERSION"): installed in $dest"
