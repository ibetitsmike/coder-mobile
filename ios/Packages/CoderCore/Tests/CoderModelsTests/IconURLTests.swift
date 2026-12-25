import CoderModels
import Foundation
import Testing

struct IconURLTests {
    private let deployment = URL(string: "https://coder.example.com")!

    private func resolve(_ icon: String) -> String? {
        IconURL.resolve(icon, deployment: deployment)?.absoluteString
    }

    @Test func pathResolvesAgainstTheDeployment() {
        #expect(resolve("/emojis/1f916.png") == "https://coder.example.com/emojis/1f916.png")
        #expect(resolve(" /emojis/1f527.png\n") == "https://coder.example.com/emojis/1f527.png")
    }

    @Test func fullURLIsKept() {
        #expect(resolve("https://icons.example.org/docs.png?v=2") == "https://icons.example.org/docs.png?v=2")
        #expect(resolve("http://icons.example.org/a.webp") == "http://icons.example.org/a.webp")
    }

    @Test func deploymentPathDoesNotPrefixARootPath() {
        let url = IconURL.resolve("/emojis/1f60d.png", deployment: URL(string: "https://coder.example.com/agents/")!)
        #expect(url?.absoluteString == "https://coder.example.com/emojis/1f60d.png")
    }

    @Test func undrawableValuesHaveNoURL() {
        #expect(resolve("") == nil)
        #expect(resolve("   ") == nil)
        #expect(resolve("data:image/png;base64,AAAA") == nil)
        #expect(resolve("file:///etc/passwd") == nil)
        #expect(resolve("javascript:alert(1)") == nil)
    }

    @Test func svgResolves() {
        #expect(resolve("/icon/docker.svg") == "https://coder.example.com/icon/docker.svg")
        #expect(resolve("/icon/github.svg?monochrome") == "https://coder.example.com/icon/github.svg?monochrome")
        #expect(resolve("https://icons.example.org/logo.SVG") == "https://icons.example.org/logo.SVG")
    }

    @Test func emojiPathParsesCodePoints() {
        #expect(IconURL.emoji("/emojis/1f916.png", deployment: deployment) == "\u{1F916}")
        #expect(IconURL.emoji("/emojis/263a-fe0f.png", deployment: deployment) == "\u{263A}\u{FE0F}")
        #expect(IconURL.emoji("/emojis/1f93c-200d-2642-fe0f.png", deployment: deployment) == "\u{1F93C}\u{200D}\u{2642}\u{FE0F}")
        #expect(IconURL.emoji("https://coder.example.com/emojis/1f44b-1f3fd.png", deployment: deployment) == "\u{1F44B}\u{1F3FD}")
    }

    @Test func invalidEmojiCodePointIsNil() {
        for icon in [
            "/emojis/110000.png", "/emojis/zz.png", "/emojis/d83d.png", "/emojis/1f916--fe0f.png",
            "/emojis/1F916.png", "/emojis/41.png", "/emojis/1f916.png?x", "/emojis/1f916.svg",
            "https://other.example.org/emojis/1f916.png", "/icon/docker.svg",
        ] {
            #expect(IconURL.emoji(icon, deployment: deployment) == nil, "\(icon)")
        }
    }

    @Test func valueForEmojiDropsPresentationFE0F() {
        #expect(IconURL.value(forEmoji: "\u{1F916}") == "/emojis/1f916.png")
        // Emojibase writes FE0F after every character; the Apple file keeps
        // it only after one that defaults to text.
        #expect(IconURL.value(forEmoji: "\u{263A}\u{FE0F}") == "/emojis/263a-fe0f.png")
        #expect(IconURL.value(forEmoji: "\u{1F93C}\u{FE0F}\u{200D}\u{2642}\u{FE0F}") == "/emojis/1f93c-200d-2642-fe0f.png")
        #expect(IconURL.value(forEmoji: "#\u{FE0F}\u{20E3}") == "/emojis/0023-fe0f-20e3.png")
    }

    @Test func iconModeFromQueryAndBuiltinMap() {
        let monochrome = "grayscale(100%) contrast(0%) brightness(250%)"
        let invert = "invert(1) hue-rotate(180deg)"
        func filter(_ icon: String) -> String? { IconURL.themeFilter(icon, deployment: deployment, isDark: true) }
        #expect(filter("/icon/github.svg") == monochrome)
        #expect(filter("https://coder.example.com/icon/github.svg") == monochrome)
        #expect(filter("https://other.example.org/icon/github.svg") == nil)
        #expect(filter("/icon/docker.svg") == nil)
        #expect(filter("/icon/jupyter.svg") == invert)
        // White icons need nothing on a dark background, so the tuning is dropped.
        #expect(filter("/icon/aws.svg") == nil)
        #expect(filter("/icon/github.svg?blackWithColor") == invert)
        #expect(filter("/icon/github.svg?v=2") == nil)
        #expect(filter("https://other.example.org/logo.svg?monochrome") == monochrome)
        #expect(filter("/icon/x.svg?blackWithColor&brightness=1.5") == "\(invert) brightness(1.5)")
        #expect(filter("/icon/x.svg?blackWithColor&brightness=80%25") == "\(invert) brightness(80%)")
        #expect(filter("/icon/x.svg?blackWithColor&brightness=1.5;x") == invert)
        #expect(filter("/icon/x.svg?blackWithColor&brightness=-1") == invert)
    }

    @Test func lightThemeTurnsWhiteIconsDark() {
        func filter(_ icon: String) -> String? { IconURL.themeFilter(icon, deployment: deployment, isDark: false) }
        #expect(filter("/icon/github.svg") == "grayscale(100%) contrast(0%) brightness(40%)")
        #expect(filter("/icon/aws.svg") == "invert(1) hue-rotate(180deg) brightness(1.5)")
        #expect(filter("/icon/jupyter.svg") == nil)
        #expect(filter("/icon/docker.svg") == nil)
    }
}
