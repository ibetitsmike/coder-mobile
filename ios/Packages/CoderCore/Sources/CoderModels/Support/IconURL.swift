import Foundation

/// Where an `icon` field (a project's, for one) points. The web draws it
/// with `<img src>` (`ChatProjectIcon.tsx:25-33`), so a path such as
/// `/emojis/1f916.png` resolves against the deployment and a full URL is
/// used as it is.
public enum IconURL {
    /// Nil for an empty value or a scheme other than http and https: the
    /// caller shows its fallback.
    public static func resolve(_ icon: String, deployment: URL) -> URL? {
        let value = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let url = URL(string: value, relativeTo: deployment)?.absoluteURL else { return nil }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host() != nil else { return nil }
        return url
    }

    /// The emoji a deployment's `/emojis/<code points>.png` value names, as
    /// the web reads it for the preview's alt text (`IconField.tsx:24-35`).
    /// Nil for any other value and for code points that are not an emoji.
    public static func emoji(_ icon: String, deployment: URL) -> String? {
        guard let url = resolve(icon, deployment: deployment), url.query == nil, sameOrigin(url, deployment) else { return nil }
        let path = url.path(percentEncoded: true)
        guard path.hasPrefix("/emojis/"), path.hasSuffix(".png") else { return nil }
        let hex = path.dropFirst("/emojis/".count).dropLast(".png".count)
        var scalars = String.UnicodeScalarView()
        for part in hex.split(separator: "-", omittingEmptySubsequences: false) {
            guard (1...6).contains(part.count), part.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
                  let value = UInt32(part, radix: 16), let scalar = Unicode.Scalar(value)
            else { return nil }
            scalars.append(scalar)
        }
        guard scalars.first?.properties.isEmoji == true else { return nil }
        return String(scalars)
    }

    /// The value the web stores for a picked emoji (`emojiData.ts:31-47`):
    /// the Apple PNG's file name, which keeps FE0F only after characters
    /// that default to text presentation.
    public static func value(forEmoji emoji: String) -> String {
        let scalars = Array(emoji.unicodeScalars)
        let kept = scalars.indices.filter { index in
            !(scalars[index].value == 0xFE0F && index > 0 && scalars[index - 1].properties.isEmojiPresentation)
        }
        let hex = kept.map { index in
            let digits = String(scalars[index].value, radix: 16)
            return String(repeating: "0", count: max(0, 4 - digits.count)) + digits
        }
        return "/emojis/\(hex.joined(separator: "-")).png"
    }

    /// The CSS filter the web's dark or light theme draws the icon with
    /// (`theme/externalImages.ts`): set by the URL's query, else by the
    /// built-in map for the deployment's own icons. Nil draws it as it is.
    public static func themeFilter(_ icon: String, deployment: URL, isDark: Bool) -> String? {
        guard let url = resolve(icon, deployment: deployment) else { return nil }
        if let query = url.query, !query.isEmpty {
            return filter(forParameters: query, isDark: isDark)
        }
        guard sameOrigin(url, deployment), let parameters = builtinParameters[url.path(percentEncoded: true)] else { return nil }
        return filter(forParameters: parameters, isDark: isDark)
    }

    private static func filter(forParameters query: String, isDark: Bool) -> String? {
        let items = URLComponents(string: "?" + query)?.queryItems ?? []
        let names = Set(items.map(\.name))
        if names.contains("monochrome") { return "grayscale(100%) contrast(0%) brightness(\(isDark ? 250 : 40)%)" }
        // White icons already read on a dark background, black ones on a light one.
        let mode = names.contains("whiteWithColor") ? "whiteWithColor" : "blackWithColor"
        guard names.contains(mode), isDark == (mode == "blackWithColor") else { return nil }
        let base = "invert(1) hue-rotate(180deg)"
        let brightness = items.first { $0.name == "brightness" }?.value ?? ""
        guard brightness.wholeMatch(of: /\d+(\.\d+)?%?/) != nil else { return base }
        return "\(base) brightness(\(brightness))"
    }

    private static func sameOrigin(_ url: URL, _ deployment: URL) -> Bool {
        url.scheme?.lowercased() == deployment.scheme?.lowercased()
            && url.host()?.lowercased() == deployment.host()?.lowercased()
            && url.port == deployment.port
    }

    /// `defaultParametersForBuiltinIcons` in `theme/externalImages.ts`.
    static let builtinParameters: [String: String] = [
        "/icon/amp.svg": "monochrome",
        "/icon/apple.svg": "monochrome",
        "/icon/apple-black.svg": "monochrome",
        "/icon/auggie.svg": "monochrome",
        "/icon/anthropic.svg": "monochrome",
        "/icon/auto-dev-server.svg": "monochrome",
        "/icon/aws-monochrome.svg": "monochrome",
        "/icon/aws.png": "whiteWithColor&brightness=1.5",
        "/icon/aws.svg": "whiteWithColor&brightness=1.5",
        "/icon/coder.svg": "monochrome",
        "/icon/container.svg": "monochrome",
        "/icon/copyparty.svg": "blackWithColor",
        "/icon/delta.svg": "monochrome",
        "/icon/database.svg": "monochrome",
        "/icon/devcontainers.svg": "monochrome",
        "/icon/devin.svg": "monochrome",
        "/icon/docker-white.svg": "monochrome",
        "/icon/folder.svg": "monochrome",
        "/icon/gemini-monochrome.svg": "monochrome",
        "/icon/github-copilot.svg": "whiteWithColor",
        "/icon/github.svg": "monochrome",
        "/icon/image.svg": "monochrome",
        "/icon/jupyter.svg": "blackWithColor",
        "/icon/kasmvnc.svg": "whiteWithColor",
        "/icon/kilo-code.svg": "blackWithColor",
        "/icon/kiro.svg": "whiteWithColor",
        "/icon/linear.svg": "monochrome",
        "/icon/memory.svg": "monochrome",
        "/icon/mux.svg": "monochrome",
        "/icon/nexus-repository.svg": "blackWithColor",
        "/icon/nixos-trans.svg": "whiteWithColor",
        "/icon/okta.svg": "monochrome",
        "/icon/openai-codex.svg": "monochrome",
        "/icon/openai.svg": "monochrome",
        "/icon/opencode.svg": "whiteWithColor",
        "/icon/openrouter.svg": "monochrome",
        "/icon/openwebui.svg": "monochrome",
        "/icon/roo-code.svg": "whiteWithColor",
        "/icon/rust.svg": "monochrome",
        "/icon/tasks.svg": "monochrome",
        "/icon/terminal.svg": "monochrome",
        "/icon/vercel.svg": "whiteWithColor",
        "/icon/widgets.svg": "monochrome",
        "/icon/windsurf.svg": "monochrome",
        "/icon/xum.svg": "monochrome",
        "/icon/zed.svg": "monochrome",
    ]
}
