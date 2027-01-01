import DesignKit
import SwiftUI

struct WorkspaceSidebarHeader: View {
    let model: WorkspacesListModel
    let batch: WorkspaceBatchModel?
    var onCreate: (() -> Void)?
    @Binding var searchText: String
    let searchFocus: FocusState<Bool>.Binding
    let focusList: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            StackingRow(fills: true, spacerMinLength: CoderMetrics.space8) {
                HStack {
                    ExitDemoBadge()
                    Text(L10n.string("list.title"))
                        .coderTextStyle(.rowTitle, size: 22)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                }
            } trailing: {
                if let onCreate {
                    Button(action: onCreate) {
                        Image(systemName: "plus")
                            .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityLabel(L10n.string("create.title"))
                }
                if let batch {
                    Button {
                        if batch.isSelecting { batch.end() } else { batch.begin() }
                    } label: {
                        Text(L10n.string(batch.isSelecting ? "batch.done" : "batch.select"))
                            .frame(minWidth: CoderMetrics.touchTarget, minHeight: CoderMetrics.touchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .disabled(batch.isRunning || (model.isOffline && !batch.isSelecting))
                }
            }
            HStack(spacing: CoderMetrics.space8) {
                field
                Button { model.isFilterPresented = true } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                        .background(CoderColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: CoderMetrics.tileRadius))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.string("list.filter"))
                .accessibilityValue(Text(verbatim: model.query))
                .hoverEffect(.highlight)
            }
            WorkspaceSegmentBar(model: model)
            if let message = model.queryValidationMessage {
                Text(verbatim: message)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.destructive)
            }
        }
        .padding(.horizontal, CoderMetrics.space12)
        .padding(.vertical, CoderMetrics.space8)
        .background(CoderColor.surfacePrimary)
        .onChange(of: model.filter.chips) {
            if searchText.last?.isWhitespace == true, !WorkspaceFilterQuery(searchText).chips.isEmpty {
                searchText = model.filter.freeText
            }
        }
    }

    private var field: some View {
        let chips = model.filter.chips
        let inline = chips == WorkspaceFilterQuery(WorkspaceFilterQuery.fallback).chips
            && dynamicTypeSize <= .large && searchText.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            if !inline && !chips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: CoderMetrics.space4) {
                        ForEach(chips, id: \.key) { token($0) }
                    }
                }
            }
            HStack(spacing: CoderMetrics.space4) {
                if inline, let chip = chips.first { token(chip) }
                TextField(L10n.string("list.filter.placeholder"), text: Binding(get: { searchText }, set: {
                    searchText = $0
                    model.typeSearchText($0)
                }))
                .textFieldStyle(.plain)
                .coderTextStyle(.callout, size: 14)
                .foregroundStyle(CoderColor.contentPrimary)
                .tint(CoderColor.contentLink)
                .focused(searchFocus)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit {
                    model.setSearchText(searchText)
                    searchText = model.filter.freeText
                    focusList()
                }
                .onKeyPress(.escape) { searchFocus.wrappedValue = false; return .handled }
                .onKeyPress(.downArrow) { focusList(); return .handled }
                .frame(minHeight: CoderMetrics.touchTarget)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        model.setSearchText("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(CoderColor.contentSecondary)
                            .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityLabel(L10n.string("list.search.clear"))
                }
            }
        }
        .padding(.horizontal, CoderMetrics.space8)
        .background(CoderColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: CoderMetrics.tileRadius))
        .overlay {
            if searchFocus.wrappedValue {
                RoundedRectangle(cornerRadius: CoderMetrics.tileRadius).strokeBorder(CoderColor.contentLink, lineWidth: 2)
            }
        }
    }

    private func token(_ chip: WorkspaceFilterQuery.Chip) -> some View {
        Button {
            var filter = model.filter
            filter.set(chip.key, nil)
            model.setQuery(filter.query)
        } label: {
            HStack(spacing: CoderMetrics.space4) {
                Text(verbatim: "\(chip.key):\(chip.value)").coderTextStyle(.code, size: 13)
                Image(systemName: "xmark").font(.caption2)
            }
            .padding(.horizontal, CoderMetrics.space8)
            .padding(.vertical, CoderMetrics.space4)
            .background(CoderColor.surfaceQuaternary, in: RoundedRectangle(cornerRadius: CoderMetrics.space4))
            .frame(minHeight: CoderMetrics.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(L10n.format("list.removeFilter", "\(chip.key):\(chip.value)"))
    }
}
