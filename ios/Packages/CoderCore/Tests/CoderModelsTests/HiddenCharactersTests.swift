import CoderModels
import CoderTestSupport
import Foundation
import Testing

@Suite struct HiddenCharactersTests {
    struct Case: Decodable {
        var name: String
        var text: String
        var hidden: [Int]
        var shown: String
        var shared: String
    }

    struct Cases: Decodable { var cases: [Case] }

    @Test func sharedCases() throws {
        let data = try Data(contentsOf: Fixture.root.appendingPathComponent("hidden-characters/cases.json"))
        let cases = try JSONDecoder().decode(Cases.self, from: data).cases
        #expect(!cases.isEmpty)
        for item in cases {
            #expect(HiddenCharacters.ranges(in: item.text).map(\.lowerBound) == item.hidden, "\(item.name)")
            #expect(Array(HiddenCharacters.shown(item.text).utf16) == Array(item.shown.utf16), "\(item.name)")
            #expect(Array(HiddenCharacters.removed(from: item.text).utf16) == Array(item.shared.utf16), "\(item.name)")
        }
    }

    @Test(arguments: [
        "\u{00AC}\u{00AE}\u{034E}\u{0350}\u{061B}\u{180D}\u{180F}\u{200A}\u{2010}\u{2029}\u{202F}\u{2065}\u{2070}\u{FFF8}\u{FFFC}",
        "\t\n\r ", "\u{1F600}", "", "plain English text",
    ])
    func ordinaryText(text: String) {
        #expect(HiddenCharacters.count(in: text) == 0)
    }

    @Test func aByteOrderMarkIsOrdinaryOnlyInAFile() {
        #expect(HiddenCharacters.count(in: "\u{FEFF}docs") == 0)
        #expect(HiddenCharacters.count(in: "\u{FEFF}docs", isFile: false) == 1)
    }
}
