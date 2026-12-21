#!/bin/sh
# Regenerates ConversationFeature's ACP harness icons from site/static/icon at
# the pinned coder/coder commit. --check rebuilds into a temporary directory
# and fails if the committed catalog differs from it.
set -eu
cd "$(dirname "$0")"
repo=${CODER_REPO:?set CODER_REPO to a coder/coder checkout that has the pin}
pin=5f61a045ab6c50b93603b520fea62f2911ac232a
out=../../Packages/CoderFeatures/Sources/ConversationFeature/Resources/HarnessIcons.xcassets

# Each icon with its dark-theme mode from site/src/theme/externalImages.ts.
# The app is always dark, so monochrome icons become white template images,
# blackWithColor swaps black and white fills, and the rest stay as they are.
icons="
claude fullcolor
openai-codex monochrome
gemini fullcolor
github-copilot whiteWithColor
opencode whiteWithColor
goose fullcolor
amp monochrome
aider fullcolor
cursor fullcolor
kiro whiteWithColor
auggie monochrome
charm-crush fullcolor
junie fullcolor
kilo-code blackWithColor
roo-code whiteWithColor
amazon-q fullcolor
devin monochrome
pi fullcolor
windsurf monochrome
zed monochrome
"

build() {
  dest=$1
  mkdir -p "$dest"
  printf '{"info":{"author":"xcode","version":1}}\n' > "$dest/Contents.json"
  echo "$icons" | while read -r name mode; do
    [ -n "$name" ] || continue
    set="$dest/harness-$name.imageset"
    mkdir -p "$set"
    # The files are 256 points; 16 keeps the compiled catalog small.
    git -C "$repo" show "$pin:site/static/icon/$name.svg" |
      perl -0pe 's/(<svg\b[^>]*?)width="256" height="256"/$1width="16" height="16"/ or die "no 256 size in '"$name"'\n"' > "$set/$name.svg"
    intent=
    case $mode in
      monochrome) intent=',"template-rendering-intent":"template"' ;;
      blackWithColor) perl -pi -e 's/fill="black"/fill="\0"/g; s/fill="white"/fill="black"/g; s/fill="\0"/fill="white"/g' "$set/$name.svg" ;;
    esac
    printf '{"images":[{"filename":"%s.svg","idiom":"universal"}],"info":{"author":"xcode","version":1},"properties":{"preserves-vector-representation":true%s}}\n' "$name" "$intent" > "$set/Contents.json"
  done
}

if [ "${1:-}" = "--check" ]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  build "$tmp/HarnessIcons.xcassets"
  diff -r "$tmp/HarnessIcons.xcassets" "$out"
  echo "harness icons match coder/coder $pin"
else
  rm -rf "$out"
  build "$out"
fi
