import SwiftUI

/// The dark theme tokens of the Coder web app as `/agents` uses them
/// (`site/src/index.css`, `.dark`), named after the web tokens. They replace
/// the handoff palette (DECISIONS.md O1). The app is dark only in version 1.
public enum CoderColor {
    public static let surfacePrimary = hex(0x09090B)
    public static let surfaceSecondary = hex(0x18181B)
    public static let surfaceTertiary = hex(0x27272A)
    public static let surfaceQuaternary = hex(0x3F3F46)
    public static let surfaceInvertPrimary = hex(0xE4E4E7)
    public static let border = hex(0x27272A)
    public static let borderSecondary = hex(0x3F3F46)
    public static let borderControl = hex(0x71717A)
    public static let contentPrimary = hex(0xFFFFFF)
    public static let contentSecondary = hex(0xA1A1AA)
    public static let contentDisabled = hex(0x3F3F46)
    public static let contentInvert = hex(0x09090B)
    /// Links and focus rings, the only hue in the chrome.
    public static let contentLink = hex(0x61A6FA)
    public static let success = hex(0x21C45D)
    public static let warning = hex(0xFDBA72)
    public static let destructive = hex(0xF87272)
    /// `git-added-bright`, `git-deleted-bright` and `git-merged-bright`.
    /// Merged pull requests are the one purple the web keeps.
    public static let gitAddedBright = hex(0x21C45D)
    public static let gitDeletedBright = hex(0xF87272)
    public static let gitMergedBright = hex(0xBF83FC)
    /// `git-added`, `git-deleted` and `git-modified` (`.dark`): the change
    /// letters of diff file headers (`utils/diffColors.ts`).
    public static let gitAdded = hex(0x85EFAC)
    public static let gitDeleted = hex(0xFCA6A6)
    public static let gitModified = hex(0xFDBA72)
    /// `surface-git-added` and `surface-git-deleted`: diff line backgrounds.
    public static let surfaceGitAdded = hex(0x1F2F1F)
    public static let surfaceGitDeleted = hex(0x382423)
    /// `surface-git-added-emphasis` and `surface-git-deleted-emphasis`: the
    /// changed words of a changed line (`diffsGitColors.ts`).
    public static let surfaceGitAddedEmphasis = hex(0x1F4F28)
    public static let surfaceGitDeletedEmphasis = hex(0x5F2F2E)
    /// `--diffs-bg-buffer` and `--diffs-bg-context-gutter` of `@pierre/diffs`
    /// in dark mode over the site's `--diffs-bg: hsl(var(--surface-primary))`:
    /// the stripes of a split row's missing side and its gutter. Both are
    /// `color-mix(in lab)` results (`DiffBufferColorTests`).
    public static let diffsBgBuffer = hex(0x1C1C1D)
    public static let diffsBgContextGutter = hex(0x131314)
    /// `StatusIndicator` tokens (`site/src/components/StatusIndicator/StatusIndicator.tsx:14-19`, `58-63`):
    /// `highlight-sky` is the pending text, the `surface-*` tones are the dot
    /// rings, which the app uses as the badge fill.
    public static let highlightSky = hex(0xA6E8F2)
    public static let borderWarning = hex(0xFDBA74)
    public static let surfaceGreen = hex(0x052E16)
    public static let surfaceSky = hex(0x0A2833)
    public static let surfaceGrey = hex(0x18181B)
    public static let surfaceOrange = hex(0x451507)
    public static let surfaceDestructive = hex(0x430A0A)

    /// Every token, so a test can check the palette.
    public static let all: [(name: String, color: Color)] = [
        ("surfacePrimary", surfacePrimary), ("surfaceSecondary", surfaceSecondary),
        ("surfaceTertiary", surfaceTertiary), ("surfaceQuaternary", surfaceQuaternary),
        ("surfaceInvertPrimary", surfaceInvertPrimary), ("border", border),
        ("borderSecondary", borderSecondary), ("borderControl", borderControl),
        ("contentPrimary", contentPrimary), ("contentSecondary", contentSecondary),
        ("contentDisabled", contentDisabled), ("contentInvert", contentInvert),
        ("contentLink", contentLink), ("success", success), ("warning", warning),
        ("destructive", destructive), ("gitAddedBright", gitAddedBright), ("gitDeletedBright", gitDeletedBright),
        ("gitMergedBright", gitMergedBright), ("gitAdded", gitAdded), ("gitDeleted", gitDeleted),
        ("gitModified", gitModified), ("surfaceGitAdded", surfaceGitAdded), ("surfaceGitDeleted", surfaceGitDeleted),
        ("surfaceGitAddedEmphasis", surfaceGitAddedEmphasis), ("surfaceGitDeletedEmphasis", surfaceGitDeletedEmphasis),
        ("diffsBgBuffer", diffsBgBuffer), ("diffsBgContextGutter", diffsBgContextGutter),
        ("highlightSky", highlightSky), ("borderWarning", borderWarning), ("surfaceGreen", surfaceGreen),
        ("surfaceSky", surfaceSky), ("surfaceGrey", surfaceGrey), ("surfaceOrange", surfaceOrange),
        ("surfaceDestructive", surfaceDestructive),
    ]

    private static func hex(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// Spacing, radius and size tokens (docs/09, Spacing, shape, material).
public enum CoderMetrics {
    public static let space4: CGFloat = 4
    public static let space8: CGFloat = 8
    public static let space12: CGFloat = 12
    public static let space16: CGFloat = 16
    public static let space20: CGFloat = 20
    public static let space24: CGFloat = 24
    public static let space32: CGFloat = 32
    public static let space40: CGFloat = 40

    public static let listMargin: CGFloat = 16
    public static let onboardingMargin: CGFloat = 24

    public static let cardRadius: CGFloat = 16
    public static let tileRadius: CGFloat = 8
    public static let tileSmallRadius: CGFloat = 6

    public static let touchTarget: CGFloat = 44
    public static let rowMinHeight: CGFloat = 56
    public static let tileSize: CGFloat = 36
    /// A project tile in a plain list or picker row, beside one line of text.
    public static let listTileSize: CGFloat = 28
    public static let avatarSize: CGFloat = 36
    public static let statusDot: CGFloat = 9
    public static let sendButton: CGFloat = 44
    /// The height of every control in a top bar, and the side of a round
    /// one: the iOS 26 toolbar's own glass buttons. It does not grow with
    /// Dynamic Type, as the system bar's do not; the controls show the
    /// large content viewer instead.
    public static let topBarControl: CGFloat = 44
    /// How far an avatar or the selected tab sits in from a top-bar
    /// control's edge.
    public static let topBarInset: CGFloat = 4
    /// An avatar inside a top-bar control.
    public static let topBarAvatar: CGFloat = topBarControl - 2 * topBarInset
}
