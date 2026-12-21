// The rule pupillary follows, with no AppKit so it can be tested (DESIGN.md has the reasons).
// Every time and rate here is derived from the cap, the screen's power curve and the settings; none is a constant.
//
//   e        how far above the cap the screen is: its extra power over the cap ÷ the extra at full brightness (0…1)
//   s        scarcity: how long a full battery lasts at rest at the cap ÷ how long the battery lasts now (≥ 1)
//   cue      min(1, e·√s): what the banner shows; the same key press always shows at least e, more when battery is short
//   budget   the extra energy full brightness may spend before the fade, sized so full lasts `strictnessMinutes` at s = 1;
//            spent at (extra watts)·√s while above the cap; refilled in `refillFactor × strictnessMinutes` at or below
//   fade     once the budget is spent, light falls by a constant ratio per second, full to the cap in `fadeSeconds`
//   hold     a raise during the fade is respected for holdSeconds·(1 − 0.8·cue), and half that for each raise after
//   grace    up to the graceSteps-th brightness-key level above the cap (learned from where presses settle): no pill
//            stays, and the screen is dimmed back quietly
import Foundation

public struct Screen {
    public var wattsAtFull: Double   // the screen's power at full brightness above its dimmest
    public var gamma: Double         // power and light both go as level^gamma
    public var contentFactor: Double // worst-case content ÷ the content the curve was measured with (1 for an LCD)
    public init(wattsAtFull: Double = 6.56, gamma: Double = 2.2, contentFactor: Double = 1) {
        self.wattsAtFull = wattsAtFull; self.gamma = gamma; self.contentFactor = contentFactor
    }
    public func light(_ level: Double) -> Double { pow(min(max(level, 0), 1), gamma) }
    public func level(light: Double) -> Double { pow(min(max(light, 0), 1), 1 / gamma) }
    public func watts(_ level: Double) -> Double { wattsAtFull * contentFactor * light(level) }
}

public struct Settings {
    public var cap = 0.6                 // macOS's brightness scale, 0…1
    public var strictnessMinutes = 2.0   // how long full brightness lasts before the fade, on a good day
    public var refillFactor = 3.0        // a spent budget refills in this many times the strictness
    public var fadeSeconds = 60.0        // full to the cap
    public var holdSeconds = 30.0        // how long a raise during the fade is respected, at the smallest cue
    public var graceSteps = 1.0          // the grace zone: this many brightness-key levels above the cap (0: no zone)
    public var keyStep = 1.0 / 16        // one press of a brightness key, until the levels the keys land on are learned
    public init() {}
}

public struct Policy {
    public var screen: Screen
    public var settings: Settings
    /// The levels the brightness keys land on, learned (KeyLevels.trusted); empty until learned.
    public var keyLevels: [Double]
    public init(screen: Screen = Screen(), settings: Settings = Settings(), keyLevels: [Double] = []) {
        self.screen = screen; self.settings = settings; self.keyLevels = keyLevels
    }

    var cap: Double { settings.cap }
    var extraAtFull: Double { max(screen.watts(1) - screen.watts(cap), 1e-9) }

    /// The screen's extra power above the cap, in watts (0 at or below it).
    public func extraWatts(_ level: Double) -> Double { max(screen.watts(level) - screen.watts(cap), 0) }
    /// How far above the cap, 0…1.
    public func excess(_ level: Double) -> Double { min(extraWatts(level) / extraAtFull, 1) }
    /// Hours a full battery lasts at rest at the cap: the scarcity reference.
    public func referenceHours(fullWh: Double, idleWatts: Double) -> Double {
        fullWh / max(idleWatts + screen.watts(cap), 0.1)
    }
    /// Scarcity, ≥ 1; 1 when either figure is unknown (the cue then comes from e alone).
    public func scarcity(referenceHours: Double?, hoursLeft: Double?) -> Double {
        guard let r = referenceHours, let h = hoursLeft, r > 0, h > 0 else { return 1 }
        return max(1, r / h)
    }
    public func cue(level: Double, scarcity s: Double) -> Double { min(1, excess(level) * sqrt(max(s, 1))) }
    /// The top of the grace zone: the graceSteps-th key level above the cap. With no learned level above the cap, it is
    /// graceSteps × keyStep above it. Key levels are learned because the step is not the system's: an app that takes
    /// over the brightness keys can space them differently, and the cap need not sit on one.
    public var graceTop: Double {
        let n = Int(settings.graceSteps.rounded())
        guard n > 0 else { return cap }
        let above = keyLevels.filter { $0 > cap + 0.004 }.sorted()
        if above.count >= n { return above[n - 1] }
        if let last = above.last {   // some learned, not enough: count on from the last at keyStep
            return last + Double(n - above.count) * settings.keyStep
        }
        return cap + settings.graceSteps * settings.keyStep
    }
    /// Above the cap but by so little (at most the graceSteps-th key level above it) that no pill stays. It is counted
    /// in key levels, not by the cue: scarcity grows as the battery drains (about 2 at half charge), so a zone scaled by
    /// it would be empty for most of a day on battery; and a share of the power above the cap would hold a different
    /// number of key steps at each cap. `margin` (0…1) shrinks the zone, for a pill that is already up.
    public func inGrace(level: Double, margin: Double = 1) -> Bool {
        let over = level - cap
        return over > 0.004 && over <= (graceTop - cap) * margin + 0.002
    }

    /// What the budget holds, in Wh.
    public var budgetWh: Double { extraAtFull * settings.strictnessMinutes / 60 }
    /// The budget spent after `seconds` at `level`; never below 0 nor above the budget.
    public func spend(_ spentWh: Double, at level: Double, scarcity s: Double, for seconds: Double) -> Double {
        let next: Double
        if level > cap + 0.004 {
            next = spentWh + extraWatts(level) * sqrt(max(s, 1)) * seconds / 3600
        } else {
            next = spentWh - budgetWh / (settings.refillFactor * settings.strictnessMinutes * 60) * seconds
        }
        return min(max(next, 0), budgetWh)
    }
    public func isSpent(_ spentWh: Double) -> Bool { spentWh >= budgetWh - 1e-9 }
    /// Seconds until the fade starts at `level`, or nil at or below the cap.
    public func secondsToFade(spentWh: Double, at level: Double, scarcity s: Double) -> Double? {
        let rate = extraWatts(level) * sqrt(max(s, 1))
        guard rate > 0 else { return nil }
        return max(budgetWh - spentWh, 0) / rate * 3600
    }
    /// The level after fading for `seconds`: light falls by a constant ratio, reaching the cap from full in fadeSeconds.
    public func fade(_ level: Double, for seconds: Double) -> Double {
        guard level > cap else { return level }
        let k = log(screen.light(1) / screen.light(cap)) / settings.fadeSeconds
        let light = max(screen.light(cap), screen.light(level) * exp(-k * seconds))
        return max(cap, screen.level(light: light))
    }
    /// How long a raise during the fade is respected: shorter the higher the cue.
    public func hold(cue: Double) -> Double { settings.holdSeconds * (1 - 0.8 * min(max(cue, 0), 1)) }
}

/// The rest of the Mac's draw, from the battery chip's energy counter: each one-minute interval's average less the
/// screen's modeled share over it; the median of the last few minutes, so a spike counts only as long as it lasted and
/// one spiky minute cannot move it.
public struct DrawEstimator {
    public private(set) var minutes: [Double] = []
    public var keep = 5
    public init() {}
    /// Adds one chip interval; false (skipped) when it is not a clean minute (the chip updates every 60 s).
    @discardableResult
    public mutating func add(energyMilliJoules e: Double, seconds: Double, screenWatts: Double) -> Bool {
        guard seconds >= 50, seconds <= 70, e >= 0, e.isFinite, screenWatts.isFinite else { return false }
        minutes.append(max(e / seconds / 1000 - screenWatts, 0.5))
        if minutes.count > keep { minutes.removeFirst(minutes.count - keep) }
        return true
    }
    public var restWatts: Double? {
        guard !minutes.isEmpty else { return nil }
        let v = minutes.sorted(); return v[v.count / 2]
    }
}

/// The Mac's usual draw, learned from its own readings over the last week: a percentile of the samples (the median
/// for the scarcity reference, so an ordinary day reads as scarcity 1).
public struct IdleLearner {
    public var samples: [(Date, Double)] = []
    public var percentile = 0.2
    public var week: TimeInterval = 7 * 86400
    public var keep = 2000
    public init(samples: [(Date, Double)] = []) { self.samples = samples }
    public mutating func add(_ watts: Double, at date: Date = Date()) {
        samples.append((date, watts))
        samples.removeAll { $0.0 < date.addingTimeInterval(-week) }
        if samples.count > keep { samples.removeFirst(samples.count - keep) }
    }
    /// The chosen percentile, or nil with fewer than 30 samples.
    public var idleWatts: Double? {
        guard samples.count >= 30 else { return nil }
        let v = samples.map(\.1).sorted()
        return v[Int(Double(v.count - 1) * min(max(percentile, 0), 1))]
    }
}

/// The levels the brightness keys land on, learned from where the person's own presses settle. A level is trusted once
/// it has been seen `trustCount` times (a key press lands on the same level every time; a dragged slider almost never
/// does) and is forgotten when not seen for `forgetDays`, so a change of step (another app taking over the keys, a
/// system update) replaces the old levels by itself.
public struct KeyLevels {
    public struct Level: Equatable {
        public var level: Double; public var count: Int; public var last: Date
        public init(level: Double, count: Int, last: Date) { self.level = level; self.count = count; self.last = last }
    }
    public private(set) var levels: [Level]
    public var tolerance = 0.002
    public var trustCount = 3
    public var forgetDays = 60.0
    public init(levels: [Level] = []) { self.levels = levels }
    public mutating func observe(_ level: Double, at date: Date = Date()) {
        guard level.isFinite, level >= 0, level <= 1 else { return }
        levels.removeAll { date.timeIntervalSince($0.last) > forgetDays * 86400 }
        if let i = levels.firstIndex(where: { abs($0.level - level) <= tolerance }) {
            levels[i].count += 1; levels[i].last = date
        } else {
            levels.append(Level(level: level, count: 1, last: date))
            if levels.count > 200 {   // slider positions that never repeat: drop the least seen
                levels.sort { ($0.count, $0.last) > ($1.count, $1.last) }; levels.removeLast(levels.count - 200)
            }
        }
    }
    public func trusted(at date: Date = Date()) -> [Double] {
        levels.filter { $0.count >= trustCount && date.timeIntervalSince($0.last) <= forgetDays * 86400 }
            .map(\.level).sorted()
    }
}
