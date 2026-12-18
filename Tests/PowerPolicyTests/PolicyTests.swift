import PowerPolicy
import XCTest

final class PolicyTests: XCTestCase {
    let p = Policy()   // the defaults, measured on a 13-inch MacBook Air M4
    let step = 0.5 + 1.0 / 16

    func testExcessIsZeroAtTheCapAndOneAtFull() {
        XCTAssertEqual(p.excess(0.5), 0); XCTAssertEqual(p.excess(0.3), 0); XCTAssertEqual(p.excess(1), 1, accuracy: 1e-9)
        XCTAssertEqual(p.excess(step), 0.082, accuracy: 0.002)
    }
    func testCueIsExcessScaledBySqrtScarcityAndCapped() {
        XCTAssertEqual(p.cue(level: step, scarcity: 1), p.excess(step), accuracy: 1e-9)
        XCTAssertEqual(p.cue(level: step, scarcity: 4), 2 * p.excess(step), accuracy: 1e-9)
        XCTAssertEqual(p.cue(level: 0.75, scarcity: 16), 1)
        XCTAssertEqual(p.cue(level: step, scarcity: 0.2), p.excess(step), accuracy: 1e-9)   // never below e
    }
    func testScarcityIsAtLeastOneAndOneWhenUnknown() {
        XCTAssertEqual(p.scarcity(referenceHours: 8, hoursLeft: 2), 4)
        XCTAssertEqual(p.scarcity(referenceHours: 8, hoursLeft: 10), 1)
        XCTAssertEqual(p.scarcity(referenceHours: nil, hoursLeft: 2), 1)
        XCTAssertEqual(p.scarcity(referenceHours: 8, hoursLeft: nil), 1)
    }
    func testReferenceFollowsTheBatterysFullCapacity() {
        XCTAssertEqual(p.referenceHours(fullWh: 42, idleWatts: 3.57) / p.referenceHours(fullWh: 21, idleWatts: 3.57), 2,
                       accuracy: 1e-9)
    }
    func testReferenceCountsTheScreenAtTheCap() {
        XCTAssertEqual(p.referenceHours(fullWh: 42, idleWatts: 3.57), 42 / (3.57 + p.screen.watts(0.5)), accuracy: 1e-9)
        XCTAssertEqual(p.referenceHours(fullWh: 42, idleWatts: 3.57), 8.4, accuracy: 0.05)
    }
    func testSpendingRunsFasterBySqrtScarcity() {
        XCTAssertTrue(p.isSpent(p.spend(0, at: 1, scarcity: 4, for: 91)))
        XCTAssertFalse(p.isSpent(p.spend(0, at: 1, scarcity: 1, for: 91)))
    }
    func testFullBrightnessLastsTheStrictnessOnAGoodDayAndLessWhenScarce() {
        XCTAssertEqual(p.secondsToFade(spentWh: 0, at: 1, scarcity: 1)!, 180, accuracy: 0.5)
        XCTAssertEqual(p.secondsToFade(spentWh: 0, at: 1, scarcity: 4)!, 90, accuracy: 0.5)
        XCTAssertNil(p.secondsToFade(spentWh: 0, at: 0.5, scarcity: 1))
        var q = p; q.settings.strictnessMinutes = 5
        XCTAssertEqual(q.secondsToFade(spentWh: 0, at: 1, scarcity: 1)!, 300, accuracy: 0.5)
    }
    func testTheBudgetNeverOvershootsAndRefillsInThreeTimesTheStrictness() {
        XCTAssertEqual(p.spend(0, at: 1, scarcity: 1, for: 3600), p.budgetWh)
        XCTAssertTrue(p.isSpent(p.spend(0, at: 1, scarcity: 1, for: 181)))
        XCTAssertFalse(p.isSpent(p.spend(0, at: 1, scarcity: 1, for: 170)))
        XCTAssertEqual(p.spend(p.budgetWh, at: 0.5, scarcity: 1, for: 540), 0, accuracy: 1e-9)   // 3 × 3 min
        XCTAssertGreaterThan(p.spend(p.budgetWh, at: 0.5, scarcity: 1, for: 500), 0)
    }
    func testTheFadeTakesFadeSecondsFromFullAndLessFromLower() {
        var level = 1.0, t = 0.0
        while level > 0.5 + 1e-6 && t < 1000 { level = p.fade(level, for: 1); t += 1 }
        XCTAssertEqual(t, 120, accuracy: 2)
        var l2 = 0.75, t2 = 0.0
        while l2 > 0.5 + 1e-6 && t2 < 1000 { l2 = p.fade(l2, for: 1); t2 += 1 }
        XCTAssertLessThan(t2, t); XCTAssertGreaterThan(t2, 30)
        XCTAssertEqual(p.fade(0.4, for: 10), 0.4)   // a level below the cap is left alone, never raised
        XCTAssertEqual(p.fade(0.51, for: 600), 0.5) // and a fade never goes below the cap
    }
    func testTheFadeFollowsTheCap() {
        var q = p; q.settings.cap = 0.3
        var level = 1.0, t = 0.0
        while level > 0.3 + 1e-6 && t < 1000 { level = q.fade(level, for: 1); t += 1 }
        XCTAssertEqual(t, 120, accuracy: 2)
    }
    func testAHoldIsShorterTheHigherTheCue() {
        XCTAssertEqual(p.hold(cue: 0), 30); XCTAssertEqual(p.hold(cue: 1), 6, accuracy: 1e-9)
        XCTAssertGreaterThan(p.hold(cue: 0.1), p.hold(cue: 0.5))
    }
    func testTheGraceZoneIsOneKeyStepWhateverTheBattery() {
        XCTAssertTrue(p.inGrace(level: step))
        XCTAssertGreaterThan(p.cue(level: step, scarcity: 4), p.settings.graceExcess)   // a short battery's cue is high,
        XCTAssertTrue(p.inGrace(level: step))                                          // and the step is still in the zone
        XCTAssertFalse(p.inGrace(level: 0.5 + 2.0 / 16))            // two steps over
        XCTAssertFalse(p.inGrace(level: 0.5))                       // at the cap is not above it
        XCTAssertFalse(p.inGrace(level: 0.4))
        var q = p; q.settings.graceExcess = 0
        XCTAssertFalse(q.inGrace(level: step))                      // 0 turns the zone off
        var r = p; r.screen.gamma = 2.1                             // a measured curve: one step is still in, two out
        XCTAssertTrue(r.inGrace(level: step)); XCTAssertFalse(r.inGrace(level: 0.5 + 2.0 / 16))
    }
    func testDrawEstimatorTakesTheMedianOfCleanMinutes() {
        var d = DrawEstimator()
        XCTAssertNil(d.restWatts)
        XCTAssertTrue(d.add(energyMilliJoules: 300_000, seconds: 60, screenWatts: 1))   // 5 W - 1 = 4
        XCTAssertTrue(d.add(energyMilliJoules: 900_000, seconds: 60, screenWatts: 1))   // a spike: 14
        XCTAssertTrue(d.add(energyMilliJoules: 300_000, seconds: 60, screenWatts: 1))
        XCTAssertEqual(d.restWatts!, 4, accuracy: 1e-9)                                  // the spike does not win
        XCTAssertFalse(d.add(energyMilliJoules: 300_000, seconds: 600, screenWatts: 1))  // across a sleep: skipped
        XCTAssertFalse(d.add(energyMilliJoules: -5, seconds: 60, screenWatts: 1))        // a counter reset: skipped
        for _ in 0..<5 { d.add(energyMilliJoules: 600_000, seconds: 60, screenWatts: 1) }
        XCTAssertEqual(d.restWatts!, 9, accuracy: 1e-9)                                  // sustained load wins
        XCTAssertEqual(d.minutes.count, 5)
    }
    func testIdleLearnerTakesItsPercentileOfTheLastWeek() {
        var m = IdleLearner(); m.percentile = 0.5
        for i in 0..<101 { m.add(Double(i)) }
        XCTAssertEqual(m.idleWatts!, 50, accuracy: 1e-9)
    }
    func testIdleLearnerTakesALowPercentileOfTheLastWeek() {
        var l = IdleLearner()
        XCTAssertNil(l.idleWatts)
        let now = Date()
        for i in 0..<100 { l.add(Double(i), at: now.addingTimeInterval(Double(i))) }
        XCTAssertEqual(l.idleWatts!, 19, accuracy: 1)
        l.add(500, at: now.addingTimeInterval(8 * 86400))   // a week later the old samples are gone
        XCTAssertNil(l.idleWatts)
    }
}
