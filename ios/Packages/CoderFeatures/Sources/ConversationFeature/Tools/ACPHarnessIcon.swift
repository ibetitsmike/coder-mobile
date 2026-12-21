import Foundation

/// `acpHarnessIcon.ts:1-22`, in order. The patterns are lowercase and run
/// on ASCII-lowercased text, which is what JavaScript's non-Unicode `/i`
/// does: it never folds a non-ASCII character to an ASCII one, so `[^a-z0-9]`
/// still treats every non-ASCII character as a boundary. `ws` is JavaScript's
/// `\s`, which differs from Swift's (U+FEFF in, U+0085 out).
private let ws = #"\t\n\x{0B}\f\r \x{A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}\x{FEFF}"#
private let harnessIcons: [(regex: NSRegularExpression, icon: String)] = [
    ("claude", "claude"),
    ("codex", "openai-codex"),
    ("gemini", "gemini"),
    ("copilot", "github-copilot"),
    ("open[\(ws)_-]?code", "opencode"),
    ("goose", "goose"),
    ("(?:^|[^a-z0-9])amp(?:$|[^a-z0-9])", "amp"),
    ("aider", "aider"),
    ("cursor", "cursor"),
    ("kiro", "kiro"),
    ("auggie", "auggie"),
    ("crush", "charm-crush"),
    ("junie", "junie"),
    ("kilo", "kilo-code"),
    ("roo[\(ws)_-]?code", "roo-code"),
    ("amazon[\(ws)_-]?q", "amazon-q"),
    ("devin", "devin"),
    ("(?:^|[^a-z0-9])pi(?:$|[^a-z0-9])", "pi"),
    ("windsurf", "windsurf"),
    ("(?:^|[^a-z0-9])zed(?:$|[^a-z0-9])", "zed"),
].map { pattern, icon in
    // ICU, like JavaScript, matches code points, not grapheme clusters.
    (try! NSRegularExpression(pattern: pattern), icon)
}

/// `getACPHarnessIcon`: matches known clients by harness ID first, then by
/// display name. Returns the icon's name in `HarnessIcons.xcassets`, which
/// `tools/acpicons/build.sh` builds from `site/static/icon`.
func acpHarnessIcon(harnessID: String, displayName: String) -> String? {
    for value in [harnessID, displayName] {
        let folded = String(String.UnicodeScalarView(value.unicodeScalars.map { scalar in
            ("A"..."Z").contains(scalar) ? Unicode.Scalar(scalar.value + 32)! : scalar
        }))
        for (regex, icon) in harnessIcons {
            if regex.firstMatch(in: folded, range: NSRange(folded.startIndex..., in: folded)) != nil {
                return "harness-\(icon)"
            }
        }
    }
    return nil
}
