import CoderAPI
import CoderModels
import CoderNotifications
import DesignKit
import MarkdownKit
import SwiftUI

/// The notification inbox (`InboxPopover.tsx`): every inbox notification,
/// newest first, with "Mark all as read". A row opens its first action and
/// counts as read; a leading swipe marks it read or unread.
public struct InboxView: View {
    let model: InboxModel
    /// Where relative links and the deployment's own links resolve.
    let deployment: URL
    let onOpen: (InboxLink) -> Void
    /// Nil hides the settings button.
    let onOpenSettings: (() -> Void)?
    @Environment(\.openURL) private var openURL
    @Environment(\.shellLayout) private var layout

    public init(model: InboxModel, deployment: URL, onOpen: @escaping (InboxLink) -> Void, onOpenSettings: (() -> Void)? = nil) {
        self.model = model
        self.deployment = deployment
        self.onOpen = onOpen
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        content
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .navigationTitle(L10n.string("inbox.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.string("inbox.mark_all")) { Task { await model.markAllRead() } }
                        .disabled(model.unreadCount == 0 && !model.hasUnread)
                }
                if let onOpenSettings {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: onOpenSettings) {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel(L10n.string("inbox.settings"))
                    }
                    .staysInHorizontalBar(layout == .regular)
                }
            }
            .task { await model.refresh() }
    }

    @ViewBuilder
    private var content: some View {
        if let notifications = model.notifications {
            if notifications.isEmpty {
                InboxMessage(title: L10n.string("inbox.empty.title"), caption: L10n.string("inbox.empty.caption"))
            } else {
                list(notifications)
            }
        } else if model.loadError != nil {
            InboxMessage(title: L10n.string("inbox.error.title"), caption: L10n.string("inbox.error.caption")) {
                Button(L10n.string("error.retry")) { Task { await model.refresh() } }
                    .secondaryActionStyle()
                    .controlSize(.regular)
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(L10n.string("inbox.loading"))
        }
    }

    private func list(_ notifications: [InboxNotification]) -> some View {
        List {
            if let error = model.actionError {
                ErrorAlertBox(
                    message: errorMessage(error, fallback: L10n.string("inbox.error.mark")),
                    detail: errorDetail(error),
                    showsWorkspacesLink: false
                ) {
                    Button(L10n.string("inbox.error.dismiss")) { model.actionError = nil }
                        .buttonStyle(.plain)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentLink)
                        .frame(minHeight: CoderMetrics.touchTarget)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            ForEach(notifications) { notification in
                InboxRow(
                    notification: notification,
                    deployment: deployment,
                    open: { open($0, notification) },
                    toggleRead: { Task { await model.setRead(notification.id, isRead: !notification.isRead) } }
                )
                    .swipeActions(edge: .leading, allowsFullSwipe: true) { readToggle(notification) }
                    .contextMenu {
                        readToggle(notification)
                        ForEach(notification.actions, id: \.self) { action in
                            Button(action.label) { open(action.url, notification) }
                        }
                    }
                    .listRowBackground(CoderColor.surfacePrimary)
                    .listRowSeparatorTint(CoderColor.border)
            }
            if model.hasMore {
                LoadMoreSentinel(
                    hasNextPage: model.hasMore,
                    isFetchingNextPage: model.isFetchingNextPage,
                    lastFetchFailed: model.lastPageFailed
                ) {
                    Task { await model.loadMore() }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await model.refresh() }
    }

    private func readToggle(_ notification: InboxNotification) -> some View {
        let isRead = notification.isRead
        return Button {
            Task { await model.setRead(notification.id, isRead: !isRead) }
        } label: {
            Label(
                L10n.string(isRead ? "inbox.mark_unread" : "inbox.mark_read"),
                systemImage: isRead ? "envelope.badge" : "envelope.open"
            )
        }
        .tint(CoderColor.contentLink)
    }

    /// Opening a notification's link counts as reading it, as the web's
    /// action buttons do (`InboxItem.tsx:59-75`).
    private func open(_ link: String, _ notification: InboxNotification) {
        if !notification.isRead { Task { await model.setRead(notification.id, isRead: true) } }
        guard let target = InboxLink(link, deployment: deployment) else { return }
        if case .browser(let url) = target { openURL(url) } else { onOpen(target) }
    }
}

/// One notification (`InboxItem.tsx`): the icon, the Markdown content with
/// its links, the action buttons, and the unread dot over the time.
struct InboxRow: View {
    let notification: InboxNotification
    let deployment: URL
    let open: (String) -> Void
    let toggleRead: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // The text takes the row's whole width; the icon, dot and
                // time go on a line above it.
                VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                    HStack(spacing: CoderMetrics.space8) {
                        InboxAvatar(icon: notification.icon)
                        Spacer(minLength: 0)
                        unreadDot
                        time
                    }
                    details
                }
            } else {
                HStack(alignment: .top, spacing: CoderMetrics.space12) {
                    InboxAvatar(icon: notification.icon)
                    details
                    VStack(alignment: .trailing, spacing: CoderMetrics.space8) {
                        unreadDot
                        Spacer(minLength: 0)
                        time
                    }
                }
            }
        }
        .padding(.vertical, CoderMetrics.space8)
        .contentShape(Rectangle())
        .onTapGesture {
            if let first = notification.actions.first { open(first.url) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(L10n.string(notification.isRead ? "inbox.mark_unread" : "inbox.mark_read")), toggleRead)
    }

    /// The Markdown content and the action buttons.
    private var details: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            MarkdownView(
                notification.content,
                style: MarkdownStyle(
                    size: 15,
                    lineHeight: 1.4,
                    color: notification.isRead ? CoderColor.contentSecondary : CoderColor.contentPrimary
                )
            )
            .environment(\.markdownLinkBase, deployment)
            // A link opens itself and never the row's first action.
            .environment(\.openURL, OpenURLAction { url in
                open(url.absoluteString)
                return .handled
            })
            if !notification.actions.isEmpty {
                FlowRow {
                    ForEach(notification.actions, id: \.self) { action in
                        Button(action.label) { open(action.url) }
                            .secondaryActionStyle(controlSize: .small)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var unreadDot: some View {
        if !notification.isRead {
            Circle()
                .fill(CoderColor.contentLink)
                .frame(width: 10, height: 10)
                .accessibilityLabel(L10n.string("inbox.unread"))
        }
    }

    private var time: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Text(verbatim: shortRelativeTime(notification.createdAt.date, now: context.date))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// `InboxAvatar` (`InboxAvatar.tsx`): the notification's icon, or the
/// symbol for its fallback kind.
struct InboxAvatar: View {
    let icon: String
    static let size: CGFloat = 36
    @Environment(\.remoteIcons) private var store

    var body: some View {
        Group {
            if let symbol = Self.symbol(icon) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(CoderColor.contentSecondary)
            } else if let image = store?.image(for: icon) {
                Image(uiImage: image).resizable().scaledToFit().padding(6)
            } else {
                Image(systemName: "info.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .task(id: icon) { store?.load(icon) }
            }
        }
        .frame(width: Self.size, height: Self.size)
        .background(Circle().fill(CoderColor.surfaceTertiary))
        .accessibilityHidden(true)
    }

    /// The SF Symbol for a `DEFAULT_ICON_*` icon or an empty one; nil for
    /// an image.
    static func symbol(_ icon: String) -> String? {
        switch icon {
        case InboxNotification.fallbackIconWorkspace: "laptopcomputer"
        case InboxNotification.fallbackIconAccount: "person"
        case InboxNotification.fallbackIconTemplate: "rectangle.3.group"
        case InboxNotification.fallbackIconOther, "": "info.circle"
        default: nil
        }
    }
}

/// The empty and error states (`InboxPopover.tsx:131-152`).
private struct InboxMessage<Actions: View>: View {
    let title: String
    let caption: String
    let actions: Actions

    init(title: String, caption: String, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.title = title
        self.caption = caption
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: CoderMetrics.space8) {
            Text(verbatim: title)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            Text(verbatim: caption)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
            actions.padding(.top, CoderMetrics.space8)
        }
        .multilineTextAlignment(.center)
        .padding(CoderMetrics.space24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
