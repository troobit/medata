import Foundation
import Platform
import Testing
@testable import Dosing

/// The lines dosing logs for the phone checks of its design. Each is rendered here; that each is
/// written once per operation is tested with the component that writes it.
struct DosingLogTests {
    private static let schedule = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!

    @Test func theDoseReadCarriesItsDuration() {
        #expect(DosingLog.doseRead(.milliseconds(48)).rendered == "event=dose_read ms=48")
    }

    @Test func aRefreshCarriesWhatIsPendingAndWhatDeliveredItRemoved() {
        #expect(DosingLog.remindersRefreshed(pending: 35, deliveredRemoved: 2).rendered == "event=reminders_refreshed pending=35 delivered_removed=2")
    }

    @Test func anActionCarriesWhichItWasAndWhetherItWroteAndACodeOnAThrow() {
        #expect(DosingLog.reminderAction(.log, written: true).rendered == "event=reminder_action action=log written=1")
        #expect(DosingLog.reminderAction(.log, written: false).rendered == "event=reminder_action action=log written=0")
        #expect(DosingLog.reminderAction(.adjust, written: false).rendered == "event=reminder_action action=adjust written=0")
        #expect(DosingLog.reminderAction(.open, written: false).rendered == "event=reminder_action action=open written=0")
        let failure = NSError(domain: "GRDB.DatabaseError", code: 19)
        #expect(
            DosingLog.reminderAction(.log, written: false, failure: failure).rendered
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
                DosingLog.doseRead(.milliseconds(5)), DosingLog.remindersRefreshed(pending: 64, deliveredRemoved: 0),
                DosingLog.permissionRequested, DosingLog.occurrenceLogged(Self.schedule),
                DosingLog.reminderAction(.log, written: false, failure: NSError(domain: "GRDB.DatabaseError", code: 19)),
            ]
            + [DosingLog.Action.log, .adjust, .open].flatMap { action in
                [true, false].map { DosingLog.reminderAction(action, written: $0) }
            }
        let part = /(ms|pending|delivered_removed)=[0-9]+|written=[01]|action=(log|adjust|open)|schedule=[0-9A-F-]{36}|code=[A-Za-z.]+[0-9]+/
        for line in lines {
            let parts = line.rendered.split(separator: " ")
            #expect(parts[0].hasPrefix("event="))
            for field in parts.dropFirst() {
                #expect(try part.wholeMatch(in: field) != nil, "\(line.rendered)")
            }
        }
    }
}
