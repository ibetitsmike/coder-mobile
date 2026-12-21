import SwiftUI

/// Opens the Workspaces tab, the web's `/workspaces`. The app injects it
/// because that screen lives in another module.
public struct OpenWorkspacesAction: Sendable {
    let open: @MainActor @Sendable () -> Void

    public init(_ open: @escaping @MainActor @Sendable () -> Void) {
        self.open = open
    }
}

extension EnvironmentValues {
    @Entry public var openWorkspaces: OpenWorkspacesAction?
}

/// `ErrorAlert` (`components/Alert/ErrorAlert.tsx:12-41`): the message as
/// the title, the detail under it, "Go to workspaces" on a 403, then the
/// caller's actions.
public struct ErrorAlertBox<Actions: View>: View {
    let message: String
    let detail: String?
    let showsWorkspacesLink: Bool
    let clampsDetail: Bool
    let actions: Actions
    @Environment(\.openWorkspaces) private var openWorkspaces
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isExpanded = false
    @State private var fullDetailHeight: CGFloat = 0
    @State private var clampedDetailHeight: CGFloat = 0

    /// - Parameter clampsDetail: at accessibility sizes, show the detail's
    ///   first three lines with More, for a box in a fixed region such as a top
    ///   bar, where the whole detail would leave little of the screen.
    public init(
        message: String,
        detail: String?,
        showsWorkspacesLink: Bool,
        clampsDetail: Bool = false,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.message = message
        self.detail = detail
        self.showsWorkspacesLink = showsWorkspacesLink
        self.clampsDetail = clampsDetail
        self.actions = actions()
    }

    private var clamps: Bool { clampsDetail && dynamicTypeSize.isAccessibilitySize }

    public var body: some View {
        CardIconStack {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(CoderColor.destructive)
                .accessibilityHidden(true)
        } content: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: message)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                if let detail {
                    if clamps {
                        clampedDetail(detail)
                    } else {
                        detailText(detail)
                    }
                }
                if showsWorkspacesLink, let openWorkspaces {
                    Button(DK.string("errorAlert.workspaces")) { openWorkspaces.open() }
                        .buttonStyle(.plain)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentLink)
                        .frame(minHeight: CoderMetrics.touchTarget)
                }
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .cardChrome(border: CoderColor.destructive.opacity(0.5))
        .fixedSize(horizontal: false, vertical: clamps)
    }

    private func detailText(_ detail: String) -> some View {
        Text(verbatim: detail)
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentSecondary)
    }

    @ViewBuilder
    private func clampedDetail(_ detail: String) -> some View {
        detailText(detail)
            .lineLimit(isExpanded ? nil : 3)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { clampedDetailHeight = $0 }
            .background(alignment: .top) {
                // The whole detail, measured to tell whether More has more.
                detailText(detail)
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullDetailHeight = $0 }
                    .accessibilityHidden(true)
            }
        if isExpanded || fullDetailHeight > clampedDetailHeight + 1 {
            Button(DK.string(isExpanded ? "errorAlert.less" : "errorAlert.more")) {
                withAnimation(.snappy) { isExpanded.toggle() }
            }
            .buttonStyle(.plain)
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentLink)
            .frame(minHeight: CoderMetrics.touchTarget)
        }
    }
}
