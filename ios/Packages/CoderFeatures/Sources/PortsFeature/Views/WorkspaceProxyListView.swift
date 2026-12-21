import CoderModels
import DesignKit
import SwiftUI

/// Settings › Workspace proxy: the web's region menu
/// (`modules/dashboard/Navbar/ProxyMenu.tsx:117-215`) as a list.
public struct WorkspaceProxyListView: View {
    let model: WorkspaceProxyModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(model: WorkspaceProxyModel) {
        self.model = model
    }

    public static var title: String { L10n.string("proxy.title") }

    public var body: some View {
        List {
            Section {
                ForEach(model.sortedRegions) { region in
                    row(region)
                }
            } header: {
                VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                    Text(L10n.string("proxy.heading"))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    Text(L10n.string("proxy.help"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .textCase(nil)
                .padding(.horizontal, -16)
                .padding(.bottom, CoderMetrics.space8)
            } footer: {
                VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                    if let auto = model.isAutoSelected ? model.region : nil {
                        footer(L10n.format("proxy.auto.footer", auto.displayName))
                    }
                    if model.regions.contains(where: { !$0.healthy }) {
                        footer(L10n.string("proxy.unhealthy.footer"))
                    }
                }
            }
            Section {
                Button {
                    Task { await model.refreshLatencies(force: true) }
                } label: {
                    HStack {
                        Text(L10n.string("proxy.refresh"))
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                        Spacer(minLength: 0)
                        if model.isRefreshingLatencies { ProgressView() }
                    }
                }
                .disabled(model.isRefreshingLatencies)
                .surfaceListRow(minHeight: 50)
            } footer: {
                if model.isRefreshingLatencies || model.hasRefreshedLatencies {
                    footer(L10n.string(model.isRefreshingLatencies ? "proxy.refreshing" : "proxy.refreshed"))
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.refetchRegionsIfStale()
            await model.refreshLatencies()
        }
    }

    private func row(_ region: Region) -> some View {
        let isInUse = model.region?.id == region.id
        return Button {
            model.select(region)
        } label: {
            HStack(spacing: CoderMetrics.space12) {
                RegionIcon(icon: region.iconURL)
                // At accessibility sizes the status goes under the name, so
                // the name keeps the row's width.
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                        name(region)
                        status(region)
                    }
                    Spacer(minLength: 0)
                } else {
                    name(region)
                    Spacer(minLength: CoderMetrics.space8)
                    status(region)
                }
                // Reserved on every row so the latencies line up, except at
                // accessibility sizes, where the names need the width.
                if isInUse || !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CoderColor.contentPrimary)
                        .opacity(isInUse ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!region.healthy)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isInUse ? .isSelected : [])
        .surfaceListRow(minHeight: 50)
    }

    private func name(_ region: Region) -> some View {
        Text(verbatim: region.displayName)
            .coderTextStyle(.rowTitle)
            .foregroundStyle(region.healthy ? CoderColor.contentPrimary : CoderColor.contentSecondary)
    }

    @ViewBuilder
    private func status(_ region: Region) -> some View {
        if !region.healthy {
            Text(L10n.string("proxy.unhealthy"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.destructive)
        } else if model.isRefreshingLatencies {
            ProgressView().controlSize(.small)
        } else {
            let latency = model.latencies[region.id]
            Text(verbatim: latency.map { Self.milliseconds($0) } ?? L10n.string("proxy.latency.unavailable"))
                .coderTextStyle(.caption)
                .monospacedDigit()
                .foregroundStyle(Self.color(ProxyLatencyLevel(milliseconds: latency?.milliseconds)))
        }
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
    }

    static func milliseconds(_ latency: ProxyLatency) -> String {
        L10n.format("proxy.latency", Int(latency.milliseconds.rounded()))
    }

    static func color(_ level: ProxyLatencyLevel) -> Color {
        switch level {
        case .good: CoderColor.success
        case .warning: CoderColor.warning
        case .critical: CoderColor.destructive
        case .unknown: CoderColor.contentSecondary
        }
    }
}

extension WorkspaceProxyModel {
    /// The Settings row's value: the region in use, "(auto)" while the app's
    /// pick stands, the unhealthy region the primary stands in for, and the
    /// latency when known.
    public var settingsValue: String {
        guard let region else { return "" }
        let name = if let saved = unhealthySavedRegion {
            L10n.format("proxy.fallback", region.displayName, saved.displayName)
        } else if isAutoSelected {
            L10n.format("proxy.auto", region.displayName)
        } else {
            region.displayName
        }
        guard let latency = latencies[region.id] else { return name }
        return L10n.format("proxy.value", name, WorkspaceProxyListView.milliseconds(latency))
    }
}

/// A region's `icon_url` at the size of a Settings row's glyph, scaling
/// with Dynamic Type as those do; a globe until it loads or when it fails.
private struct RegionIcon: View {
    let icon: String
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 24
    @Environment(\.remoteIcons) private var store

    var body: some View {
        Group {
            if let image = store?.image(for: icon) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: "globe")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .frame(width: side, height: side)
        .task(id: icon) { store?.load(icon) }
        .accessibilityHidden(true)
    }
}
