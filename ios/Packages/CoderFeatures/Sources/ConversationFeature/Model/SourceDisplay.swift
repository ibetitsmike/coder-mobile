import Foundation

/// `getSourceDisplay` (`tools/WebSearchSources.tsx:102-125`): the title, or
/// the host and path when there is none, so pages from one site stay
/// distinguishable. Only http and https URLs become links, because provider
/// URLs with other schemes must not open.
struct SourceDisplay: Hashable, Sendable {
    var label: String
    var link: URL?
    /// The list item's second line: the host for a link, else the raw URL
    /// (`WebSearchSources.tsx:209-212`).
    var subtitle: String

    init(_ source: SourceLink) {
        let url = URL(string: source.url)
        let scheme = url?.scheme?.lowercased()
        let hostname = url?.host() ?? ""
        let path = url?.path(percentEncoded: true) ?? ""
        label = nonEmpty(source.title) ?? (hostname.isEmpty ? source.url : hostname + (path == "/" ? "" : path))
        link = scheme == "http" || scheme == "https" ? url : nil
        subtitle = link == nil ? source.url : hostname
    }
}

/// `WebSearchSources`'s `unique` (`WebSearchSources.tsx:19-28`): the first
/// source for each non-empty URL.
func uniqueSources(_ sources: [SourceLink]) -> [SourceLink] {
    var seen = Set<String>()
    return sources.filter { !$0.url.isEmpty && seen.insert($0.url).inserted }
}
