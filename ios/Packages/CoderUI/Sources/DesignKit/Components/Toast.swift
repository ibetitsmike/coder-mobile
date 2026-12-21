import SwiftUI

/// A transient message: the web's sonner toasts (docs/12 deviation, no
/// system equivalent).
public struct CoderToast: Identifiable, Equatable, Sendable {
    public enum Style: Sendable { case info, success, warning, error }
    /// A button that opens a link or runs a closure, then dismisses the toast.
    public struct Action: Equatable, Sendable {
        public var title: String
        public var url: URL?
        public var perform: (@MainActor @Sendable () -> Void)?

        public init(title: String, url: URL) {
            self.title = title
            self.url = url
        }

        public init(title: String, perform: @escaping @MainActor @Sendable () -> Void) {
            self.title = title
            self.perform = perform
        }

        public static func == (lhs: Action, rhs: Action) -> Bool {
            lhs.title == rhs.title && lhs.url == rhs.url && (lhs.perform == nil) == (rhs.perform == nil)
        }
    }

    public let id = UUID()
    public var style: Style
    public var text: String
    public var description: String?
    public var action: Action?

    public init(style: Style, text: String, description: String? = nil, action: Action? = nil) {
        self.style = style
        self.text = text
        self.description = description
        self.action = action
    }
}

public struct CoderToastView: View {
    let toast: CoderToast
    let onDismiss: () -> Void
    @Environment(\.openURL) private var openURL

    public init(toast: CoderToast, onDismiss: @escaping () -> Void) {
        self.toast = toast
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: toast.text)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                if let description = toast.description {
                    Text(verbatim: description)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                if let action = toast.action {
                    Button(action.title) {
                        if let url = action.url { openURL(url) }
                        action.perform?()
                        onDismiss()
                    }
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentLink)
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 16)
        .onTapGesture(perform: onDismiss)
        .task(id: toast.id) {
            AccessibilityNotification.Announcement(toast.text).post()
            try? await Task.sleep(for: .seconds(toast.action == nil ? 5 : 10))
            onDismiss()
        }
    }

    private var icon: String {
        switch toast.style {
        case .info: "info.circle"
        case .success: "checkmark.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "xmark.octagon"
        }
    }

    private var tint: Color {
        switch toast.style {
        case .info: CoderColor.contentLink
        case .success: CoderColor.success
        case .warning: CoderColor.warning
        case .error: CoderColor.destructive
        }
    }
}

/// Shows the current toast at the top and clears it when it times out or is tapped.
public struct CoderToastOverlay: View {
    @Binding var toast: CoderToast?

    public init(toast: Binding<CoderToast?>) {
        _toast = toast
    }

    public var body: some View {
        ZStack {
            if let current = toast {
                CoderToastView(toast: current) {
                    if toast?.id == current.id { toast = nil }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: toast)
    }
}
