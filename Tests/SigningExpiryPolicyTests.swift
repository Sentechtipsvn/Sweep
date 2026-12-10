import XCTest
@testable import SweepCore

final class SigningExpiryPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testEarliestEmbeddedWithoutConfirmation() {
        let near = now.addingTimeInterval(3600)
        let far = now.addingTimeInterval(7 * 86400)
        let result = SigningExpiry.resolve(embedded: [far, near], fingerprint: "old", confirmation: nil)
        XCTAssertEqual(result.expiry, near)
        XCTAssertEqual(result.source, .embedded)
        XCTAssertFalse(result.confirmationInvalidated)
    }

    func testManualDateOverridesStaleEmbeddedAndIsNotExtendedAutomatically() {
        let embedded = now.addingTimeInterval(-3600)
        let manual = SigningConfirmation(expiry: now.addingTimeInterval(6 * 86400), confirmedAt: now, profileFingerprint: "old")
        let result = SigningExpiry.resolve(embedded: [embedded], fingerprint: "old", confirmation: manual)
        XCTAssertEqual(result.expiry, manual.expiry)
        XCTAssertEqual(result.source, .userConfirmed)
        XCTAssertEqual(SigningExpiry.remainingText(expiry: manual.expiry, now: manual.expiry.addingTimeInterval(1)), "Đã qua mốc hạn")
    }

    func testProfileChangeRequiresReconfirmation() {
        let old = SigningConfirmation(expiry: now.addingTimeInterval(6 * 86400), confirmedAt: now, profileFingerprint: "old")
        let new = now.addingTimeInterval(7 * 86400)
        let result = SigningExpiry.resolve(embedded: [new], fingerprint: "new", confirmation: old)
        XCTAssertEqual(result.expiry, new)
        XCTAssertEqual(result.source, .embedded)
        XCTAssertTrue(result.confirmationInvalidated)
    }

    func testMissingProfilesAndInvalidConfirmation() {
        let invalid = SigningConfirmation(expiry: now, confirmedAt: now, profileFingerprint: "same")
        let result = SigningExpiry.resolve(embedded: [], fingerprint: "same", confirmation: invalid)
        XCTAssertNil(result.expiry)
        XCTAssertEqual(result.source, .unknown)
        XCTAssertTrue(result.confirmationInvalidated)
    }

    func testCountdownDoesNotDropMinutes() {
        XCTAssertEqual(SigningExpiry.remainingText(expiry: now.addingTimeInterval(119 * 60), now: now), "Còn 1 giờ 59 phút")
        XCTAssertEqual(SigningExpiry.remainingText(expiry: now.addingTimeInterval(86400 + 60), now: now), "Còn 1 ngày 1 phút")
        XCTAssertEqual(SigningExpiry.remainingText(expiry: now.addingTimeInterval(30), now: now), "Còn dưới 1 phút")
    }

    func testReminderLimitPreservesOtherNotificationCapacity() {
        let expiry = now.addingTimeInterval(6 * 86400)
        XCTAssertEqual(SigningExpiry.reminders(expiry: expiry, now: now, limit: 0).count, 0)
        let dates = SigningExpiry.reminders(expiry: expiry, now: now, limit: 3)
        XCTAssertEqual(dates.count, 3)
        XCTAssertEqual(dates.first, expiry.addingTimeInterval(-86400))
        XCTAssertEqual(dates[1].timeIntervalSince(dates[0]), 10800)
    }
}
