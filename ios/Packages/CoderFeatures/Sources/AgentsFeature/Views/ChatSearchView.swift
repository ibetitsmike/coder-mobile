import CoderModels
import DesignKit
import SwiftUI

/// The "Search chats" dialog as a sheet (docs/06 section 4.2). Filter pills
/// are search tokens; "Filter by" buttons are search suggestions.
struct ChatSearchView: View {
    @State var model: ChatSearchModel
    let onOpenChat: (Chat) -> Void
    @State private var isPresented = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                List {
                    filterBar
                    content(now: model.now())
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
            }
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .navigationTitle(L10n.string("agents.search"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }

            }
            .searchable(
                text: Binding(get: { model.freeText }, set: { model.setText($0) }),
                tokens: Binding(get: { model.tokens }, set: { model.setTokens($0) }),
                isPresented: $isPresented,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: model.hasPills ? Text(verbatim: "") : Text(L10n.string("search.placeholder"))
            ) { token in
                Text(verbatim: token.label)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit(of: .search) { model.submit() }
        }
        .onDisappear { model.stop() }
    }

    /// The web's "Filter by" panel (`ChatSearchDialog.tsx:465-493`),
    /// always open: the field has no room for its toggle.
    @ViewBuilder
    private var filterBar: some View {
        if !model.availableFilters.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: CoderMetrics.space8) {
                        ForEach(model.availableFilters) { definition in
                            Button(L10n.string(definition.labelKey)) { model.addFilter(definition) }
                                .coderTextStyle(.rowTitle, size: 14)
                                .foregroundStyle(CoderColor.contentSecondary)
                                .padding(.horizontal, CoderMetrics.space12)
                                .frame(minHeight: 36)
                                .background(Capsule().fill(CoderColor.surfaceSecondary))
                                .overlay(Capsule().strokeBorder(CoderColor.border))
                                .buttonStyle(.plain)
                        }
                    }
                }
                .scrollClipDisabled()
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } header: {
                SectionLabel(L10n.string("search.filterBy"))
            }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if !model.hasQuery {
            if !model.recentChats.isEmpty {
                Section {
                    rows(model.recentChats, now: now)
                } header: {
                    SectionLabel(L10n.string("search.recent"))
                }
            }
        } else if model.isOffline, model.results == nil {
            Section {
                NeedsConnectionView(onRetry: model.retry).listRowBackground(Color.clear)
            }
        } else if let error = model.error {
            Section {
                LoadErrorView(error: error, onRetry: model.retry).listRowBackground(Color.clear)
            }
        } else if model.isLoading {
            Section {
                ForEach(0..<6, id: \.self) { ChatRowPlaceholder(index: $0).surfaceListRow() }
            } header: {
                SectionLabelPlaceholder()
            }
        } else if let results = model.results, !results.isEmpty {
            Section {
                rows(results, now: now)
            } header: {
                HStack(spacing: CoderMetrics.space8) {
                    if let count = model.resultCountText { SectionLabel(count) }
                    if model.isRefreshing { ProgressView().controlSize(.mini) }
                }
            }
        } else {
            Section {
                VStack(spacing: CoderMetrics.space8) {
                    Text(L10n.string("search.noResults"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                    if model.hasSearchText {
                        Text(L10n.string("search.indexingNote"))
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, CoderMetrics.space24)
                .listRowBackground(Color.clear)
            }
        }
    }

    private func rows(_ chats: [Chat], now: Date) -> some View {
        ForEach(chats) { chat in
            Button { onOpenChat(chat) } label: {
                ChatRowView(
                    chat: chat,
                    isActive: false,
                    modelName: nil,
                    now: now,
                    fixedSubtitle: ChatSearchModel.subtitle(for: chat),
                    isStale: model.isStale,
                    isMissing: model.isMissing(chat)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .surfaceListRow()
        }
    }
}

/// The section label's place above the placeholder rows
/// (`AgentsSkeletons.tsx`), so they start where the first loaded section's
/// rows do.
struct SectionLabelPlaceholder: View {
    var body: some View {
        SectionLabel(" ")
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                Capsule().fill(CoderColor.surfaceTertiary).frame(width: 64, height: 12)
            }
            .padding(.horizontal, -16)
            .accessibilityHidden(true)
    }
}

/// A redacted placeholder row for the first load (`ChatsPanel.tsx:647-667`).
struct ChatRowPlaceholder: View {
    let index: Int

    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            RoundedRectangle(cornerRadius: 6).fill(CoderColor.surfaceTertiary).frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { proxy in
                    Capsule().fill(CoderColor.surfaceTertiary)
                        .frame(width: proxy.size.width * CGFloat(55 + (index * 17) % 35) / 100, height: 12)
                }
                .frame(height: 12)
                Capsule().fill(CoderColor.surfaceTertiary).frame(width: 80, height: 10)
            }
        }
        .accessibilityHidden(true)
    }
}
