import CoderModels
import DesignKit
import SwiftUI

/// The chat actions menu items (docs/10 screen 08), for `.contextMenu` on
/// a row and for the conversation's "Open agent actions" menu.
public struct ChatActionsMenuContent: View {
    let chat: Chat
    let menu: ChatMenu
    let actions: ChatActionsModel
    var onToggleSubagents: () -> Void = {}
    var onChangeOrder: () -> Void = {}

    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks

    public init(chat: Chat, surface: ChatMenuSurface, actions: ChatActionsModel, liveStatus: ChatStatus? = nil, onToggleSubagents: @escaping () -> Void = {}, onChangeOrder: @escaping () -> Void = {}) {
        self.chat = chat
        self.actions = actions
        self.onToggleSubagents = onToggleSubagents
        self.onChangeOrder = onChangeOrder
        menu = actions.menu(for: chat, surface: surface, liveStatus: liveStatus)
    }

    public var body: some View {
        Section {
            if let toggle = menu.readToggle {
                Button {
                    actions.setRead(chat, toggle == .markRead)
                } label: {
                    toggle == .markRead
                        ? Label(L10n.string("actions.markRead"), systemImage: "envelope.open")
                        : Label(L10n.string("actions.markUnread"), systemImage: "circle")
                }
                .disabled(menu.readToggleDisabled)
            }
            if let toggle = menu.pinToggle {
                Button {
                    actions.setPinned(chat, toggle == .pin)
                } label: {
                    toggle == .pin
                        ? Label(L10n.string("actions.pin"), systemImage: "pin")
                        : Label(L10n.string("actions.unpin"), systemImage: "pin.slash")
                }
                .disabled(menu.isOffline)
            }
            if menu.pinMoves != .none {
                Button(action: onChangeOrder) {
                    Label(L10n.string("actions.changeOrder"), systemImage: "arrow.up.arrow.down")
                }
            }
            if menu.showsUnarchive {
                Button { actions.unarchive(chat) } label: {
                    Label(L10n.string("actions.unarchive"), systemImage: "archivebox")
                }
                .disabled(menu.archiveDisabled)
            }
            if menu.showsRename {
                Button { actions.startRename(chat) } label: {
                    Label(L10n.string("actions.rename"), systemImage: "pencil")
                }
                .disabled(menu.isOffline)
            }
            if menu.showsMove {
                Button { actions.moving = chat } label: {
                    Label(L10n.string("actions.move"), systemImage: "folder")
                }
                .disabled(menu.moveBlocked)
            }
            if menu.showsShare {
                Button { actions.startShare(chat) } label: {
                    Label(L10n.string("actions.share"), systemImage: "square.and.arrow.up")
                }
                .disabled(menu.isOffline)
            }
            if let toggle = menu.subagentToggle {
                Button(action: onToggleSubagents) {
                    switch toggle {
                    case .show(let count): Label(L10n.format("actions.subagents.show", count), systemImage: "chevron.down")
                    case .hide: Label(L10n.string("actions.subagents.hide"), systemImage: "chevron.up")
                    }
                }
            }
            if let hint = menu.offlineHint { Text(hint) }
        }
        Section {
            prLinks
            copyItems
        }
        if menu.showsArchive {
            Section {
                Button { actions.archive(chat) } label: {
                    Label(L10n.string("actions.archive"), systemImage: "archivebox")
                }
                .disabled(menu.archiveDisabled)
                if menu.showsArchiveAndDelete {
                    Button(role: .destructive) { actions.requestArchiveAndDelete(chat) } label: {
                        Label(L10n.string("actions.archiveAndDelete"), systemImage: "trash")
                    }
                    .disabled(menu.archiveDisabled)
                }
                // Menus drop section footers and the subtitles of disabled
                // items, so the block hint is a text item of its own.
                if let hint = menu.archiveBlockedHint { Text(hint) }
            }
        }
    }

    @ViewBuilder
    private var prLinks: some View {
        let links = showsDeploymentLinks ? menu.prLinks : []
        if links.count == 1, let link = links.first {
            ChatPRLinkButton(link: link)
        } else if links.count > 1 {
            Menu {
                ForEach(links) { ChatPRLinkButton(link: $0) }
            } label: {
                Label(L10n.format("actions.prs", links.count), systemImage: "arrow.triangle.pull")
            }
        }
    }

    /// Copy ID alone, or a "Copy" submenu when a branch is also available
    /// (`ChatActionsMenuItems.tsx:401-440`).
    @ViewBuilder
    private var copyItems: some View {
        let copyID = Button { actions.copyID(chat) } label: {
            Label(L10n.string("actions.copyID"), systemImage: "number")
        }
        if let branch = menu.branch {
            Menu {
                Button { actions.copyBranch(branch) } label: {
                    Label(L10n.string("actions.copyBranch"), systemImage: "arrow.triangle.branch")
                }
                copyID
            } label: {
                Label(L10n.string("actions.copy"), systemImage: "doc.on.doc")
            }
        } else {
            copyID
        }
    }
}

/// One PR row of a menu, led by its state glyph (`PRMenuLinks.tsx:28-58`).
private struct ChatPRLinkButton: View {
    let link: ChatPRLink
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Menus keep only a Label's first text; a plain label's second
        // text becomes the row's subtitle.
        Button { openURL(link.url) } label: {
            Text(verbatim: heading)
            if let subtitle { Text(verbatim: subtitle) }
            icon
        }
        .accessibilityValue(link.indicator?.accessibilityLabel ?? "")
    }

    /// At accessibility sizes the menu hyphenates a long repository name
    /// inside a word ("coder/ter-raform"), and the app cannot style a
    /// menu's title, so the repository moves to the subtitle there.
    private var movesRepo: Bool { dynamicTypeSize.isAccessibilitySize && link.repo != nil }

    private var heading: String { movesRepo ? link.name : link.label }

    private var subtitle: String? {
        let parts = movesRepo ? [link.repo, link.title] : [link.title]
        let text = parts.compactMap { $0?.nilIfEmpty }.joined(separator: " \u{00B7} ")
        return text.isEmpty ? nil : text
    }

    /// Menus draw template images in the label color, so the state color
    /// is baked into the image.
    private var icon: Image {
        guard let indicator = link.indicator,
              let image = UIImage(systemName: indicator.symbolName)?
                  .withTintColor(UIColor(indicator.color), renderingMode: .alwaysOriginal)
        else { return Image(systemName: "arrow.up.right.square") }
        return Image(uiImage: image)
    }
}

/// The swipe actions of a chat row (docs/10 screen 08): trailing Archive
/// (full swipe) and Pin, leading the read toggle. Same rules as the menu.
struct ChatSwipeActions: ViewModifier {
    let chat: Chat
    let menu: ChatMenu
    let actions: ChatActionsModel

    @ViewBuilder
    func body(content: Content) -> some View {
        if menu.isOffline {
            content
        } else {
            content
                .swipeActions(edge: .trailing, allowsFullSwipe: menu.showsArchive && !menu.archiveDisabled) {
                    if menu.showsArchive {
                        Button { actions.archive(chat) } label: {
                            Label(L10n.string("actions.swipe.archive"), systemImage: "archivebox")
                        }
                        .tint(CoderColor.contentLink)
                        .disabled(menu.archiveDisabled)
                    }
                    if let toggle = menu.pinToggle {
                        Button { actions.setPinned(chat, toggle == .pin) } label: {
                            toggle == .pin
                                ? Label(L10n.string("actions.swipe.pin"), systemImage: "pin")
                                : Label(L10n.string("actions.swipe.unpin"), systemImage: "pin.slash")
                        }
                        .tint(CoderColor.surfaceQuaternary)
                    }
                }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    if let toggle = menu.readToggle {
                        Button { actions.setRead(chat, toggle == .markRead) } label: {
                            toggle == .markRead
                                ? Label(L10n.string("actions.markRead"), systemImage: "envelope.open")
                                : Label(L10n.string("actions.markUnread"), systemImage: "circle")
                        }
                        .tint(CoderColor.contentLink)
                        .disabled(menu.readToggleDisabled)
                    }
                }
        }
    }
}
