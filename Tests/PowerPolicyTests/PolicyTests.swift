import PowerPolicy
import XCTest

final class PolicyTests: XCTestCase {
    // The defaults, measured on a 13-inch MacBook Air M4, with the cap, the strictness and the fade pinned (0.5, 3 min,
    // 120 s) so the reference numbers below stay fixed; testEveryTimeFollowsTheCap checks the rules at the defaults.
    let p: Policy = {
        var q = Policy(); q.settings.cap = 0.5; q.settings.strictnessMinutes = 3; q.settings.fadeSeconds = 120; return q
    }()
    let step = 0.5 + 1.0 / 16

    func testTheDefaults() {
        let s = Policy().settings
        XCTAssertEqual(s.cap, 0.6); XCTAssertEqual(s.strictnessMinutes, 2); XCTAssertEqual(s.fadeSeconds, 60)
    }

    func testEveryTimeFollowsTheCap() {
        for c in [0.3, 0.5, 0.6, 0.75] {
            var q = Policy(); q.settings.cap = c
            XCTAssertEqual(q.excess(c), 0, "cap \(c)"); XCTAssertEqual(q.excess(1), 1, accuracy: 1e-9)
            let strict = q.settings.strictnessMinutes * 60
            XCTAssertEqual(q.secondsToFade(spentWh: 0, at: 1, scarcity: 1)!, strict, accuracy: 0.5, "cap \(c)")
            XCTAssertNil(q.secondsToFade(spentWh: 0, at: c, scarcity: 1))
            XCTAssertEqual(q.spend(q.budgetWh, at: c, scarcity: 1, for: strict * q.settings.refillFactor), 0,
                           accuracy: 1e-9, "cap \(c)")
            var level = 1.0, t = 0.0
            while level > c + 1e-6 && t < 1000 { level = q.fade(level, for: 1); t += 1 }
            XCTAssertEqual(t, q.settings.fadeSeconds, accuracy: 2, "cap \(c)")
            XCTAssertEqual(q.referenceHours(fullWh: 42, idleWatts: 3.57), 42 / (3.57 + q.screen.watts(c)), accuracy: 1e-9)
            XCTAssertTrue(q.inGrace(level: c + 1.0 / 16), "cap \(c)")          // one key step over is in the zone
            XCTAssertFalse(q.inGrace(level: c + 2.0 / 16), "cap \(c)")         // two are not
            XCTAssertFalse(q.inGrace(level: c))
        }
    }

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
    func testTheGraceZoneIsOneKeyStepWhateverTheBatteryOrTheScreen() {
        XCTAssertTrue(p.inGrace(level: step))                       // the zone takes no scarcity: a short battery
        XCTAssertFalse(p.inGrace(level: 0.5 + 2.0 / 16))            // two steps over
        XCTAssertFalse(p.inGrace(level: 0.5))                       // at the cap is not above it
        XCTAssertFalse(p.inGrace(level: 0.4))
        XCTAssertFalse(p.inGrace(level: step, margin: 0.8))         // a pill already up leaves a fifth below the edge
        XCTAssertTrue(p.inGrace(level: 0.5 + 0.04, margin: 0.8))
        var q = p; q.settings.graceSteps = 0
        XCTAssertFalse(q.inGrace(level: step))                      // 0 turns the zone off
        var r = p; r.screen.gamma = 2.1                             // the screen's curve does not move it
        XCTAssertTrue(r.inGrace(level: step)); XCTAssertFalse(r.inGrace(level: 0.5 + 2.0 / 16))
        var w = p; w.settings.graceSteps = 2
        XCTAssertTrue(w.inGrace(level: 0.5 + 2.0 / 16))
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

    func testKeyLevelsAreTrustedAfterThreeSettlesAndForgottenWhenUnused() {
        var k = KeyLevels()
        let t0 = Date()
        k.observe(0.67, at: t0); k.observe(0.6705, at: t0); XCTAssertEqual(k.trusted(at: t0), [])
        k.observe(0.6698, at: t0); XCTAssertEqual(k.trusted(at: t0).count, 1)          // three settles: trusted
        k.observe(0.6312, at: t0)                                                       // a slider position, once
        XCTAssertEqual(k.trusted(at: t0).count, 1)
        XCTAssertTrue(k.trusted(at: t0.addingTimeInterval(61 * 86400)).isEmpty)        // unused for 60 days: forgotten
        k.observe(0.7, at: t0.addingTimeInterval(61 * 86400))
        XCTAssertFalse(k.levels.contains { abs($0.level - 0.67) < 0.01 })              // and dropped on the next press
    }
    func testTheGraceZoneEndsAtTheFirstLearnedKeyLevelAboveTheCap() {
        let measured = (0...12).map { 1 - Double($0) * 0.0825 }                         // one key step = 8.25 points
        var q = Policy(keyLevels: measured); q.settings.cap = 0.6
        XCTAssertEqual(q.graceTop, 0.67, accuracy: 1e-9)
        XCTAssertTrue(q.inGrace(level: 0.67))                                           // one press over: quiet
        XCTAssertFalse(q.inGrace(level: 0.7525))                                        // two: not
        q.settings.graceSteps = 2; XCTAssertTrue(q.inGrace(level: 0.7525))
        q.settings.graceSteps = 0; XCTAssertFalse(q.inGrace(level: 0.67))
        var r = Policy(keyLevels: measured); r.settings.cap = 0.67                     // a cap on a key level
        XCTAssertTrue(r.inGrace(level: 0.7525)); XCTAssertFalse(r.inGrace(level: 0.67))
        var u = Policy(); u.settings.cap = 0.6                                         // nothing learned: keyStep
        XCTAssertEqual(u.graceTop, 0.6 + 1.0 / 16, accuracy: 1e-9)
        var v = Policy(keyLevels: [0.67]); v.settings.cap = 0.6; v.settings.graceSteps = 2
        XCTAssertEqual(v.graceTop, 0.67 + 1.0 / 16, accuracy: 1e-9)                    // one learned, then keyStep
    }
}
