#if DEBUG
import CoderAPI
import CoderModels
import DesignKit
import Foundation
import PortsFeature
import SettingsFeature
import SwiftUI
import os

/// The workspace proxy region with five canned regions and latencies, no
/// network: the list, the Settings row in each of its states and a
/// workspace whose links go through Sydney.
@MainActor
enum ProxyHarness {
    nonisolated static let screenIDs = [
        "Debug-WorkspaceProxy", "Debug-WorkspaceProxy-Refreshing",
        "Debug-Settings-Proxy", "Debug-Settings-Proxy-Auto", "Debug-Settings-Proxy-Fallback",
        "Debug-WorkspaceDetail-Proxy",
    ]

    nonisolated static let regions: [Region] = [
        region("6f1c2a0e-0000-4000-8000-0000000001e1", "primary", "Primary", "1f3e1", wildcard: "*.apps.coder.example.com"),
        region("6f1c2a0e-0000-4000-8000-0000000001e2", "sydney", "Sydney", "1f1e6-1f1fa"),
        region("6f1c2a0e-0000-4000-8000-0000000001e3", "sao-paulo", "São Paulo", "1f1e7-1f1f7"),
        region("6f1c2a0e-0000-4000-8000-0000000001e4", "frankfurt", "Frankfurt", "1f1e9-1f1ea", healthy: false),
        region("6f1c2a0e-0000-4000-8000-0000000001e5", "tokyo", "Tokyo", "1f1ef-1f1f5"),
    ]

    nonisolated static let latencies: [String: Double] = ["primary": 120, "sydney": 38, "sao-paulo": 410]

    nonisolated static func region(_ id: String, _ name: String, _ display: String, _ emoji: String, healthy: Bool = true, wildcard: String? = nil) -> Region {
        let host = name == "primary" ? "coder.example.com" : "\(name).coder.example.com"
        return Region(
            id: id, name: name, displayName: display, iconURL: "/emojis/\(emoji).png", healthy: healthy,
            pathAppURL: "https://\(host)", wildcardHostname: wildcard ?? "*.\(host)"
        )
    }

    /// `saved` is a region name; while `hangs` is true every check stays
    /// pending.
    static func model(saved: String?, auto: Bool = false, hangs: LockedValue<Bool> = LockedValue(false)) -> WorkspaceProxyModel {
        let choice = saved.flatMap { name in regions.first { $0.name == name } }.map { ProxyChoice(id: $0.id, auto: auto) }
        return WorkspaceProxyModel(
            service: WorkspaceProxyService(
                regions: { RegionsResponse(regions: regions) },
                latency: LatencyProbe { region in
                    if hangs.value { try? await Task.sleep(for: .seconds(3600)) }
                    try? await Task.sleep(for: .milliseconds(150))
                    return latencies[region.name].map { ProxyLatency(milliseconds: $0, accurate: true, at: .now) }
                }
            ),
            store: .inMemory(choice)
        )
    }

    static func screen(_ id: String) -> AnyView? {
        let view: AnyView
        switch id {
        case "Debug-WorkspaceProxy":
            view = AnyView(HarnessSettings(route: .workspaceProxy, proxies: model(saved: "sydney")))
        case "Debug-WorkspaceProxy-Refreshing":
            // Checked once, then "Refresh latencies" with every check
            // pending: the rows keep the last order.
            let hangs = LockedValue(false)
            let proxies = model(saved: "sydney", hangs: hangs)
            Task {
                await proxies.load()
                await proxies.refreshLatencies()
                hangs.value = true
                await proxies.refreshLatencies(force: true)
            }
            view = AnyView(HarnessSettings(route: .workspaceProxy, proxies: proxies))
        case "Debug-Settings-Proxy":
            view = AnyView(HarnessSettings(proxies: preloaded(model(saved: "sydney"))))
        case "Debug-Settings-Proxy-Auto":
            // Nothing saved: the first load checks every region and picks.
            view = AnyView(HarnessSettings(proxies: model(saved: nil)))
        case "Debug-Settings-Proxy-Fallback":
            view = AnyView(HarnessSettings(proxies: model(saved: "frankfurt")))
        case "Debug-WorkspaceDetail-Proxy":
            let proxies = model(saved: "sydney")
            view = AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), proxies: proxies).task {
                await logLinks(proxies)
            })
        default:
            return nil
        }
        return AnyView(view.environment(\.remoteIcons, IconPickerHarness.store))
    }

    /// The links the detail screen builds, for the run's log.
    private static func logLinks(_ proxies: WorkspaceProxyModel) async {
        await proxies.load()
        let deployment = URL(string: "https://coder.example.com")!
        guard let workspace = try? await WorkspacesHarness.service(now: .now).workspace("jordan", "coder-dev-jordan"),
              let agent = workspace.latestBuild.resources.lazy.flatMap({ $0.agents ?? [] }).first else { return }
        let port = WorkspaceAppLink.port(3000, agent: agent, workspace: workspace, deployment: deployment, region: proxies.region)
        let apps = WorkspaceAppLink.visibleApps(agent).map {
            WorkspaceAppLink(app: $0, workspace: workspace, agent: agent, deployment: deployment, region: proxies.region)
        }
        let appURLs = apps.compactMap { if case .url(let url) = $0 { url.absoluteString } else { nil } }
        Logger(subsystem: "com.coder.ios", category: "proxy").info(
            "PROXYLINK region=\(proxies.region?.name ?? "-", privacy: .public) port=\(port?.absoluteString ?? "-", privacy: .public) apps=\(appURLs.joined(separator: ","), privacy: .public)"
        )
    }

    /// Latencies already in, as when Settings is opened a while after launch.
    private static func preloaded(_ model: WorkspaceProxyModel) -> WorkspaceProxyModel {
        Task {
            await model.load()
            await model.refreshLatencies()
        }
        return model
    }
}
#endif
