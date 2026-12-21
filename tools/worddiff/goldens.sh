#!/bin/sh
# Regenerates DiffKit's word emphasis and row order goldens and
# both file type tables from package-lock.json. --check fails if the
# committed files differ from them.
set -eu
cd "$(dirname "$0")"
npm ci --no-audit --no-fund --silent
node goldens.mjs
if [ "${1:-}" = "--check" ]; then
  git diff --exit-code -- ../../ios/Packages/CoderUI/Tests/DiffKitTests/WordDiffGoldens ../../ios/Packages/CoderUI/Sources/DiffKit/PierreFiletypes.swift ../../android/app/src/main/assets/filetypes.json
  echo "word diff goldens match the lockfile"
fi
