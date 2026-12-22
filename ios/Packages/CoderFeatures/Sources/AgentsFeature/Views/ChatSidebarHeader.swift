import DesignKit
import SwiftUI

struct ChatSidebarHeader: View {
    let model: AgentsListModel
    let menu: ScopeMenu
    let actions: ScopeMenuActions
    let onNewChat: () -> Void
    let search: ChatSearchModel
    let searchFocus: FocusState<Bool>.Binding
    let titleFocus: AccessibilityFocusState<Bool>.Binding
    /// Set while "Change order" is on, which only this can end.
    let onDoneReordering: (() -> Void)?
    let focusFirstRow: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            if let onDoneReordering {
                HStack {
                    Text(L10n.string("actions.changeOrder"))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button(role: .confirm, action: onDoneReordering) {
                        // The prominent style draws the role's own check
                        // white on the app's white tint.
                        Label(L10n.string("actions.changeOrder.done"), systemImage: "checkmark")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(CoderColor.contentInvert)
                    }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                }
                .frame(minHeight: CoderMetrics.touchTarget)
            } else {
                titleRow
            }
            Group {
                if let project = model.scopedProject, !project.description.isEmpty {
                    Text(verbatim: project.description)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(1, atAccessibilitySizes: 3)
                }
                HStack(spacing: CoderMetrics.space8) {
                    searchField
                    filterButton
                }
                QuickFilterBar(
                    selection: model.quickFilter,
                    hasUnread: (model.chats ?? []).contains(where: \.hasUnread),
                    onSelect: model.selectQuickFilter
                )
            }
            .modifier(ReorderDimmed(isOn: onDoneReordering != nil))
        }
        .padding(.horizontal, CoderMetrics.space12)
        .padding(.top, CoderMetrics.space4)
    }

    private var titleRow: some View {
        HStack {
            ScopeTitleButton(menu: menu, style: .sidebar, showsProjectSettingsInMenu: true, actions: actions)
                .accessibilityFocused(titleFocus)
                .hoverEffectDisabled()
            Spacer(minLength: 0)
            Button(action: onNewChat) {
                Label(L10n.string("empty.new_chat"), systemImage: "square.and.pencil")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(CoderColor.contentPrimary)
                    .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .help(L10n.string("empty.new_chat"))
            .accessibilityShowsLargeContentViewer()
        }
    }

    private var searchField: some View {
        HStack(spacing: CoderMetrics.space8) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField(L10n.string("agents.search"), text: Binding(get: { search.freeText }, set: search.setSidebarText))
                .textFieldStyle(.plain)
                .foregroundStyle(CoderColor.contentPrimary)
                .tint(CoderColor.contentLink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused(searchFocus)
                .submitLabel(.search)
                .onSubmit(focusFirstRow)
                .onKeyPress(.downArrow) { focusFirstRow(); return .handled }
                .onKeyPress(.escape) { searchFocus.wrappedValue = false; return .handled }
                .frame(minHeight: CoderMetrics.touchTarget)
            if !search.freeText.isEmpty {
                Button { search.setSidebarText("") } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.string("agents.clearSearch"))
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
            } else if dynamicTypeSize <= .large {
                Text(verbatim: "⌘F").font(.caption.monospaced()).accessibilityHidden(true)
                    .padding(.trailing, CoderMetrics.space12)
            }
        }
        .coderTextStyle(.callout, size: 14)
        .foregroundStyle(CoderColor.contentSecondary)
        .padding(.leading, CoderMetrics.space12)
        .background(CoderColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: CoderMetrics.tileRadius))
        .overlay {
            if searchFocus.wrappedValue {
                RoundedRectangle(cornerRadius: CoderMetrics.tileRadius).strokeBorder(CoderColor.contentLink, lineWidth: 2)
            }
        }
    }

    private var filterButton: some View {
        Button { model.isFilterPresented = true } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(model.filterCount > 0 ? CoderColor.contentInvert : CoderColor.contentPrimary)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .background(model.filterCount > 0 ? CoderColor.surfaceInvertPrimary : CoderColor.surfaceSecondary,
                            in: RoundedRectangle(cornerRadius: CoderMetrics.tileRadius))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(L10n.string("agents.filter"))
        .accessibilityValue(model.filterCount > 0 ? Text(verbatim: "\(model.filterCount)") : Text(verbatim: ""))
    }
}
