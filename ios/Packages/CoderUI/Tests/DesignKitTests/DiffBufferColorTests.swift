import SwiftUI
import Testing
@testable import DesignKit

/// The split view buffer colors are `@pierre/diffs` 1.5.1 `color-mix(in lab)`
/// expressions (`style.js`) over the site's
/// `--diffs-bg: hsl(var(--surface-primary))` (`DiffViewer.tsx`), with
/// `--diffs-mixer: light-dark(#000, #fff)`. The dark ones are:
///
/// - `--diffs-bg-buffer`: `color-mix(in lab, bg 92%, mixer)`.
/// - `--diffs-bg-context`: `color-mix(in lab, bg 92.5%, mixer)`.
/// - `--diffs-bg-context-gutter`: `color-mix(in lab, bg-context 45%, bg)`.
///
/// The light context is 98.5% background and its gutter 90% context.
///
/// The conversions are CSS Color 4's (sRGB, D65 to D50 Bradford, CIE Lab).
@Suite("Diff buffer colors")
struct DiffBufferColorTests {
    /// `--surface-primary: 240 10% 4%` (`index.css`, `.dark`).
    private static let background = lab(fromSRGB: [0.036, 0.036, 0.044])
    private static let white = lab(fromSRGB: [1, 1, 1])

    @Test func bufferStripesAreTheWebsMix() {
        let buffer = Self.mix(Self.background, Self.white, 0.92)
        #expect(Self.hex(buffer) == Self.hex(of: CoderColor.diffsBgBuffer))
    }

    @Test func bufferGutterIsTheWebsMix() {
        let context = Self.mix(Self.background, Self.white, 0.925)
        let gutter = Self.mix(context, Self.background, 0.45)
        #expect(Self.hex(gutter) == Self.hex(of: CoderColor.diffsBgContextGutter))
    }

    @Test func lightBuffersAreTheWebsMixes() {
        let black = Self.lab(fromSRGB: [0, 0, 0])
        let context = Self.mix(Self.white, black, 0.985)
        #expect(Self.hex(Self.mix(Self.white, black, 0.92)) == Self.hex(of: CoderColor.diffsBgBuffer, .light))
        #expect(Self.hex(Self.mix(context, Self.white, 0.9)) == Self.hex(of: CoderColor.diffsBgContextGutter, .light))
    }

    @Test func surfacePrimaryIsTheBackgroundTheMixesStartFrom() {
        #expect(Self.hex(Self.background) == Self.hex(of: CoderColor.surfacePrimary))
    }

    private static func mix(_ a: [Double], _ b: [Double], _ p: Double) -> [Double] {
        zip(a, b).map { $0 * p + $1 * (1 - p) }
    }

    private static func hex(of color: Color, _ scheme: ColorScheme = .dark) -> Int {
        let resolved = color.resolve(in: .init(scheme))
        return [resolved.red, resolved.green, resolved.blue].reduce(0) { $0 << 8 | Int((Double($1) * 255).rounded()) }
    }

    private static func hex(_ lab: [Double]) -> Int {
        sRGB(fromLab: lab).reduce(0) { $0 << 8 | Int((min(max($1, 0), 1) * 255).rounded()) }
    }

    private static let rgbToXYZ: [[Double]] = [
        [506_752 / 1_228_815, 87881 / 245_763, 12673 / 70218],
        [87098 / 409_605, 175_762 / 245_763, 12673 / 175_545],
        [7918 / 409_605, 87881 / 737_289, 1_001_167 / 1_053_270],
    ]
    private static let xyzToRGB: [[Double]] = [
        [12831 / 3959, -329 / 214, -1974 / 3959],
        [-851_781 / 878_810, 1_648_619 / 878_810, 36519 / 878_810],
        [705 / 12673, -2585 / 12673, 705 / 667],
    ]
    private static let d65ToD50: [[Double]] = [
        [1.0479297925449969, 0.022946870601609652, -0.05019226628920524],
        [0.02962780877005599, 0.9904344267538799, -0.017073799063418826],
        [-0.009243040646204504, 0.015055191490298152, 0.7518742814281371],
    ]
    private static let d50ToD65: [[Double]] = [
        [0.955473421488075, -0.02309845494876471, 0.06325924320057072],
        [-0.0283697093338637, 1.0099953980813041, 0.021041441191917323],
        [0.012314014864481998, -0.020507649298898964, 1.330365926242124],
    ]
    private static let d50White = [0.3457 / 0.3585, 1, (1 - 0.3457 - 0.3585) / 0.3585]
    private static let epsilon = 216.0 / 24389
    private static let kappa = 24389.0 / 27

    private static func multiply(_ m: [[Double]], _ v: [Double]) -> [Double] {
        m.map { $0[0] * v[0] + $0[1] * v[1] + $0[2] * v[2] }
    }

    private static func lab(fromSRGB rgb: [Double]) -> [Double] {
        let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        let xyz = zip(multiply(d65ToD50, multiply(rgbToXYZ, linear)), d50White).map { $0 / $1 }
        let f = xyz.map { $0 > epsilon ? cbrt($0) : (kappa * $0 + 16) / 116 }
        return [116 * f[1] - 16, 500 * (f[0] - f[1]), 200 * (f[1] - f[2])]
    }

    private static func sRGB(fromLab lab: [Double]) -> [Double] {
        let f1 = (lab[0] + 16) / 116
        let f0 = lab[1] / 500 + f1
        let f2 = f1 - lab[2] / 200
        let xyz = [
            pow(f0, 3) > epsilon ? pow(f0, 3) : (116 * f0 - 16) / kappa,
            lab[0] > kappa * epsilon ? pow(f1, 3) : lab[0] / kappa,
            pow(f2, 3) > epsilon ? pow(f2, 3) : (116 * f2 - 16) / kappa,
        ]
        let linear = multiply(xyzToRGB, multiply(d50ToD65, zip(xyz, d50White).map { $0 * $1 }))
        return linear.map { $0 > 0.0031308 ? 1.055 * pow($0, 1 / 2.4) - 0.055 : 12.92 * $0 }
    }
}
