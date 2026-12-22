import Foundation
import Platform
import Testing
@testable import Dosing

/// The lines dosing logs. Each is rendered here; that each is written once per operation is tested
/// with the component that writes it.
struct DosingLogTests {
    private static let schedule = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    private static let failure = NSError(domain: "GRDB.DatabaseError", code: 19)
    private static let actions: [ReminderResponse.Action] = [.log, .adjust, .open]

    @Test func theDoseReadCarriesItsDuration() throws {
        let line = DosingLog.doseRead(since: .now).rendered
        #expect(try /event=dose_read ms=\d+/.wholeMatch(in: line) != nil, "\(line)")
    }

    @Test func aFailureCarriesWhatWasThrown() {
        let lines = DosingLog.Failure.allCases.map { DosingLog.failed($0, Self.failure).rendered }
        #expect(
            lines == [
                "event=dose_read_failed code=GRDB.DatabaseError.19", "event=home_read_failed code=GRDB.DatabaseError.19",
                "event=noeat_failed code=GRDB.DatabaseError.19", "event=reminder_read_failed code=GRDB.DatabaseError.19",
                "event=schedule_confirm_failed code=GRDB.DatabaseError.19",
            ]
        )
    }

    @Test func aRefreshCarriesWhatIsPendingWhatDeliveredItRemovedAndWhatWasRefused() {
        #expect(DosingLog.remindersRefreshed(pending: 35, deliveredRemoved: 2).rendered == "event=reminders_refreshed pending=35 delivered_removed=2")
        #expect(DosingLog.remindersNotAdded(14).rendered == "event=reminder_add_failed count=14")
    }

    @Test func anActionCarriesWhichItWasAndWhetherItWroteAndACodeOnAThrow() {
        #expect(DosingLog.reminderAction(.log, written: true).rendered == "event=reminder_action action=log written=1")
        #expect(DosingLog.reminderAction(.adjust, written: false).rendered == "event=reminder_action action=adjust written=0")
        #expect(DosingLog.reminderAction(.open, written: false).rendered == "event=reminder_action action=open written=0")
        #expect(
            DosingLog.reminderAction(.log, written: false, failure: Self.failure).rendered
                == "event=reminder_action action=log written=0 code=GRDB.DatabaseError.19"
        )
    }

    @Test func thePermissionRequestAndALoggedOccurrence() {
        #expect(DosingLog.permissionRequested.rendered == "event=notification_permission_requested")
        #expect(DosingLog.occurrenceLogged(Self.schedule).rendered == "event=occurrence_logged schedule=6F9619FF-8B86-D011-B42D-00C04FC964FF")
    }

    /// After the event, each part is an identity, a count, a duration or a fixed code: no units,
    /// grams or glucose value has a field to be in (platform 2.5).
    @Test func everyLineHoldsOnlyIdentitiesCountsCodesAndDurations() throws {
        let lines =
            [
                DosingLog.doseRead(since: .now), DosingLog.remindersRefreshed(pending: 64, deliveredRemoved: 0), DosingLog.remindersNotAdded(64),
                DosingLog.permissionRequested, DosingLog.occurrenceLogged(Self.schedule),
                DosingLog.reminderAction(.log, written: false, failure: Self.failure),
            ]
            + DosingLog.Failure.allCases.map { DosingLog.failed($0, Self.failure) }
            + Self.actions.flatMap { action in [true, false].map { DosingLog.reminderAction(action, written: $0) } }
        let part = /(ms|count|pending|delivered_removed)=[0-9]+|written=[01]|action=(log|adjust|open)|schedule=[0-9A-F-]{36}|code=[A-Za-z.]+[0-9]+/
        for line in lines {
            let parts = line.rendered.split(separator: " ")
            #expect(parts[0].hasPrefix("event="))
            for field in parts.dropFirst() {
                #expect(try part.wholeMatch(in: field) != nil, "\(line.rendered)")
            }
        }
    }
}
