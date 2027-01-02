import DesignKit
import SwiftUI

extension EnvironmentValues {
    /// The full size of the panel in the regular layout. Nil on the phone.
    @Entry var panelExpansion: Binding<Bool>?
}

/// The tabs of the regular layout's card. With the keyboard the arrows choose, as in a segmented control.
struct PanelTabChips: View {
    let model: ChatPanelModel
    @Environment(\.inspectorFocused) private var inspectorFocused
    @Environment(\.panelExpansion) private var expansion
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: CoderMetrics.space8) {
                        ForEach(model.tabs, id: \.self, content: chip)
                    }
                    .padding(.horizontal, CoderMetrics.space16)
                    .focusable()
                    .focused($isFocused)
                    .focusEffectDisabled()
                    .onKeyPress(.leftArrow) { step(-1) }
                    .onKeyPress(.rightArrow) { step(1) }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(L10n.string("panel.tabs"))
                    .accessibilityAddTraits(.isTabBar)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: model.effectiveTab, initial: true) { _, tab in scroll.scrollTo(tab) }
            }
            // The other tabs have the button in their own row.
            if model.effectiveTab == .summary, expansion?.wrappedValue == true { PanelSizeButton() }
            AddPanelMenu(model: model, isInline: true)
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
        }
        .glassNeighbours()
        .padding(.trailing, CoderMetrics.space12)
        // At full size beside the controls of an iPad window.
        .containerCornerOffset(expansion?.wrappedValue == true ? .leading : [], sizeToFit: true)
        .padding(.top, CoderMetrics.space8)
        .onChange(of: inspectorFocused) { isFocused = inspectorFocused }
        .onChange(of: model.terminalPickerFocusRequest) { isFocused = true }
    }

    private func chip(_ tab: PanelTab) -> some View {
        let isSelected = tab == model.effectiveTab
        return Button { model.choose(tab) } label: {
            HStack(spacing: CoderMetrics.space4) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(tab.title)
                    .coderTextStyle(.callout)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(isSelected ? CoderColor.contentPrimary : CoderColor.contentSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background { if isSelected { Capsule().fill(CoderColor.surfaceTertiary) } }
            .overlay { Capsule().strokeBorder(isSelected ? .clear : CoderColor.border) }
            .frame(minHeight: CoderMetrics.touchTarget)
            .contentShape(.interaction, Rectangle())
            .contentShape(.hoverEffect, Capsule())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        let tabs = model.tabs
        guard let index = tabs.firstIndex(of: model.effectiveTab), tabs.indices.contains(index + offset) else { return .ignored }
        model.choose(tabs[index + offset])
        return .handled
    }
}

/// A round glass button of the card, smaller than its touch target.
struct PanelRoundIcon: View {
    let systemImage: String
    var badge: String?
    var turns = 0.0
    /// A menu stretches the glass of its label over the touch target, so it has `glass` behind itself.
    var isMenu = false

    static var glass: some View { Color.clear.frame(width: size, height: size).buttonGlass().allowsHitTesting(false) }
    private static let size: CGFloat = 34

    var body: some View {
        icon
            .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
            .contentShape([.interaction, .hoverEffect], Circle())
    }

    @ViewBuilder private var icon: some View {
        let image = Image(systemName: systemImage)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(CoderColor.contentPrimary)
            .rotationEffect(.degrees(turns * 360))
            .frame(width: Self.size, height: Self.size)
            .overlay(alignment: .topTrailing) {
                if let badge {
                    UnreadBadge(label: badge).dynamicTypeSize(.large).offset(x: 6, y: -6).accessibilityHidden(true)
                }
            }
        if isMenu { image } else { image.buttonGlass() }
    }
}

struct PanelSizeButton: View {
    @Environment(\.panelExpansion) private var expansion
    /// At full size the chat's arrow with the unread count of the hidden list is covered.
    @Environment(\.panelReplacement) private var replacement

    var body: some View {
        if let expansion {
            let badge = expansion.wrappedValue ? replacement?.badge : nil
            let title = L10n.string(expansion.wrappedValue ? "panel.collapse" : "panel.expand")
            Button { expansion.wrappedValue.toggle() } label: {
                PanelRoundIcon(systemImage: Self.systemImage(isExpanded: expansion.wrappedValue), badge: badge)
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .help(title)
            .accessibilityLabel(Self.label(title, badge: badge))
        }
    }

    static func label(_ title: String, badge: String?) -> String {
        badge.map { L10n.format("panel.collapse.unread", $0) } ?? title
    }

    static func systemImage(isExpanded: Bool) -> String {
        isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
    }
}

/// The head of a page that a row of the card opened.
struct PanelPageHeader<Trailing: View>: View {
    let title: String
    let onBack: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: CoderMetrics.space4) {
            Button(action: onBack) { PanelRoundIcon(systemImage: "chevron.backward") }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel(L10n.string("panel.back"))
            Text(verbatim: title)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1, atAccessibilitySizes: 2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            trailing
        }
        .glassNeighbours()
        .padding(.horizontal, CoderMetrics.space12)
    }
}

extension View {
    /// VoiceOver's scrub leaves the page from any of its rows.
    func panelPage(onBack: @escaping () -> Void) -> some View {
        accessibilityElement(children: .contain).accessibilityAction(.escape, onBack)
    }
}

/// Rows in an outline on the panel's card.
struct OutlinedRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item)
                    .padding(.horizontal, CoderMetrics.space16)
                    .padding(.vertical, 6)
                    .background { CardRowBackground(CardPosition(index: index, count: items.count), on: CoderColor.surfaceSecondary) }
            }
        }
    }
}

struct RowChevron: View {
    var systemImage = "chevron.forward"

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(CoderColor.contentSecondary)
            .accessibilityHidden(true)
    }
}
