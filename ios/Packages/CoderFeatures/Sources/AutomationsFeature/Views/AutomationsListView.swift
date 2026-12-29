import CoderAPI
import CoderModels
import DesignKit
import Foundation
import SwiftUI

public struct AutomationsListView<Page: View>: View {
    @Bindable var feed: AutomationFeed
    let userID: String
    let isOffline: Bool
    let page: (AutomationRef, Automation?) -> Page
    @State private var query = ""
    @State private var opened: AutomationRef?

    public init(
        feed: AutomationFeed,
        userID: String,
        isOffline: Bool,
        @ViewBuilder page: @escaping (AutomationRef, Automation?) -> Page
    ) {
        self.feed = feed
        self.userID = userID
        self.isOffline = isOffline
        self.page = page
    }

    public var body: some View {
        List {
            if feed.isUnavailable {
                ContentUnavailableView(
                    L10n.string("list.unavailable"),
                    systemImage: "clock.badge.xmark"
                )
                .listRowBackground(Color.clear)
            } else {
                if isOffline {
                    Text(L10n.string("list.offline"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                if feed.organizationsFailed {
                    AutomationFailureRow(
                        text: L10n.string("list.failed"),
                        onRetry: { Task { await feed.refresh() } }
                    )
                }
                ForEach(feed.failedOrganizations) { organization in
                    AutomationFailureRow(
                        text: L10n.format("list.failedFor", AutomationFeed.label(organization)),
                        onRetry: { Task { await feed.refresh() } }
                    )
                }
                ForEach(feed.shownOrganizations) { organization in
                    let rows = feed.rows(of: organization.id)
                    if !rows.isEmpty {
                        Section {
                            ForEach(rows) { automation in
                                Button {
                                    opened = automation.ref
                                } label: {
                                    HStack(alignment: .top, spacing: CoderMetrics.space8) {
                                        AutomationRowView(automation: automation, userID: userID, now: .now)
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right")
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(CoderColor.contentSecondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .surfaceListRow()
                            }
                        } header: {
                            if feed.organizations.count > 1 {
                                SectionLabel(AutomationFeed.label(organization))
                            }
                        }
                    }
                }
                if feed.rows.isEmpty, !feed.isLoaded, !feed.organizationsFailed, !isOffline {
                    ProgressView().frame(maxWidth: .infinity).surfaceListRow()
                }
                if feed.isLoaded, feed.rows.isEmpty, feed.failedOrganizations.isEmpty {
                    let hasFilter = !feed.filter.search.isEmpty || hasStateFilter
                    ContentUnavailableView(
                        L10n.string(hasFilter ? "list.noMatches" : "list.empty"),
                        systemImage: hasFilter ? "magnifyingglass" : "clock.arrow.2.circlepath",
                        description: Text(L10n.string(
                            hasFilter ? "list.noMatches.description" : "list.empty.description"
                        ))
                    )
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("list.title"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: L10n.string("list.search")
        )
        .onAppear { query = feed.filter.search }
        .task(id: query) {
            if query != feed.filter.search {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                feed.filter.search = query
            }
        }
        .task(id: Load(filter: feed.filter, organizationID: feed.organizationID, isOffline: isOffline)) {
            if isOffline { return }
            await feed.poll()
        }
        .refreshable { await feed.refresh() }
        .toolbar {
            if !feed.isUnavailable {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker(L10n.string("filter.state"), selection: $feed.filter.isEnabled) {
                            Text(L10n.string("filter.all")).tag(Bool?.none)
                            Text(L10n.string("filter.enabled")).tag(Bool?.some(true))
                            Text(L10n.string("filter.paused")).tag(Bool?.some(false))
                        }
                        Toggle(L10n.string("filter.mine"), isOn: $feed.filter.isMine)
                        if feed.organizations.count > 1 {
                            Picker(L10n.string("filter.organization"), selection: $feed.organizationID) {
                                Text(L10n.string("filter.allOrganizations")).tag(String?.none)
                                ForEach(feed.organizations) { organization in
                                    Text(verbatim: AutomationFeed.label(organization))
                                        .tag(organization.id as String?)
                                }
                            }
                        }
                    } label: {
                        Label(
                            L10n.string("list.filter"),
                            systemImage: hasStateFilter
                                ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease"
                        )
                    }
                }
            }
        }
        .navigationDestination(item: $opened) { ref in
            page(ref, feed.rows.first { $0.ref == ref })
        }
    }

    private var hasStateFilter: Bool {
        feed.filter.isEnabled != nil || feed.filter.isMine || feed.organizationID != nil
    }

    private struct Load: Hashable {
        let filter: AutomationFilter
        let organizationID: String?
        let isOffline: Bool
    }
}
