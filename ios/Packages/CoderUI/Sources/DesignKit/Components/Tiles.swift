import SwiftUI

/// The letter tile (`k-letter`, `k-tile`): a project without a drawable
/// icon (`ProjectIcon`), and other named things.
public struct LetterTile: View {
    let text: String
    let size: CGFloat

    public init(_ name: String, size: CGFloat = CoderMetrics.tileSize) {
        text = name.first.map { String($0).uppercased() } ?? "?"
        self.size = size
    }

    public var body: some View {
        Text(verbatim: text)
            .font(CoderTextStyle.rowTitle.font(size: size * 0.42))
            .foregroundStyle(CoderColor.contentPrimary)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: Self.radius(size), style: .continuous)
                    .fill(CoderColor.surfaceTertiary)
            )
            .accessibilityHidden(true)
    }

    static func radius(_ size: CGFloat) -> CGFloat {
        size >= 30 ? CoderMetrics.tileRadius : CoderMetrics.tileSmallRadius
    }
}

/// A user or group avatar (`k-avatar`): the picture once it loads, else
/// initials on the avatar color, or the group glyph.
public struct AvatarView: View {
    let initials: String
    let picture: String?
    let isGroup: Bool
    let size: CGFloat
    @Environment(\.remoteIcons) private var store

    public init(name: String, picture: String? = nil, isGroup: Bool = false, size: CGFloat = CoderMetrics.avatarSize) {
        initials = Initials.from(name)
        self.picture = picture
        self.isGroup = isGroup
        self.size = size
    }

    public var body: some View {
        content
            .frame(width: size, height: size)
            // The design's filled avatar in O1's neutral palette: a step
            // above the controls around it.
            .background(CoderColor.surfaceQuaternary)
            .clipShape(Circle())
            .accessibilityHidden(true)
            .task(id: picture) {
                if let picture { store?.load(picture) }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let picture, let image = store?.image(for: picture) {
            let share = Self.isIcon(picture) ? 0.62 : 1
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: Self.isIcon(picture) ? .fit : .fill)
                .frame(width: size * share, height: size * share)
        } else if isGroup {
            Image(systemName: "person.2.fill")
                .font(.system(size: size * 0.36))
                .foregroundStyle(CoderColor.contentSecondary)
        } else {
            Text(verbatim: initials)
                .font(CoderTextStyle.rowTitle.font(size: size * 0.38))
                // The circle does not grow, so the initials keep the size that
                // fits it; at larger text they turned into "…".
                .dynamicTypeSize(.large)
                .foregroundStyle(CoderColor.contentPrimary)
        }
    }

    /// A deployment's own icon or emoji, whose corners the circle would cut.
    static func isIcon(_ picture: String) -> Bool {
        guard let path = URL(string: picture)?.path() else { return false }
        return path.hasPrefix("/icon/") || path.hasPrefix("/emojis/")
    }
}

enum Initials {
    static func from(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" || $0 == "." })
        let letters = words.prefix(2).compactMap { $0.first }.map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }
}

/// A status capsule label (`k-badge`).
public struct CapsuleBadge: View {
    let text: String
    let color: Color
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(_ text: String, color: Color = CoderColor.contentSecondary) {
        self.text = text
        self.color = color
    }

    public var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // One line ran past the screen's edge ("Deletion pending");
            // wrapped, a rounded rectangle keeps the badge's shape.
            ViewThatFits(in: .horizontal) {
                badge(in: Capsule()).fixedSize()
                badge(in: RoundedRectangle(cornerRadius: CoderMetrics.space12, style: .continuous))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            badge(in: Capsule())
                // A squeezed badge breaks inside its words ("Manu" over "al").
                .fixedSize()
        }
    }

    private func badge(in shape: some InsettableShape) -> some View {
        Text(text)
            .coderTextStyle(.meta)
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(shape.strokeBorder(CoderColor.border))
    }
}

/// Uppercase monospaced section header (`k-label`), still a plain `Section` header.
public struct SectionLabel: View {
    let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        SeparatedText(text)
            .coderTextStyle(.label)
            .foregroundStyle(CoderColor.contentSecondary)
    }
}

/// The label over a group of one of the four places, over its card in the regular layout.
public struct PlaceSectionLabel: View {
    public static let insets = EdgeInsets(top: 8, leading: 18, bottom: 4, trailing: 18)
    let text: String
    @Environment(\.shellLayout) private var layout

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        if layout == .regular {
            Text(verbatim: text)
                .coderTextStyle(.callout, size: 14)
                .foregroundStyle(CoderColor.contentSecondary)
                .textCase(nil)
                .listRowInsets(Self.insets)
        } else {
            SectionLabel(text)
        }
    }
}

/// A `SectionLabel` with an accessory after it, such as a count or a
/// button; `pushesAccessory` sends the accessory to the trailing edge. At
/// accessibility sizes the accessory goes under the label: beside it one of
/// them broke inside a word ("CONNECT" over "ORS", "Follo" over "w").
public struct SectionLabelRow<Accessory: View>: View {
    let text: String
    let pushesAccessory: Bool
    let accessory: Accessory
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(_ text: String, pushesAccessory: Bool = false, @ViewBuilder accessory: () -> Accessory) {
        self.text = text
        self.pushesAccessory = pushesAccessory
        self.accessory = accessory()
    }

    public var body: some View {
        let stacks = dynamicTypeSize.isAccessibilitySize
        let layout = stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space4))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space8))
        layout {
            SectionLabel(text)
            if pushesAccessory, !stacks { Spacer(minLength: 0) }
            accessory
        }
    }
}
