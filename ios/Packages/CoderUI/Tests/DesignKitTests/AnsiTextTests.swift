import Foundation
import SwiftUI
import Testing
@testable import DesignKit

@Suite("ANSI text")
struct AnsiTextTests {
    @Test("Plain text is one unstyled span")
    func plain() {
        #expect(Ansi.spans("hello") == [AnsiSpan(text: "hello", style: AnsiStyle())])
        #expect(Ansi.spans("") == [])
    }

    @Test("Red then plain after reset")
    func redThenPlain() {
        var red = AnsiStyle()
        red.foreground = .palette(1)
        let spans = Ansi.spans("\u{1B}[31mred\u{1B}[0m plain")
        #expect(spans == [AnsiSpan(text: "red", style: red), AnsiSpan(text: " plain", style: AnsiStyle())])
    }

    @Test("Bold with a bright color")
    func boldBright() {
        var style = AnsiStyle()
        style.bold = true
        style.foreground = .palette(10)
        #expect(Ansi.spans("\u{1B}[1;92mgreen\u{1B}[0m")
            == [AnsiSpan(text: "green", style: style)])
    }

    @Test("38;5 and 38;2 colors")
    func extendedColors() {
        var extended = AnsiStyle()
        extended.foreground = .extended(196)
        #expect(Ansi.spans("\u{1B}[38;5;196mx\u{1B}[0m") == [AnsiSpan(text: "x", style: extended)])

        var low = AnsiStyle()
        low.foreground = .palette(3)
        #expect(Ansi.spans("\u{1B}[38;5;3mx") == [AnsiSpan(text: "x", style: low)])

        var rgb = AnsiStyle()
        rgb.foreground = .rgb(10, 20, 30)
        #expect(Ansi.spans("\u{1B}[38;2;10;20;30mx") == [AnsiSpan(text: "x", style: rgb)])

        var background = AnsiStyle()
        background.background = .extended(21)
        #expect(Ansi.spans("\u{1B}[48;5;21mx") == [AnsiSpan(text: "x", style: background)])

        #expect(Ansi.spans("\u{1B}[38;5;999mx") == [AnsiSpan(text: "x", style: AnsiStyle())])
    }

    @Test("22, 39 and 49 clear their attributes")
    func selectiveReset() {
        var bold = AnsiStyle()
        bold.bold = true
        bold.foreground = .palette(1)
        let plain = AnsiStyle()
        #expect(Ansi.spans("\u{1B}[1;31mA\u{1B}[22;39mB")
            == [AnsiSpan(text: "A", style: bold), AnsiSpan(text: "B", style: plain)])

        var underlined = AnsiStyle()
        underlined.underline = true
        underlined.background = .palette(4)
        #expect(Ansi.spans("\u{1B}[4;44mC\u{1B}[24;49mD")
            == [AnsiSpan(text: "C", style: underlined), AnsiSpan(text: "D", style: plain)])
    }

    @Test("Out of range parameters are ignored")
    func invalidParameters() {
        var style = AnsiStyle()
        style.bold = true
        style.foreground = .palette(1)
        #expect(Ansi.spans("\u{1B}[31;9999999999;1mx") == [AnsiSpan(text: "x", style: style)])
        #expect(Ansi.spans("\u{1B}[999999999999999999mx") == [AnsiSpan(text: "x", style: AnsiStyle())])
    }

    @Test("Empty parameters mean reset")
    func emptyParameters() {
        var red = AnsiStyle()
        red.foreground = .palette(1)
        #expect(Ansi.spans("\u{1B}[;31mx") == [AnsiSpan(text: "x", style: red)])
        #expect(Ansi.spans("\u{1B}[m") == [])
    }

    @Test("Non SGR CSI and OSC sequences are stripped")
    func otherSequences() {
        #expect(Ansi.spans("\u{1B}[2Kok") == [AnsiSpan(text: "ok", style: AnsiStyle())])
        #expect(Ansi.spans("\u{1B}]0;title\u{07}ok") == [AnsiSpan(text: "ok", style: AnsiStyle())])
        #expect(Ansi.spans("\u{1B}]2;title\u{1B}\\ok") == [AnsiSpan(text: "ok", style: AnsiStyle())])
        #expect(Ansi.spans("a\u{1B}b") == [AnsiSpan(text: "a", style: AnsiStyle())])
    }

    @Test("Adjacent spans with the same style merge")
    func merging() {
        var red = AnsiStyle()
        red.foreground = .palette(1)
        #expect(Ansi.spans("\u{1B}[31ma\u{1B}[0m\u{1B}[31mb") == [AnsiSpan(text: "ab", style: red)])
    }

    @Test("Unterminated sequences are dropped quickly")
    func unterminated() {
        let long = "\u{1B}[" + String(repeating: "1", count: 50_000)
        let start = Date()
        #expect(Ansi.spans(long).isEmpty)
        #expect(Date().timeIntervalSince(start) < 1)
    }

    @Test("rgb matches the Tango palette and the xterm cube")
    func rgbValues() {
        #expect(Ansi.rgb(.palette(1)) == (0xCC, 0x00, 0x00))
        #expect(Ansi.rgb(.palette(7)) == (0xD3, 0xD7, 0xCF))
        #expect(Ansi.rgb(.extended(196)) == (255, 0, 0))
        #expect(Ansi.rgb(.extended(244)) == (128, 128, 128))
        #expect(Ansi.rgb(.rgb(1, 2, 3)) == (1, 2, 3))
    }

    @Test("attributed applies the SwiftUI attributes")
    func attributedOutput() {
        let attributed = Ansi.attributed("\u{1B}[1;31mbold\u{1B}[0m plain", defaultForeground: .primary)
        let runs = Array(attributed.runs)
        #expect(String(attributed.characters) == "bold plain")
        #expect(runs.count == 2)
        #expect(runs[0].inlinePresentationIntent == .stronglyEmphasized)
        #expect(runs[0].foregroundColor == Color(.sRGB, red: 0xCC / 255.0, green: 0, blue: 0, opacity: 1))
        #expect(runs[1].inlinePresentationIntent == nil)
        #expect(runs[1].foregroundColor == nil)

        let dim = Ansi.attributed("\u{1B}[2mdim", defaultForeground: .primary)
        let dimRuns = Array(dim.runs)
        #expect(dimRuns.count == 1)
        #expect(dimRuns[0].foregroundColor == Color.primary.opacity(0.5))
    }

    @Test("attributed may break before a port and keeps the styles")
    func attributedBreaksBeforePorts() {
        let text = "\u{1B}[36mon\u{1B}[39m http://localhost:13337"
        let attributed = Ansi.attributed(text, defaultForeground: .primary, breaksAddresses: true)
        #expect(String(attributed.characters) == "on http://localhost:\u{200B}13337")
        #expect(Array(attributed.runs).count == 2)
        #expect(String(Ansi.attributed(text, defaultForeground: .primary).characters) == "on http://localhost:13337")
    }
}