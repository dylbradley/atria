#!/usr/bin/env bash
# Copies the source of the programs to examples/, which is what people get who install atria. Blood leaves
# every folder with a package.blood of its own out of an install, so the copies go without. Edit the ones in
# programs/, then run this. tools/check.sh fails if you forget.
set -euo pipefail
cd "$(dirname "$0")/.."
rm -f examples/*/*.blood
for file in programs/*/*.blood; do
  [ "$(basename "$file")" = package.blood ] && continue
  to=examples/${file#programs/}
  mkdir -p "$(dirname "$to")"
  cp "$file" "$to"
done
