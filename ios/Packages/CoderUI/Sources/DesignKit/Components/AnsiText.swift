import SwiftUI

/// One run of text with its ANSI style.
public struct AnsiSpan: Equatable, Sendable {
    public var text: String
    public var style: AnsiStyle

    public init(text: String, style: AnsiStyle) {
        self.text = text
        self.style = style
    }
}

/// The SGR attributes in effect while parsing ANSI text.
public struct AnsiStyle: Equatable, Sendable {
    public var foreground: AnsiColor?
    public var background: AnsiColor?
    public var bold = false
    public var dim = false
    public var italic = false
    public var underline = false
    public var strikethrough = false

    public init() {}
}

public enum AnsiColor: Equatable, Sendable {
    /// 0 to 15: the 8 standard then the 8 bright colors.
    case palette(Int)
    /// 16 to 255 from 38;5;n / 48;5;n.
    case extended(Int)
    case rgb(UInt8, UInt8, UInt8)
}

public enum Ansi {
    /// Splits text into styled spans. Linear time, never throws.
    public static func spans(_ text: String) -> [AnsiSpan] {
        let scalars = Array(text.unicodeScalars)
        var spans: [AnsiSpan] = []
        var style = AnsiStyle()
        var plainStart = 0
        var i = 0

        func flush(_ range: Range<Int>) {
            guard !range.isEmpty else { return }
            let chunk = String(String.UnicodeScalarView(scalars[range]))
            if let last = spans.last, last.style == style {
                spans[spans.count - 1].text += chunk
            } else {
                spans.append(AnsiSpan(text: chunk, style: style))
            }
        }

        while i < scalars.count {
            guard scalars[i].value == 0x1B else {
                i += 1
                continue
            }
            flush(plainStart..<i)
            if i + 1 >= scalars.count {
                i = scalars.count
                plainStart = i
                break
            }
            switch scalars[i + 1].value {
            case 0x5B: // CSI
                var j = i + 2
                while j < scalars.count, (0x30...0x3F).contains(scalars[j].value) { j += 1 }
                let paramEnd = j
                while j < scalars.count, (0x20...0x2F).contains(scalars[j].value) { j += 1 }
                if j < scalars.count, (0x40...0x7E).contains(scalars[j].value) {
                    if scalars[j].value == 0x6D { // m
                        let params = String(String.UnicodeScalarView(scalars[(i + 2)..<paramEnd]))
                        applySGR(params, to: &style)
                    }
                    i = j + 1
                } else {
                    i = scalars.count
                }
            case 0x5D: // OSC
                var j = i + 2
                var closed = false
                while j < scalars.count {
                    let value = scalars[j].value
                    if value == 0x07 {
                        j += 1
                        closed = true
                        break
                    }
                    if value == 0x1B {
                        if j + 1 < scalars.count, scalars[j + 1].value == 0x5C {
                            j += 2
                            closed = true
                        }
                        break
                    }
                    j += 1
                }
                i = closed ? j : scalars.count
            default:
                i += 2
            }
            plainStart = i
        }
        flush(plainStart..<scalars.count)
        return spans
    }

    /// The spans as an AttributedString with SwiftUI attributes.
    /// - Parameter breaksAddresses: each span's text as
    ///   `breakingInAddresses`, for display only.
    public static func attributed(_ text: String, defaultForeground: Color, breaksAddresses: Bool = false) -> AttributedString {
        var result = AttributedString()
        for span in spans(text) {
            var run = AttributedString(breaksAddresses ? span.text.breakingInAddresses : span.text)
            if let foreground = span.style.foreground {
                run.foregroundColor = color(
                    from: foreground,
                    opacity: span.style.dim ? 0.5 : 1
                )
            } else if span.style.dim {
                run.foregroundColor = defaultForeground.opacity(0.5)
            }
            if let background = span.style.background {
                run.backgroundColor = color(from: background)
            }
            // An intent, unlike a font, keeps the code font the Text is given.
            var intent: InlinePresentationIntent = []
            if span.style.bold { intent.insert(.stronglyEmphasized) }
            if span.style.italic { intent.insert(.emphasized) }
            if !intent.isEmpty { run.inlinePresentationIntent = intent }
            if span.style.underline { run.underlineStyle = .single }
            if span.style.strikethrough { run.strikethroughStyle = .single }
            result += run
        }
        return result
    }

    /// The sRGB color for a palette, extended or rgb color.
    public static func rgb(_ color: AnsiColor) -> (red: UInt8, green: UInt8, blue: UInt8) {
        switch color {
        case .palette(let index):
            guard index >= 0, index < tango.count else { return (0, 0, 0) }
            return unpack(tango[index])
        case .extended(let index):
            guard (16...255).contains(index) else { return (0, 0, 0) }
            if index >= 232 {
                let gray = UInt8(8 + (index - 232) * 10)
                return (gray, gray, gray)
            }
            let i = index - 16
            return (cube(i / 36), cube((i / 6) % 6), cube(i % 6))
        case .rgb(let red, let green, let blue):
            return (red, green, blue)
        }
    }

    private static func applySGR(_ params: String, to style: inout AnsiStyle) {
        if params.isEmpty {
            style = AnsiStyle()
            return
        }
        let parts = params.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        var index = 0
        while index < parts.count {
            let param = parts[index]
            index += 1
            guard let code = number(param) else { continue }
            switch code {
            case 0: style = AnsiStyle()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 9: style.strikethrough = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 29: style.strikethrough = false
            case 30...37: style.foreground = .palette(code - 30)
            case 39: style.foreground = nil
            case 40...47: style.background = .palette(code - 40)
            case 49: style.background = nil
            case 90...97: style.foreground = .palette(code - 90 + 8)
            case 100...107: style.background = .palette(code - 100 + 8)
            case 38, 48:
                guard index < parts.count else { continue }
                let mode = parts[index]
                index += 1
                if mode == "5" {
                    guard index < parts.count, let value = number(parts[index]) else { continue }
                    index += 1
                    let color: AnsiColor
                    if value <= 15 {
                        color = .palette(value)
                    } else if (16...255).contains(value) {
                        color = .extended(value)
                    } else {
                        continue
                    }
                    setColor(color, code: code, to: &style)
                } else if mode == "2" {
                    guard index + 2 < parts.count else { continue }
                    let red = number(parts[index])
                    let green = number(parts[index + 1])
                    let blue = number(parts[index + 2])
                    index += 3
                    guard let red, let green, let blue,
                        red <= 255, green <= 255, blue <= 255
                    else { continue }
                    setColor(.rgb(UInt8(red), UInt8(green), UInt8(blue)), code: code, to: &style)
                }
            default: break
            }
        }
    }

    private static func setColor(_ color: AnsiColor, code: Int, to style: inout AnsiStyle) {
        if code == 38 {
            style.foreground = color
        } else {
            style.background = color
        }
    }

    private static func number(_ param: String) -> Int? {
        if param.isEmpty { return 0 }
        guard param.count <= 9,
            param.unicodeScalars.allSatisfy({ (0x30...0x39).contains($0.value) })
        else { return nil }
        return Int(param)
    }

    private static func color(from source: AnsiColor, opacity: Double = 1) -> Color {
        let (red, green, blue) = rgb(source)
        return Color(
            .sRGB,
            red: Double(red) / 255,
            green: Double(green) / 255,
            blue: Double(blue) / 255,
            opacity: opacity
        )
    }

    private static func cube(_ level: Int) -> UInt8 {
        level == 0 ? 0 : UInt8(55 + level * 40)
    }

    private static func unpack(_ value: UInt32) -> (red: UInt8, green: UInt8, blue: UInt8) {
        (UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF))
    }

    private static let tango: [UInt32] = [
        0x2E3436, 0xCC0000, 0x4E9A06, 0xC4A000, 0x3465A4, 0x75507B, 0x06989A, 0xD3D7CF,
        0x555753, 0xEF2929, 0x8AE234, 0xFCE94F, 0x729FCF, 0xAD7FA8, 0x34E2E2, 0xEEEEEC,
    ]
}