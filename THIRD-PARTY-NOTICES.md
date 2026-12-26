# Third-party notices

Coder Mobile is licensed under the GNU Affero General Public License v3.0
(see `LICENSE`), the same license as coder/coder. It includes or is built
with the following third-party material.

## Fonts

- **Geist and Geist Mono** (`ios/Packages/CoderUI/Sources/DesignKit/Resources/Fonts/Geist*.ttf`),
  copyright Vercel in collaboration with basement.studio, under the SIL Open
  Font License 1.1. The license text is in `Geist-OFL.txt` next to the
  font files.
- **Brand fonts.** The Coder brand faces (Lay Grotesk and FT System Mono)
  are commercial fonts. Their files are not covered by the app's AGPL license.
  Exclude them from public source exports. When a font file is absent, the
  app falls back to Geist (display and UI text) or Geist Mono (labels and code).

## Bundled JavaScript

- **mermaid** and its dependencies, including DOMPurify, bundled in
  DiagramKit. Their copyright notices and licenses are in
  `shared/rendering/assets/mermaid/NOTICE`.
- **shiki** and the TextMate grammars it uses, bundled in HighlightKit.
  Their copyright notices and licenses are in
  `shared/rendering/assets/shiki/NOTICE`.
- **remend**, bundled in MarkdownKit. Its copyright notice and license are in
  `shared/rendering/assets/remend/LICENSE`.

## Data

- **Emojibase** (`emojibase-data` 17.0.0, en), copyright Miles Johnson, under
  the MIT License. `ios/tools/emoji/build_emoji_data.py` turns its emoji names,
  tags and groups into
  `ios/Packages/CoderFeatures/Sources/ProjectsFeature/Resources/EmojiPickerData.json`.

## Android

See the [Android guide](android/README.md) for bundled licenses and notices.

## Swift packages

From `Package.resolved`:

| Package | Version | License |
| --- | --- | --- |
| [swift-markdown](https://github.com/swiftlang/swift-markdown) | 0.9.0 | Apache-2.0 |
| [swift-cmark](https://github.com/swiftlang/swift-cmark) | 0.9.0 | BSD-2-Clause (see its `COPYING`) |
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) | 1.11.2 | MIT |
| [swift-argument-parser](https://github.com/apple/swift-argument-parser) | 1.8.2 | Apache-2.0 |

## Material from coder/coder

coder/coder is AGPL-3.0.

- **ACP harness icons** (`ios/Packages/CoderFeatures/Sources/ConversationFeature/Resources/HarnessIcons.xcassets`)
  are copied from `site/static/icon` by `ios/tools/acpicons/build.sh`. The logos
  are trademarks of their owners. `ios/tools/acpicons/NOTICE.md` lists each
  icon's source.
- **Built-in icons** (`ios/Packages/CoderCore/Sources/CoderDemo/BuiltinIcons/icon`)
  are copied from `site/static/icon` by `ios/tools/emoji/build_emoji_data.py`
  for the demo. The logos are trademarks of their owners.
- **Notification chime** (`ios/CoderApp/CoderApp/Sounds/chime.caf`) is
  converted from `site/static/chime.mp3`.
- **Reference snapshots** (`handoff/reference/snapshots`) are copies of
  coder/coder source files at the pinned commit.
