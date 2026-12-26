import Foundation

/// A preview an `open_preview` call published: the web's `NewPreviewTab`
/// (`utils/rightPanelTabs.ts`), parsed by `parseOpenPreviewResult`.
public struct AppPreviewTarget: Hashable, Identifiable, Sendable {
    /// The tool call that published it.
    public var id: String
    public var title: String
    public var workspaceID: String
    public var agentName: String
    /// The preview's app slug, such as `preview--8080`.
    public var slug: String
    /// The path and query the preview opens at; nil opens the root.
    public var urlPath: String?

    public init(id: String, title: String, workspaceID: String, agentName: String, slug: String, urlPath: String? = nil) {
        self.id = id
        self.title = title
        self.workspaceID = workspaceID
        self.agentName = agentName
        self.slug = slug
        self.urlPath = urlPath
    }

    /// The address and sign-in body. The app has no proxy selection, so the
    /// region is left out, which picks the primary.
    public var request: AppPreviewSignInRequest {
        AppPreviewSignInRequest(agentName: agentName, previewSlug: slug, urlPath: urlPath)
    }
}

/// `AppPreviewSignInRequest` (`codersdk/apppreviews.go`).
public struct AppPreviewSignInRequest: Codable, Hashable, Sendable {
    public var agentName: String
    public var previewSlug: String
    public var urlPath: String?
    /// Empty picks the primary region.
    public var regionID: String?

    public init(agentName: String, previewSlug: String, urlPath: String? = nil, regionID: String? = nil) {
        self.agentName = agentName
        self.previewSlug = previewSlug
        self.urlPath = urlPath
        self.regionID = regionID
    }

    enum CodingKeys: String, CodingKey {
        case agentName = "agent_name"
        case previewSlug = "preview_slug"
        case urlPath = "url_path"
        case regionID = "region_id"
    }
}

/// `AppPreviewSignInResponse`: how a client frames a preview.
public struct AppPreviewSignInResponse: Codable, Hashable, Sendable {
    /// From sign-in, it also carries a short-lived sign-in token.
    public var url: String
    /// The only origin the frame may load.
    public var origin: String
    /// The iframe `sandbox` to frame the preview with.
    public var sandbox: String

    public init(url: String, origin: String, sandbox: String) {
        self.url = url
        self.origin = origin
        self.sandbox = sandbox
    }
}

/// `AppPreviewWatchEvent`: sent when the preview watch opens and after a
/// change on disk that may affect the preview.
public struct AppPreviewWatchEvent: Codable, Hashable, Sendable {
    /// Only equality has a meaning. Every connection starts with a new one,
    /// even when no file changed.
    public var revision: String
    /// Some served paths do not report their changes.
    public var truncated: Bool?

    /// The close code for a preview that cannot be watched, such as a port.
    public static let unavailableCloseCode = 4004
}
