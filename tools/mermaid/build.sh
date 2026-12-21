#!/bin/sh
# Regenerates DiagramKit's mermaid resources from package-lock.json.
# --check rebuilds into a temporary directory and fails if the committed
# resources differ from it.
set -eu
cd "$(dirname "$0")"
out=../../shared/rendering/assets/mermaid
npm ci --no-audit --no-fund --silent
if [ "${1:-}" = "--check" ]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  node build.mjs "$tmp/mermaid"
  diff -r "$tmp/mermaid" "$out"
  echo "mermaid resources match the lockfile"
else
  node build.mjs "$out"
fi
