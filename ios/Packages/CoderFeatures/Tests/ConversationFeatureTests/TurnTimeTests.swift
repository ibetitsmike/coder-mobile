import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

/// The time half of `getTurnPillsByRow` and `TurnTimestamp`'s formats
/// (coder/coder#32972).
@Suite("Turn times")
struct TurnTimeTests {
    let fx = WorkingFixture()

    @Test func theLabelsMatchTheSharedCases() throws {
        struct Cases: Decodable {
            struct Case: Decodable { var name: String, completedAt: Date, now: Date, label: String }
            var timeZone: String, locale: String, cases: [Case]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let url = Fixture.sharedRoot.appending(path: "goldens/turn-time/cases.json")
        let shared = try decoder.decode(Cases.self, from: Data(contentsOf: url))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: shared.timeZone))
        for item in shared.cases {
            let label = turnTimeLabel(item.completedAt, now: item.now, calendar: calendar, locale: Locale(identifier: shared.locale))
            // Foundation puts a narrow no-break space before AM and PM.
            #expect(label.replacing("\u{202F}", with: " ") == item.label, "\(item.name)")
        }
        let germany = turnTimeLabel(shared.cases[0].completedAt, now: shared.cases[0].now, calendar: calendar, locale: Locale(identifier: "de_DE"))
        #expect(germany == "05:29")
    }

    @Test func onlyFinishedTurnsHaveATimeAndTheNewestShowsIt() {
        let messages = [
            fx.user("First"),
            fx.message(.assistant, [fx.text("Working.")], fx.at(1)),
            fx.message(.assistant, [fx.text("First answer.")], fx.at(2)),
            fx.user("Second"),
            fx.message(.assistant, [fx.text("Second answer.")], fx.at(4)),
        ]
        let rows = fx.group(messages).rows
        let keys = messages.map { "message:\($0.id)" }
        let idle = turnTimes(rows, options: TurnPillOptions())
        #expect(idle.byRow == [keys[2]: fx.at(2).date, keys[4]: fx.at(4).date])
        #expect(idle.byPrompt == [keys[0]: fx.at(2).date, keys[3]: fx.at(4).date])
        #expect(idle.shown(under: keys[2]) == nil)
        #expect(idle.shown(under: keys[4]) == fx.at(4).date)

        // A running chat can still add to its newest turn, unless it compacts.
        let active = turnTimes(rows, options: TurnPillOptions(isChatActive: true))
        #expect(active.byPrompt == [keys[0]: fx.at(2).date])
        #expect(active.shown(under: keys[2]) == fx.at(2).date)
        #expect(turnTimes(rows, options: TurnPillOptions(isChatActive: true, isCompacting: true)) == idle)
    }

    @Test func aTurnThatEndsInItsStepsShowsTheNewestMergedTimeUnderTheBlock() throws {
        let layout = fx.group([
            fx.user("Read"),
            fx.message(.assistant, [fx.call("a", fx.at(1), name: "read_file", args: ["path": "/a"])], fx.at(1)),
            fx.message(.assistant, [fx.call("b", fx.at(3), name: "read_file", args: ["path": "/b"])], fx.at(3)),
        ])
        let times = turnTimes(layout.rows, options: TurnPillOptions())
        let block = try #require(layout.blocks.first)
        #expect(blockTurnTime(block, rows: layout.rows, times: times) == fx.at(3).date)
    }
}
