import CoderModels
import DesignKit
import Foundation
import SwiftUI

public struct AutomationPageView: View {
    let feed: AutomationFeed
    @State private var model: AutomationPageModel
    let userID: String
    let isOffline: Bool
    let onOpenChat: (String) -> Void
    private let texts = AutomationTexts()

    public init(
        feed: AutomationFeed,
        ref: AutomationRef,
        known: Automation?,
        userID: String,
        isOffline: Bool,
        onOpenChat: @escaping (String) -> Void
    ) {
        self.feed = feed
        _model = State(initialValue: AutomationPageModel(ref: ref, known: known, service: feed.service))
        self.userID = userID
        self.isOffline = isOffline
        self.onOpenChat = onOpenChat
    }

    public var body: some View {
        let now = Date()
        return List {
            if model.isGone {
                unavailable("page.deleted", "trash")
            } else if model.isUnavailable {
                unavailable("list.unavailable", "clock.badge.xmark")
            } else {
                if isOffline {
                    Text(L10n.string("list.offline"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else if model.failed {
                    AutomationFailureRow(
                        text: L10n.string("page.failed"),
                        onRetry: { Task { await model.refresh() } }
                    )
                }
                if let automation = model.automation {
                    Section {
                        scheduleRow(automation, now: now).surfaceListRow()
                    } header: {
                        SectionLabel(L10n.string(automation.kind == .event ? "page.event" : "page.schedule"))
                    }
                    if automation.isEnabled, automation.kind == .schedule, automation.nextRuns.count > 1 {
                        Section {
                            ForEach(Array(automation.nextRuns.enumerated()), id: \.offset) { _, at in
                                Text(verbatim: texts.date(at, of: automation, now: now, weekday: true))
                                    .coderTextStyle(.callout)
                                    .surfaceListRow()
                            }
                        } header: {
                            SectionLabel(L10n.string("page.nextRuns"))
                        }
                    }
                    Section {
                        VStack(alignment: .leading, spacing: 2) {
                            AutomationRunLine(run: automation.lastRun, automation: automation, now: now)
                            if let reason = texts.reason(automation.lastRun) {
                                Text(verbatim: reason)
                                    .coderTextStyle(.caption)
                                    .foregroundStyle(CoderColor.contentSecondary)
                            }
                        }
                        .surfaceListRow()
                        if let chatID = automation.lastRun?.chatID, UUID(uuidString: chatID) != nil {
                            Button(L10n.string("page.openChat")) { onOpenChat(chatID) }
                                .coderTextStyle(.callout)
                                .foregroundStyle(CoderColor.contentLink)
                                .surfaceListRow()
                        }
                    } header: {
                        SectionLabel(L10n.string("page.lastRun"))
                    }
                    targetSection(automation)
                    Section {
                        Text(verbatim: automation.prompt)
                            .coderTextStyle(.body)
                            .textSelection(.enabled)
                            .surfaceListRow()
                    } header: {
                        SectionLabel(L10n.string("page.prompt"))
                    }
                    if automation.ownerID != userID || feed.organizations.count > 1 {
                        detailsSection(automation)
                    }
                } else if !model.failed, !isOffline {
                    ProgressView().frame(maxWidth: .infinity).surfaceListRow()
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(model.automation?.name ?? L10n.string("list.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: isOffline) {
            if isOffline { return }
            await model.poll()
        }
        .refreshable { await model.refresh() }
    }

    private func unavailable(_ key: String, _ image: String) -> some View {
        ContentUnavailableView(L10n.string(key), systemImage: image)
            .listRowBackground(Color.clear)
    }

    private func scheduleRow(_ automation: Automation, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            switch automation.kind {
            case .schedule:
                let schedule = texts.schedule(automation)
                Text(verbatim: schedule)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                if let cron = automation.cron,
                   !cron.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   cron != schedule {
                    Text(verbatim: cron)
                        .coderTextStyle(.code)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                if let zone = automation.timeZone,
                   !zone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(verbatim: zone)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                detailLine(automation, now: now)
            case .event:
                Text(verbatim: texts.scheduleLine(automation))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                detailLine(automation, now: now)
            case .unknown:
                Text(verbatim: texts.scheduleLine(automation))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
            }
        }
    }

    @ViewBuilder
    private func detailLine(_ automation: Automation, now: Date) -> some View {
        if let detail = texts.detail(automation, now: now) {
            Text(verbatim: detail)
                .coderTextStyle(.caption)
                .foregroundStyle(
                    automation.detail == .paused || automation.detail == .ended
                        ? CoderColor.warning : CoderColor.contentSecondary
                )
        }
    }

    @ViewBuilder
    private func targetSection(_ automation: Automation) -> some View {
        Section {
            switch automation.target {
            case .newChat(_, let projectID):
                Text(L10n.string("page.newChat"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .surfaceListRow()
                if let name = model.modelName {
                    labeledRow("page.model", resolvedName(name))
                }
                if projectID == nil {
                    labeledRow("page.project", L10n.string("page.none"))
                } else if let name = model.projectName {
                    labeledRow("page.project", resolvedName(name))
                }
            case .existingChat(let id, let title, let isArchived, let isReadable):
                if !isReadable {
                    Text(L10n.string("page.cannotSeeChat"))
                        .foregroundStyle(CoderColor.contentSecondary)
                        .surfaceListRow()
                } else if let id, UUID(uuidString: id) != nil {
                    Button { onOpenChat(id) } label: {
                        HStack(alignment: .top, spacing: CoderMetrics.space8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: title.isEmpty ? L10n.string("page.openChat") : title)
                                    .coderTextStyle(.rowTitle)
                                    .foregroundStyle(CoderColor.contentPrimary)
                                if isArchived {
                                    Text(L10n.string("page.archived"))
                                        .coderTextStyle(.caption)
                                        .foregroundStyle(CoderColor.contentSecondary)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .surfaceListRow()
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title.isEmpty ? L10n.string("page.openChat") : title)
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                        if isArchived {
                            Text(L10n.string("page.archived"))
                                .coderTextStyle(.caption)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                    .surfaceListRow()
                }
            case .unknown:
                Text(L10n.string("page.unknownTarget"))
                    .surfaceListRow()
            }
        } header: {
            SectionLabel(L10n.string("page.target"))
        }
    }

    @ViewBuilder
    private func detailsSection(_ automation: Automation) -> some View {
        Section {
            if automation.ownerID != userID {
                labeledRow("page.owner", automation.ownerName ?? automation.ownerID)
            }
            if feed.organizations.count > 1 {
                let organization = feed.organizations.first { $0.id == automation.organizationID }
                labeledRow(
                    "filter.organization",
                    organization.map(AutomationFeed.label) ?? automation.organizationID
                )
            }
        } header: {
            SectionLabel(L10n.string("page.details"))
        }
    }

    private func labeledRow(_ key: String, _ value: String) -> some View {
        LabeledContent {
            Text(verbatim: value)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        } label: {
            Text(verbatim: L10n.string(key))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
        }
        .surfaceListRow()
    }

    private func resolvedName(_ name: AutomationPageModel.ResolvedName) -> String {
        switch name {
        case .name(let value): return value
        case .missing: return L10n.string("page.notAvailable")
        }
    }
}
