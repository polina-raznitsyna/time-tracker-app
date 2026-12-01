import XCTest
@testable import CollectorCore

final class ScreenAvailabilityTests: XCTestCase {
    func testLoginWindowDoesNotLockAnAvailableSession() {
        XCTAssertNil(ScreenAvailability.unavailableReason(
            frontBundleID: "com.apple.loginwindow", sessionLocked: false, onConsole: true, displayAsleep: false
        ))
    }

    func testSessionLockIsDetectedRegardlessOfFrontApp() {
        XCTAssertEqual(ScreenAvailability.unavailableReason(
            frontBundleID: "com.apple.finder", sessionLocked: true, onConsole: true, displayAsleep: false
        ), .sessionLocked)
    }

    func testOtherUnavailableStatesArePreserved() {
        XCTAssertEqual(ScreenAvailability.unavailableReason(
            frontBundleID: nil, sessionLocked: false, onConsole: false, displayAsleep: false
        ), .offConsole)
        XCTAssertEqual(ScreenAvailability.unavailableReason(
            frontBundleID: "com.apple.ScreenSaver.Engine", sessionLocked: false, onConsole: true, displayAsleep: false
        ), .screenSaver)
        XCTAssertEqual(ScreenAvailability.unavailableReason(
            frontBundleID: nil, sessionLocked: false, onConsole: true, displayAsleep: true
        ), .displayAsleep)
    }

    func testMissingOnConsoleFlagDoesNotInventALock() {
        XCTAssertNil(ScreenAvailability.unavailableReason(
            frontBundleID: nil, sessionLocked: false, onConsole: nil, displayAsleep: false
        ))
    }

    func testDarkWakeDoesNotEndSleepAfterThirtySecondsOrHours() {
        for now in [Int64(133), 1000, 36_100] {
            XCTAssertFalse(ScreenAvailability.shouldRecoverSleep(sleepingSince: 100, now: now, screenAvailable: false))
        }
    }

    func testAvailableDesktopRecoversFromMissingWakeNotification() {
        XCTAssertTrue(ScreenAvailability.shouldRecoverSleep(sleepingSince: 100, now: 36_100, screenAvailable: true))
    }

    func testPendingSleepGetsTimeToTurnOffTheDisplay() {
        for now in [Int64(100), 110, 130] {
            XCTAssertFalse(ScreenAvailability.shouldRecoverSleep(sleepingSince: 100, now: now, screenAvailable: true))
        }
        XCTAssertTrue(ScreenAvailability.shouldRecoverSleep(sleepingSince: 100, now: 131, screenAvailable: true))
    }

    func testRecoveryDoesNothingWithoutAPendingSleep() {
        XCTAssertFalse(ScreenAvailability.shouldRecoverSleep(sleepingSince: nil, now: 36_100, screenAvailable: true))
    }

}
