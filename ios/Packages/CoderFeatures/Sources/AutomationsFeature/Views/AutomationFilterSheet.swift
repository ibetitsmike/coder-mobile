import CoderModels
import DesignKit
import SwiftUI

/// "Mine" and the organization, in the wide layout's menu and the phone's sheet.
struct AutomationScopeFilters: View {
    @Bindable var feed: AutomationFeed

    var body: some View {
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
    }
}

struct AutomationFilterSheet: View {
    let feed: AutomationFeed
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { AutomationScopeFilters(feed: feed).toggleStyle(.coderSwitch) }
                .navigationTitle(L10n.string("list.filter"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    static func summary(_ feed: AutomationFeed) -> String {
        let organization = feed.organizations.first { $0.id == feed.organizationID }
        return [feed.filter.isMine ? L10n.string("filter.mine") : nil, organization.map(AutomationFeed.label)]
            .compactMap(\.self).joined(separator: ", ")
    }
}
