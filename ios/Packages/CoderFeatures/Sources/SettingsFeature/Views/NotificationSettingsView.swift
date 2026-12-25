import CoderNotifications
import DesignKit
import SwiftUI
import UIKit

/// The Settings "Notifications" screen: screen 06's toggles and the
/// completion sound (docs/10 screen 17, D21).
public struct NotificationSettingsView: View {
    let model: NotificationSettingsModel
    let dashboardURL: URL
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(model: NotificationSettingsModel, dashboardURL: URL) {
        self.model = model
        self.dashboardURL = dashboardURL
    }

    public var body: some View {
        List {
            if model.isDenied { deniedSection }
            Section {
                toggle(\.questions, icon: NotificationKindGlyph(.question), title: "notifications.questions", caption: "notifications.questions.caption")
                toggle(\.finishedTurns, icon: NotificationKindGlyph(.finishedTurn), title: "notifications.finished", caption: nil)
                toggle(\.buildFailures, icon: NotificationKindGlyph(.buildFailure), title: "notifications.build_failures", caption: "notifications.build_failures.caption")
            } header: {
                SectionLabel(L10n.string("notifications.notify_me_when")).padding(.horizontal, -16)
            } footer: {
                footer(L10n.string(model.isPushActive ? "notifications.delivery.server" : "notifications.delivery"))
            }
            if model.isPushActive { testSection }
            Section {
                toggle(\.workingChats, icon: Image(systemName: "platter.filled.top.iphone").font(.system(size: 20)).foregroundStyle(CoderColor.contentSecondary).frame(width: 24), title: "notifications.working", caption: nil)
            } footer: {
                footer(L10n.string("notifications.working.footer"))
            }
            Section {
                Picker(L10n.string("notifications.interval"), selection: Binding(
                    get: { model.settings.interval }, set: model.setInterval
                )) {
                    ForEach(NotificationSettings.Interval.allCases, id: \.self) { interval in
                        Text(Duration.seconds(interval.seconds), format: .units(allowed: [.hours, .minutes], width: .wide))
                            .tag(interval)
                    }
                }
                .pickerStyle(.menu)
                .surfaceListRow(minHeight: 50)
            } footer: {
                footer(L10n.string("notifications.interval.footer"))
            }
            Section {
                toggle(\.completionSound, icon: Image(systemName: "speaker.wave.2").font(.system(size: 20)).foregroundStyle(CoderColor.contentSecondary).frame(width: 24), title: "notifications.sound", caption: nil)
            } footer: {
                footer(L10n.string("notifications.sound.footer"))
            }
            Section {
                DashboardLinkRow(title: L10n.string("settings.dashboard.notifications"), url: dashboardURL)
            } footer: {
                footer(L10n.string("settings.dashboard.notifications.footer"))
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("notifications.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.checkAuthorization() }
    }

    private var deniedSection: some View {
        Section {
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                Text(L10n.string("notifications.denied"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                Button(L10n.string("notifications.open_settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            }
            .padding(.vertical, CoderMetrics.space8)
            .surfaceListRow()
        }
    }

    private var testSection: some View {
        Section {
            Button {
                Task { await model.sendTest() }
            } label: {
                HStack {
                    Text(L10n.string("notifications.test"))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    Spacer()
                    if model.pushTest == .sending { ProgressView() }
                }
            }
            .disabled(model.pushTest == .sending)
            .surfaceListRow(minHeight: 50)
        } footer: {
            switch model.pushTest {
            case .sent:
                footer(L10n.string("notifications.test.sent"))
            case .failed(let detail):
                footer([L10n.string("notifications.test.failed"), detail].compactMap { $0 }.joined(separator: "\n"), color: CoderColor.destructive)
            case .idle, .sending:
                EmptyView()
            }
        }
    }

    private func toggle(
        _ keyPath: WritableKeyPath<NotificationSettings, Bool>,
        icon: some View,
        title: String,
        caption: String?
    ) -> some View {
        let text = VStack(alignment: .leading, spacing: 2) {
            Text(L10n.string(title))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            if let caption {
                Text(L10n.string(caption))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        return Toggle(isOn: Binding(get: { model.settings[keyPath: keyPath] }, set: { model.set(keyPath, $0) })) {
            if dynamicTypeSize.isAccessibilitySize {
                // A Label here indents the first line of each text by the
                // icon; above the text, every line starts at the same x.
                VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                    icon
                    text
                }
            } else {
                Label { text } icon: { icon }
            }
        }
        .toggleStyle(.coderSwitch)
        .surfaceListRow(minHeight: 50)
    }

    private func footer(_ text: String, color: Color = CoderColor.contentSecondary) -> some View {
        Text(text)
            .coderTextStyle(.caption)
            .foregroundStyle(color)
    }
}
