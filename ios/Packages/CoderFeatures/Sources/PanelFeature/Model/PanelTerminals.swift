import CoderModels
import Foundation

/// A terminal tab the user opened: the `terminal` kind of the web's
/// `UserRightPanelTab` (`AP/utils/rightPanelTabs.ts`), stored under
/// `agents.right-panel-tabs.{chatId}` in the web's shape.
public struct PanelTerminalTab: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind = "terminal"
    public var label: String?
    public var reconnectionToken: String
    /// Run when the PTY session is first created; reattaching does not re-run it.
    public var initialCommand: String?
    /// The command app that opened it, used to dedupe tabs.
    public var sourceAppId: String?

    public init(id: String, label: String? = nil, reconnectionToken: String, initialCommand: String? = nil, sourceAppId: String? = nil) {
        self.id = id
        self.label = label
        self.reconnectionToken = reconnectionToken
        self.initialCommand = initialCommand
        self.sourceAppId = sourceAppId
    }

    static func builtIn(reconnectionToken: String) -> PanelTerminalTab {
        PanelTerminalTab(id: builtInID, reconnectionToken: reconnectionToken)
    }

    static let builtInID = "terminal"

    /// `createUserRightPanelTabId("terminal")`.
    static func make(label: String? = nil, initialCommand: String? = nil, sourceAppId: String? = nil) -> PanelTerminalTab {
        PanelTerminalTab(
            id: "terminal-\(UUID().uuidString.lowercased())",
            label: label,
            reconnectionToken: UUID().uuidString.lowercased(),
            initialCommand: initialCommand,
            sourceAppId: sourceAppId
        )
    }
}

/// A preview tab an `open_preview` call opened: the `preview` kind of the
/// web's `UserRightPanelTab` (`AP/utils/rightPanelTabs.ts:68-76`), stored
/// with the terminal tabs in the web's shape.
public struct PanelPreviewTab: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind = "preview"
    public var label: String
    public var workspaceId: String
    public var agentName: String
    public var slug: String
    public var urlPath: String?
    /// Published by the agent and not opened yet, so nothing of it loads
    /// (DECISIONS.md P100). Not on the web.
    public var isWaiting: Bool?

    public init(id: String, label: String, workspaceId: String, agentName: String, slug: String, urlPath: String? = nil) {
        self.id = id
        self.label = label
        self.workspaceId = workspaceId
        self.agentName = agentName
        self.slug = slug
        self.urlPath = urlPath
    }

    /// `createUserRightPanelTabId("preview")` over the call's `NewPreviewTab`.
    static func make(_ target: AppPreviewTarget) -> PanelPreviewTab {
        PanelPreviewTab(
            id: "preview-\(UUID().uuidString.lowercased())",
            label: target.title,
            workspaceId: target.workspaceID,
            agentName: target.agentName,
            slug: target.slug,
            urlPath: target.urlPath
        )
    }

    /// The same preview: `openPreviewTab` (`AgentChatPageView.tsx:577-583`).
    func opens(_ target: AppPreviewTarget) -> Bool {
        agentName == target.agentName && slug == target.slug && urlPath == target.urlPath
    }

    func target(id: String) -> AppPreviewTarget {
        AppPreviewTarget(id: id, title: label, workspaceID: workspaceId, agentName: agentName, slug: slug, urlPath: urlPath)
    }
}

/// The user tabs under `agents.right-panel-tabs.{chatId}`: terminals, then
/// previews.
enum PanelUserTabs {
    /// `isUserRightPanelTab` (`rightPanelTabs.ts:91-145`) for the two kinds
    /// the app opens; every other entry is dropped.
    static func decode(_ value: String?) -> (terminals: [PanelTerminalTab], previews: [PanelPreviewTab]) {
        guard let data = value?.data(using: .utf8),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return ([], []) }
        var terminals: [PanelTerminalTab] = []
        var previews: [PanelPreviewTab] = []
        for entry in entries {
            switch entry {
            case .terminal(let tab): terminals.append(tab)
            case .preview(let tab): previews.append(tab)
            case .other: break
            }
        }
        return (terminals, previews)
    }

    static func encode(terminals: [PanelTerminalTab], previews: [PanelPreviewTab]) -> String {
        let entries = terminals.map(Entry.terminal) + previews.map(Entry.preview)
        let data = (try? JSONEncoder().encode(entries)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private enum Entry: Codable {
        case terminal(PanelTerminalTab)
        case preview(PanelPreviewTab)
        case other

        private enum Keys: String, CodingKey { case kind }

        init(from decoder: any Decoder) throws {
            let kind = try? decoder.container(keyedBy: Keys.self).decode(String.self, forKey: .kind)
            switch kind {
            case "terminal":
                self = (try? PanelTerminalTab(from: decoder)).map(Entry.terminal) ?? .other
            case "preview":
                let tab = try? PanelPreviewTab(from: decoder)
                self = tab.flatMap { $0.agentName.isEmpty ? nil : Entry.preview($0) } ?? .other
            default:
                self = .other
            }
        }

        func encode(to encoder: any Encoder) throws {
            switch self {
            case .terminal(let tab): try tab.encode(to: encoder)
            case .preview(let tab): try tab.encode(to: encoder)
            case .other: break
            }
        }
    }
}

/// A terminal tab as shown: `nameUnlabeledTerminals` names unlabeled ones
/// "Terminal", "Terminal 2", ... by position, so closing one renumbers the
/// rest (`AP/AgentChatPage/AgentChatPageView.tsx:903-919`).
public struct PanelTerminalItem: Hashable, Sendable, Identifiable {
    public var tab: PanelTerminalTab
    public var label: String
    public var id: String { tab.id }

    static func name(_ tabs: [PanelTerminalTab]) -> [PanelTerminalItem] {
        var number = 0
        return tabs.map { tab in
            if let label = tab.label { return PanelTerminalItem(tab: tab, label: label) }
            number += 1
            let label = number == 1 ? L10n.string("panel.terminal.name") : L10n.format("panel.terminal.numbered", number)
            return PanelTerminalItem(tab: tab, label: label)
        }
    }
}

/// An entry of the "Add panel" menu after "New terminal"
/// (`AP/components/RightPanel/RightPanelAddTabControl.tsx`).
public struct PanelAppItem: Identifiable, Hashable, Sendable {
    public enum Action: Hashable, Sendable {
        /// A command app: opens a terminal tab that runs the command.
        case terminal
        case open(URL)
        /// The app's URL would carry the session token; it is not offered.
        case blocked
    }

    public var app: WorkspaceApp
    public var action: Action
    public var id: String { app.id }
    public var label: String { app.displayName ?? app.slug }
}

/// A listening port in the menu's ports section.
public struct PanelPortItem: Identifiable, Hashable, Sendable {
    public var port: Int
    public var processName: String
    public var url: URL?
    public var id: Int { port }
}
