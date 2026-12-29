#!/usr/bin/env bash
# Builds skloader from the sibling checkout and installs it where SKradle looks for it
# (<data dir>/SKradle/skloader/skloader.jar), so a change can be tried without a release. SKradle never replaces a jar
# installed this way: delete it to go back to the released one.
#   scripts/skloader.sh [--dest DIR]
# SKLOADER_DIR points at another checkout (default: ../skloader). Needs JDK 24+ on JAVA_HOME or PATH.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
src=${SKLOADER_DIR:-$root/../skloader}
case "$(uname -s)" in
  Darwin) data="$HOME/Library/Application Support" ;;
  MINGW* | MSYS* | CYGWIN*) data=${APPDATA:?APPDATA is not set} ;;
  *) data=${XDG_DATA_HOME:-$HOME/.local/share} ;;
esac
dest="$data/SKradle/skloader"
[ "${1:-}" != --dest ] || dest=${2:?--dest needs a folder}
"$src/build.sh"
mkdir -p "$dest"
cp "$src/out/skloader.jar" "$dest/skloader.jar"
rm -f "$dest/skloader.json"
echo "skloader $(cat "$src/VERSION"): installed in $dest"
