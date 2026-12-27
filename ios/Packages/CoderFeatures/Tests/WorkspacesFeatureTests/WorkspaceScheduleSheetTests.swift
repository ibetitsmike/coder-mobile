import CoderModels
import Foundation
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite("Workspace schedule sheet")
struct WorkspaceScheduleSheetTests {
    @Test func everyTextExists() {
        let keys = [
            "schedule.form.autostart", "schedule.form.autostart.blocked", "schedule.form.autostart.detail",
            "schedule.form.autostart.enable", "schedule.form.autostop", "schedule.form.autostop.blocked",
            "schedule.form.autostop.bump", "schedule.form.autostop.detail", "schedule.form.autostop.enable",
            "schedule.form.days", "schedule.form.failed", "schedule.form.hours", "schedule.form.needDay",
            "schedule.form.needHours", "schedule.form.needTime", "schedule.form.noPermission",
            "schedule.form.neverStops", "schedule.form.notSet", "schedule.form.prebuild", "schedule.form.save",
            "schedule.form.stopAfter", "schedule.form.time", "schedule.form.title", "schedule.form.tooManyHours",
            "schedule.form.zone", "schedule.form.zoneNone", "schedule.form.zoneSearch",
        ]
        for key in keys {
            #expect(L10n.string(key) != key)
        }
    }

    @Test func clockTimesKeepTheirTime() {
        let times = [
            ClockTime(hour: 0, minute: 0), ClockTime(hour: 2, minute: 30),
            ClockTime(hour: 9, minute: 30), ClockTime(hour: 23, minute: 59),
        ]
        for time in times {
            let date = WorkspaceScheduleSheet.date(from: time)
            #expect(WorkspaceScheduleSheet.clockTime(from: date) == time)
        }
    }

    @Test func zonesAreSearched() {
        #expect(WorkspaceScheduleSheet.zones(matching: "") == WorkspaceScheduleModel.timeZones)
        #expect(WorkspaceScheduleSheet.zones(matching: "new york").contains("America/New_York"))
        #expect(WorkspaceScheduleSheet.zones(matching: " berlin ") == ["Europe/Berlin"])
        #expect(WorkspaceScheduleSheet.zones(matching: "nowhere").isEmpty)
    }

    @Test func daysAreNamedInWeekOrder() {
        let shortDays = Calendar.current.shortWeekdaySymbols
        #expect(WorkspaceScheduleSheet.daysText([.sunday, .monday]) == ListFormatter.localizedString(byJoining: [shortDays[1], shortDays[0]]))
        #expect(WorkspaceScheduleSheet.daysText([]) == "Not set")
    }
}
