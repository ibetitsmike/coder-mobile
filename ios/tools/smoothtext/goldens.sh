#!/bin/sh
# Regenerates ConversationFeature's smooth streaming goldens from the pinned
# web engine. CODER_REPO (required) is a coder/coder checkout that has the
# pin; it is read through git objects only. --check fails if the committed
# goldens differ.
set -eu
cd "$(dirname "$0")"
: "${CODER_REPO:?set CODER_REPO to a coder/coder checkout that has the pin}"
node goldens.mjs
if [ "${1:-}" = "--check" ]; then
  git diff --exit-code -- ../../Packages/CoderFeatures/Tests/ConversationFeatureTests/SmoothTextGoldens
  echo "smooth text goldens match the pinned engine"
fi
