#!/usr/bin/env bash
# Compiles assets/shaders/*.frag into the .qsb files next to them, which are committed: neither the build nor the app needs
# Qt's shader tools. Run it after changing a shader. Use the qsb of the oldest Qt supported (6.8): a newer Qt reads its
# files, an older one may not read a newer file.
#   QSB=<path to qsb 6.8> scripts/shaders.sh
#   (uvx --from aqtinstall aqt install-qt mac desktop 6.8.3 clang_64 -m qtshadertools --archives qtbase qtshadertools)
set -euo pipefail
cd "$(dirname "$0")/../assets/shaders"
qsb=${QSB:-$(command -v qsb || true)}
[ -n "$qsb" ] || { echo "scripts/shaders.sh: no qsb found; set QSB (see the top of this file)" >&2; exit 1; }
for f in *.frag; do
  "$qsb" --qt6 -o "$f.qsb" "$f"
  echo "$f.qsb"
done
