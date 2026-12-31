import CoderModels
import SwiftUI

extension View {
    /// Glass behind a top-bar control the system toolbar does not draw, at
    /// the system's height (`CoderMetrics.topBarControl`). The control keeps
    /// its size: `RegularBarLayout` shrinks only the query beside it.
    public func topBarGlass<S: Shape>(in shape: S) -> some View {
        fixedSize()
            .frame(minWidth: CoderMetrics.topBarControl, minHeight: CoderMetrics.topBarControl)
            .contentShape([.interaction, .hoverEffect], shape)
            .glassEffect(.regular.interactive(), in: shape)
    }
}

/// Who is signed in and how to open the account and deployment switcher.
/// The shell sets it once; every tab root's account button reads it.
public struct AccountButtonContext {
    public let name: String
    public let host: String
    public let picture: String?
    /// AI spend or the workspace quota is near or over its limit; `.picture`
    /// marks it (DECISIONS O19).
    public let isNearLimit: Bool
    public let open: @MainActor () -> Void

    public init(name: String, host: String, picture: String? = nil, isNearLimit: Bool = false, open: @escaping @MainActor () -> Void) {
        self.name = name
        self.host = host
        self.picture = picture
        self.isNearLimit = isNearLimit
        self.open = open
    }
}

extension EnvironmentValues {
    @Entry public var accountButton: AccountButtonContext?
}

/// The account button on every tab root: the avatar, the account's badge
/// ("Demo") and, where the bar has room and there is no badge, the
/// deployment's host. It opens the shell's account switcher. Draws nothing
/// outside a shell.
public struct AccountButton: View {
    public enum Detail: Sendable {
        /// The avatar, or the badge in its place, for `PageHeader`.
        case picture
        /// The avatar alone, where the bar row is shared with the status bar.
        case avatar
        case badge
        /// The badge, or the host when there is no badge.
        case host
    }

    let detail: Detail
    /// Draws its own glass, for a bar the system does not draw.
    let drawsGlass: Bool
    @Environment(\.accountButton) private var context
    @Environment(\.accountBadge) private var badge

    public init(detail: Detail = .badge, drawsGlass: Bool = false) {
        self.detail = detail
        self.drawsGlass = drawsGlass
    }

    public var body: some View {
        if let context {
#if DEBUG
            let _ = StreamPerfSpans.count("body.AccountButton")
#endif
            Button(action: context.open) {
                HStack(spacing: CoderMetrics.space8) {
                    if detail != .picture || badge == nil {
                        AvatarView(name: context.name, picture: context.picture, size: CoderMetrics.topBarAvatar)
                    }
                    if detail != .avatar { AccountBadge() }
                    if detail == .host, badge == nil {
                        Text(verbatim: context.host)
                            .coderTextStyle(.code, size: 14)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, drawsGlass ? CoderMetrics.topBarInset : 0)
                .padding(.trailing, hasText ? CoderMetrics.space12 : (drawsGlass ? CoderMetrics.topBarInset : 0))
                .modifier(Glass(isOn: drawsGlass))
                .overlay(alignment: .topTrailing) {
                    if marksLimit { LimitMark().offset(x: 5, y: -5) }
                }
                .frame(minWidth: detail == .picture ? CoderMetrics.touchTarget : nil, minHeight: detail == .picture ? CoderMetrics.touchTarget : nil)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A button reports its minimum width as its glass's, so without
            // this a crowded bar drew the avatar over the sidebar toggle.
            .fixedSize()
            .accessibilityLabel(DK.string("account.button"))
            // The label replaces the button's content, badge included.
            .accessibilityValue(Text(verbatim: [badge ?? context.host, marksLimit ? DK.string("account.nearLimit") : nil]
                .compactMap(\.self).joined(separator: ", ")))
            .accessibilityShowsLargeContentViewer {
                Label(DK.string("account.button"), systemImage: "person.crop.circle")
            }
        }
    }

    private var marksLimit: Bool { detail == .picture && context?.isNearLimit == true }

    private var hasText: Bool {
        switch detail {
        case .avatar, .picture: false
        case .badge: badge != nil
        case .host: true
        }
    }

    private struct LimitMark: View {
        var body: some View {
            Text(verbatim: "!")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 16, height: 16)
                .background(Circle().fill(CoderColor.warning))
        }
    }

    private struct Glass: ViewModifier {
        let isOn: Bool

        func body(content: Content) -> some View {
            if isOn { content.topBarGlass(in: Capsule()) } else { content }
        }
    }
}
