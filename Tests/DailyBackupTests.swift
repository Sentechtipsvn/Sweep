import XCTest
@testable import SweepCore

final class DailyBackupTests: XCTestCase {
    func testCutoffCatchUpAndDuplicateTriggers() throws {
        let format = ISO8601DateFormatter()
        let before = try XCTUnwrap(format.date(from: "2026-11-28T17:59:59+07:00"))
        let cutoff = before.addingTimeInterval(1)
        let nextMorning = cutoff.addingTimeInterval(14 * 3600)
        XCTAssertNil(DailyBackupSchedule.due(at: before, enabledAt: before, completed: nil))
        XCTAssertEqual(DailyBackupSchedule.next(after: before), cutoff)
        XCTAssertEqual(DailyBackupSchedule.due(at: cutoff, enabledAt: before, completed: nil), cutoff)
        XCTAssertEqual(DailyBackupSchedule.due(at: nextMorning, enabledAt: before, completed: nil), cutoff)
        XCTAssertNil(DailyBackupSchedule.due(at: nextMorning, enabledAt: before, completed: cutoff))
        XCTAssertNil(DailyBackupSchedule.due(at: nextMorning, enabledAt: nextMorning, completed: nil))
        XCTAssertEqual(DailyBackupSchedule.next(after: cutoff), cutoff.addingTimeInterval(86400))
        XCTAssertEqual(DailyBackupSchedule.due(at: cutoff.addingTimeInterval(86400), enabledAt: before, completed: cutoff), cutoff.addingTimeInterval(86400))
    }
}
