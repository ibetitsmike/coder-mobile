#!/bin/sh
# Regenerates HighlightKit's shiki resources and the Android remend bundle
# from package-lock.json. --check rebuilds into a temporary directory and
# fails if the committed resources differ from it.
set -eu
cd "$(dirname "$0")"
out=../../shared/rendering/assets/shiki
remend=../../android/app/src/main/assets/remend
npm ci --no-audit --no-fund --silent
if [ "${1:-}" = "--check" ]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  node build.mjs "$tmp/shiki"
  node remend.mjs "$tmp/remend"
  diff -r "$tmp/shiki" "$out"
  diff -r "$tmp/remend" "$remend"
  echo "shiki and remend resources match the lockfile"
else
  node build.mjs "$out"
  node remend.mjs "$remend"
fi
