import CoderModels
import DesignKit
import SwiftUI
import UIKit

/// The "/" menu above the composer (`SkillsTriggerMenu.tsx`, docs/07
/// section 3.13): groups of a monospaced trigger and a two-line
/// description, then status rows, or the empty text.
struct ComposerSlashMenu: View {
    let menu: SlashMenu
    let maxHeight: CGFloat
    let onSelect: (SlashMenuItem) -> Void
    @State private var contentHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(contentHeight, 1), maxHeight))
            .clipShape(.rect(cornerRadius: 18))
            .onChange(of: menu.selectedIndex) {
                withAnimation(.easeOut(duration: 0.15)) { revealSelection(proxy) }
            }
            .onChange(of: maxHeight) { revealSelection(proxy) }
            // A short room can show the heading and only part of the first
            // row: the selected row comes first.
            .onChange(of: contentHeight) { revealSelection(proxy) }
        }
        // The glass sits behind the menu with hit testing off: a glass
        // effect on the menu itself kept hit testing its old, taller frame
        // after the menu shrank, which swallowed taps on the composer's
        // Send button below.
        .background {
            Color.clear
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
                .allowsHitTesting(false)
        }
    }

    /// `scrollIntoView({ block: "nearest" })`, with the group's heading
    /// for its first item (`SkillsTriggerMenu.tsx:115-133`).
    private func revealSelection(_ proxy: ScrollViewProxy) {
        let index = menu.selectedIndex
        guard index >= 0 else { return }
        if let group = menu.groups.first(where: { $0.startIndex == index }) {
            proxy.scrollTo(group.id)
        }
        proxy.scrollTo(index)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(menu.groups) { group in
                Text(group.heading)
                    .font(CoderTextStyle.caption.font)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                    .id(group.id)
                ForEach(Array(group.items.enumerated()), id: \.offset) { offset, item in
                    row(item, index: group.startIndex + offset)
                }
            }
            ForEach(menu.statusRows, id: \.self) { status in
                Text(status)
                    .font(CoderTextStyle.caption.font)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
            if let empty = menu.emptyMessage {
                Text(empty)
                    .font(CoderTextStyle.callout.font)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
            }
        }
        .padding(4)
    }

    private func row(_ item: SlashMenuItem, index: Int) -> some View {
        let isSelected = index == menu.selectedIndex
        let description = item.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return Button {
            onSelect(item)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                // At accessibility sizes a skill's path wraps after its
                // slashes ("/personal/depl…").
                BreakingText(item.triggerText, at: .pathSeparators, breaks: dynamicTypeSize.isAccessibilitySize)
                    .font(CoderTextStyle.code.font)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: nil)
                    .truncationMode(.tail)
                if !description.isEmpty {
                    // One line at accessibility sizes, where two made a row
                    // so tall that a phone's room above the composer held
                    // about one and a half rows. VoiceOver reads it whole.
                    Text(item.description)
                        .font(CoderTextStyle.caption.font)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(2, atAccessibilitySizes: 1)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isSelected ? CoderColor.surfaceSecondary : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(index)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Where the "/" menu sits over its anchor, and how tall it may grow.
enum SlashMenuLayout {
    /// `max-h-72` on the list.
    static let cap: CGFloat = 288
    /// The popover's `sideOffset`.
    static let gap: CGFloat = 8
    /// Kept clear below the host's bars.
    static let topMargin: CGFloat = 8
    /// About two rows at the default text size, which the menu keeps by
    /// covering the anchor when the room above it is shorter.
    static let shortRoomHeight: CGFloat = 120

    /// `room` is the space between the host's top and the anchor's top,
    /// nil when unknown. The menu keeps to the cap, or to the room as the
    /// popover keeps to the available height (`Popover.tsx`,
    /// `index.css` `mobile-full-width-dropdown-above-composer`), and never
    /// rises above the host's top. With less room above than
    /// `minimumRoom` it slides down over the anchor instead, to
    /// `shortRoomHeight` and as far as the anchor's bottom. `minimumRoom`
    /// stays at the default size's two rows when `shortRoomHeight` scales
    /// with the text: a scaled one put a menu that had several rows of room
    /// partly over the composer's text.
    /// `top` is the menu's top relative to the anchor's top.
    static func placement(
        room: CGFloat?, anchorHeight: CGFloat, menuHeight: CGFloat, shortRoomHeight: CGFloat = shortRoomHeight,
        minimumRoom: CGFloat = shortRoomHeight, cap: CGFloat = cap
    ) -> (maxHeight: CGFloat, top: CGFloat) {
        guard let room else { return (cap, -(menuHeight + gap)) }
        let above = room - gap - topMargin
        let overAnchor = above < minimumRoom ? min(shortRoomHeight, room + anchorHeight - topMargin) : 0
        let maxHeight = min(cap, max(above, overAnchor, CoderMetrics.touchTarget))
        return (maxHeight, max(-(menuHeight + gap), topMargin - room))
    }
}

extension View {
    /// The "/" menu above this view and as wide as it, like the web's
    /// popover: it covers what is above instead of pushing it up. It stays
    /// below the system bars and `hostBarBottom`, the global y of the
    /// bottom of a top bar the host draws itself.
    func slashMenu(
        _ menu: SlashMenu?,
        hostBarBottom: CGFloat? = nil,
        horizontalPadding: CGFloat = 0,
        onSelect: @escaping (SlashMenuItem) -> Void
    ) -> some View {
        modifier(SlashMenuAnchor(menu: menu, hostBarBottom: hostBarBottom, horizontalPadding: horizontalPadding, onSelect: onSelect))
    }

    /// Reports the global y of this view's bottom, for a host whose own
    /// top bar the "/" menu must stay below.
    func reportsHostBarBottom(_ top: Binding<CGFloat?>) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { top.wrappedValue = $0 }
    }
}

private struct SlashMenuAnchor: ViewModifier {
    let menu: SlashMenu?
    let hostBarBottom: CGFloat?
    let horizontalPadding: CGFloat
    let onSelect: (SlashMenuItem) -> Void
    @State private var anchor: CGRect?
    @State private var barsBottom: CGFloat?
    @State private var menuHeight: CGFloat = 0
    @ScaledMetric(relativeTo: .caption) private var shortRoomHeight = SlashMenuLayout.shortRoomHeight
    /// The web's 288 points held about one and a half rows at the
    /// accessibility sizes, so there the cap grows with the text.
    @ScaledMetric(relativeTo: .caption) private var scaledCap = SlashMenuLayout.cap
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { anchor = $0 }
            .background { ScreenRoomProbe { barsBottom = $0.top } }
            .overlay(alignment: .top) {
                if let menu {
                    // The host's own top bar can sit lower than the system
                    // bars, and the system bars stay put when a composer too
                    // tall for the keyboard pushes the host up under them.
                    let top = [hostBarBottom, barsBottom].compactMap(\.self).max()
                    let placement = SlashMenuLayout.placement(
                        room: anchor.flatMap { anchor in top.map { anchor.minY - $0 } },
                        anchorHeight: anchor?.height ?? 0,
                        menuHeight: menuHeight,
                        shortRoomHeight: shortRoomHeight,
                        minimumRoom: SlashMenuLayout.shortRoomHeight,
                        cap: dynamicTypeSize.isAccessibilitySize ? scaledCap : SlashMenuLayout.cap
                    )
                    ComposerSlashMenu(menu: menu, maxHeight: placement.maxHeight, onSelect: onSelect)
                        .padding(.horizontal, horizontalPadding)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { menuHeight = $0 }
                        .offset(y: placement.top)
                }
            }
    }
}

/// Keeps a host's "/" trigger in step with its editor: the text, the
/// caret and the disabled state.
struct SlashTriggerTracking<Host: SlashMenuHost & Observable>: ViewModifier {
    let model: Host
    let selection: Range<Int>?
    @State private var refresh: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onChange(of: model.text) { scheduleRefresh() }
            .onChange(of: model.isInputDisabled, initial: true) { scheduleRefresh() }
            .onChange(of: selection) { scheduleRefresh() }
    }

    /// Text and selection change in separate updates; reading both a turn
    /// later sees them agree.
    private func scheduleRefresh() {
        refresh?.cancel()
        refresh = Task {
            await Task.yield()
            guard !Task.isCancelled else { return }
#if DEBUG
            let caret = StreamPerfSpans.measure("composer.caretOffset") { caretOffset }
            model.refreshSlashTrigger(caret: caret)
#else
            model.refreshSlashTrigger(caret: caretOffset)
#endif
        }
    }

    /// The caret in characters, nil for a range selection.
    private var caretOffset: Int? {
        let text = model.text
        guard let selection else { return text.count }
        guard selection.isEmpty else { return nil }
        // Only a caret past the end needs the count, which walks the text.
        let caret = selection.lowerBound
        guard caret < 0 || text.index(text.startIndex, offsetBy: caret, limitedBy: text.endIndex) != nil else { return text.count }
        return caret
    }
}
