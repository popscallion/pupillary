// pupillary: one remembered brightness level per power source, and a battery cap that trains its user (DESIGN.md).
// - Each power source remembers the last level used on it, and the Mac switches levels by itself on plug and unplug.
//   Every 15 s, while the display is awake and someone used the Mac in the last 20 s, it saves the current level as the
//   current source's level (so a display dimmed for idleness is never saved). A change while asleep is handled 2 s
//   after wake. The battery level it saves is never above the cap.
// - On battery, above the cap, a fixed-size gauge shows the time left; its colored part is the cue (PowerPolicy),
//   green to amber to red. Above the cap a budget is spent; once spent, the screen fades to the cap. A raise during the
//   fade is held for a while; the pause button pins the brightness until the Mac is plugged in.
// - Just above the cap (the grace zone, up to graceSteps key steps) no gauge stays: a change by hand shows it for 1.5 s, and
//   3 s after the last change the screen is dimmed back to the cap at the fade's rate, with nothing shown. Raised back
//   into the zone by hand within holdSeconds of that, the level is taken as meant: the gauge stays and the budget runs.
//   At or below the cap, a change by hand shows the gauge for 1.5 s too.
// - Silent (`silent: true` in the settings): no gauge, no sound and no announcements; the budget, the fade and the
//   quiet fade run as usual.
// - `pupillary calibrate` measures this Mac's screen at its worst case (Calibrate.swift).
// Files in ~/.config: brightness-by-power.json (the helper's state, written by it), brightness-by-power-settings.json
// (settings, written only by a person, read every minute), brightness-by-power-idle.json (the learned idle draw) and
// brightness-by-power-calibration.json (written by `calibrate`, read every minute).
import AppKit
import Stroma
import PowerPolicy

if CommandLine.arguments.dropFirst().first == "calibrate" { Calibrate.run() }

let state = StateFile(name: "brightness-by-power")
var settingsFile = StateFile(name: "brightness-by-power-settings")
var calibration = StateFile(name: "brightness-by-power-calibration")
let idleFile = StateFile(name: "brightness-by-power-idle")
let keyFile = StateFile(name: "brightness-by-power-keylevels")

/// The rule, rebuilt from the settings and the calibration (calibration first; then the settings; then the defaults,
/// measured on a 13-inch MacBook Air M4, Mac16,12: README "Settings").
var policy: Policy {
    /// A positive finite setting, or the default (a 0 or a typo must not stop the helper).
    func set(_ k: String, _ d: Double) -> Double {
        let v = settingsFile.double(k, default: d); return v.isFinite && v > 0 ? v : d
    }
    func cal(_ k: String, _ d: Double) -> Double {
        let v = (calibration[k] as? NSNumber)?.doubleValue ?? .nan; return v.isFinite && v > 0 ? v : set(k, d)
    }
    var s = Settings()
    s.cap = min(set("cap", s.cap), 1)
    s.strictnessMinutes = set("strictnessMinutes", s.strictnessMinutes)
    s.refillFactor = set("refillFactor", s.refillFactor)
    s.fadeSeconds = set("fadeSeconds", s.fadeSeconds)
    s.holdSeconds = set("holdSeconds", s.holdSeconds)
    s.keyStep = min(set("keyStep", s.keyStep), 1)
    let g = settingsFile.double("graceSteps", default: s.graceSteps); s.graceSteps = g.isFinite && g >= 0 ? min(g, 16) : s.graceSteps
    return Policy(screen: Screen(wattsAtFull: cal("screenWattsAtFull", 6.56), gamma: cal("screenGamma", 2.2),
                                 contentFactor: set("screenContentFactor", 1)), settings: s, keyLevels: keyLevels.trusted())
}
var cap: Double { policy.settings.cap }
/// The rest of the Mac at rest, before any learning: the whole Mac measured at about 5 W at rest with the screen at 0.5,
/// minus the screen's share there (measured on the reference Mac, DESIGN.md). A measurement, so it does not follow the cap.
var restDefault: Double { settingsFile.double("restWattsDefault", default: max(5 - policy.screen.watts(0.5), 1.5)) }

// Dimming state, kept in the file so a restart keeps it. Plugging in clears it.
var spentWh: Double { get { state.double("spentWh", default: 0) } set { state["spentWh"] = newValue } }
var paused: Bool { get { state["paused"] as? Bool ?? false } set { state["paused"] = newValue; state.save() } }
/// The usual draw of the rest of the Mac over the last week (the median), the scarcity reference.
var learner: IdleLearner = {
    var l = IdleLearner(samples: ((idleFile["samples"] as? [[Double]]) ?? []).compactMap {
        $0.count == 2 ? (Date(timeIntervalSince1970: $0[0]), $0[1]) : nil
    })
    l.percentile = 0.5
    return l
}()

/// The levels the brightness keys land on, learned from the person's own presses (KeyLevels).
var keyLevels = KeyLevels(levels: ((keyFile["levels"] as? [[Double]]) ?? []).compactMap {
    $0.count == 3 ? KeyLevels.Level(level: $0[0], count: Int($0[1]), last: Date(timeIntervalSince1970: $0[2])) : nil
})
func saveKeyLevels() {
    keyFile["levels"] = keyLevels.levels.map { [$0.level, Double($0.count), $0.last.timeIntervalSince1970] }; keyFile.save()
}
var pressSettling = false   // a change by hand has been seen and the level has not yet held still

/// Where a press by hand settles, on any power source: the first reading after it that has not moved since the one
/// before (a press slides for about a quarter of a second, and ticks are half a second apart) and that this helper did
/// not set. Called before `lastLevel` moves on.
func learnKeyLevel(_ l: Double?, idle: Double) {
    guard let l, let prev = lastLevel else { return }
    let moved = abs(prev - l) > 0.003
    if moved && !ours(l) && idle < 2 && prevIdle < 30 { pressSettling = true; return }
    guard pressSettling, !moved else { return }
    pressSettling = false
    guard abs(prev - l) < 0.0005, !ours(l) else { return }
    let before = keyLevels.trusted()
    keyLevels.observe(l); saveKeyLevels()
    if keyLevels.trusted() != before { Log.line("key levels now \(keyLevels.trusted().map(f4))") }
}

func f4(_ v: Double) -> String { String(format: "%.4f", v) }

// MARK: one level per power source

func remember(_ src: String, _ why: String) {
    guard var b = Mac.brightness() else { return }
    if src == "battery" { b = min(b, cap) }
    if let old = state[src] as? Double, abs(old - b) < 0.002 { return }
    state[src] = b; state.save(); Log.line("saved \(src) = \(f4(b)) (\(why))")
}
func check(_ why: String, awake: Bool) {
    let now = Mac.powerSource()
    let was = state["source"] as? String
    if was == now { return }
    if let was, awake, Mac.idleSeconds() < 20, Date().timeIntervalSince(lastWake) > 5 { remember(was, "before switching") }
    state["source"] = now
    lastTelemetry = nil   // a minute that spans a power change is not counted
    if now == "charger" { spentWh = 0; state["paused"] = false; holdUntil = nil; holds = 0; lastSpent = .distantPast }
    var want = state[now] as? Double ?? (now == "battery" ? cap : nil)
    if now == "battery", let w = want { want = min(w, cap) }
    if let want {
        set(want); state[now] = want
        Log.line("\(why): \(was ?? "?") -> \(now), set \(f4(want))")
    } else {
        Log.line("\(why): \(was ?? "?") -> \(now), no level saved yet; keeping the current one")
        remember(now, "first time on \(now)")
    }
    state.save()
}

// MARK: what the battery says

var history: [(Date, Double)] = []   // the level each tick, kept 6 minutes: the screen's share of each chip minute
var draw = DrawEstimator()           // the rest of the Mac, from the chip's energy counter
var lastTelemetry: (energyMJ: Double, updated: Double, avgMinutes: Double?)?
var lastTypical = Date.distantPast

/// The screen's mean modeled power over [from, to] (seconds since 1970), or nil when the level history covers too
/// little of it (the display was asleep, or the helper had just started).
func screenMean(from: Double, to: Double) -> Double? {
    let p = policy
    let inside = history.filter { $0.0.timeIntervalSince1970 >= from && $0.0.timeIntervalSince1970 <= to }
    guard Double(inside.count) >= (to - from) * 2 * 0.8 else { return nil }   // ticks are 0.5 s apart
    return inside.map { p.screen.watts($0.1) }.reduce(0, +) / Double(inside.count)
}
/// Reads the battery. Each new chip minute adds its rest-of-Mac average to the estimator (and to the week's record of
/// the usual draw) and logs this helper's estimate beside macOS's. Returns the hours left at the current level (what the
/// pill shows), the hours left with the screen at the cap (for scarcity), and the reference.
func readBattery(level: Double) -> (hoursLeft: Double?, hoursAtCap: Double?, referenceHours: Double?) {
    guard let b = Mac.battery(), b.whLeft.isFinite, b.fullWh.isFinite, b.whLeft > 0 else { return (nil, nil, nil) }
    let p = policy
    if let t = Mac.telemetry() {
        if let last = lastTelemetry, t.updated > last.updated {
            let secs = t.updated - last.updated
            if let screen = screenMean(from: last.updated, to: t.updated),
               draw.add(energyMilliJoules: t.energyMJ - last.energyMJ, seconds: secs, screenWatts: screen),
               let r = draw.restWatts {
                if Date().timeIntervalSince(lastTypical) > 300 {   // the week's record: one sample every 5 minutes
                    learner.add(r); lastTypical = Date()
                    idleFile["samples"] = learner.samples.map { [$0.0.timeIntervalSince1970, $0.1] }; idleFile.save()
                }
                let ours = b.whLeft / max(r + p.screen.watts(level), 0.5)
                Log.line("minute: Mac \(String(format: "%.2f", (t.energyMJ - last.energyMJ) / secs / 1000)) W, screen \(String(format: "%.2f", screen)) W, rest (median) \(String(format: "%.2f", r)) W; time left: ours \(Terse.duration(ours * 3600)), macOS \(t.avgMinutes.map { Terse.duration($0 * 60) } ?? "n/a")")
            }
        }
        lastTelemetry = t
    }
    let r = draw.restWatts ?? fallbackRest(b.loadW, level: level)
    return (b.whLeft / max(r + p.screen.watts(level), 0.5), b.whLeft / max(r + p.screen.watts(cap), 0.5),
            p.referenceHours(fullWh: b.fullWh, idleWatts: learner.idleWatts ?? restDefault))
}
/// Before the first clean chip minute (or with no counter): the snapshot less the screen over the last minute, else
/// the default.
func fallbackRest(_ loadW: Double, level: Double) -> Double {
    let now = Date().timeIntervalSince1970
    guard loadW > 0, let screen = screenMean(from: now - 60, to: now) else { return restDefault }
    return max(loadW - screen, 0.5)
}

// MARK: the gauge and the fade

let gauge = Gauge()
/// No cue at all (`silent: true` in the settings, read every minute): the gauge stays hidden and nothing is heard or
/// announced, while the dimming runs as usual. A pause made before going silent lasts until the Mac is plugged in.
var silent: Bool { (settingsFile["silent"] as? Bool) ?? false }
/// Everything the person sees or hears goes through here, so silence is one check.
enum Cue {
    static func show(_ text: String, used: Double, color: NSColor, button: Banner.Button? = nil, on screen: NSScreen?) {
        if silent { gauge.hide(); return }
        gauge.show(text, used: used, color: color, button: button, on: screen)
    }
    static func hide() { gauge.hide() }
    static func announce(_ text: String) { if !silent { gauge.announce(text) } }
    static func sound() { if !silent { NSSound(named: "Basso")?.play() } }
}
var lastTick = Date()
var lastLevel: Double?
var lastSet: Double?          // the level this helper last set, to tell its own changes from anyone else's
var over = false
var fadedByUs = false         // the last drop toward the cap was the fade's, not the user's
var holdUntil: Date?
var holds = 0                 // raises during this fade; each gives half the hold of the one before
var lastHold = 0.0
var lastRaise = Date.distantPast
var lastSpent = Date.distantPast   // when the budget was last found spent: a raise just after the fade still gets a hold
var band = -1
var lastPress = Date.distantPast   // the last change made by hand: the gauge shows for flashSeconds after it
var lastOther = Date.distantPast   // the last change not made by this helper: the quiet fade waits settleSeconds after it
var lastQuiet = Date.distantPast   // the last step of a quiet fade
var quiet = false                  // a quiet fade is under way (for the log)
var graceMeant = false             // raised back into the grace zone by hand just after a quiet fade: treated as above it
let flashSeconds = 1.5, settleSeconds = 3.0
var prevIdle = 1e9                 // idle seconds at the previous tick
var lastWake = Date.distantPast
var fading = false

func set(_ level: Double) { Mac.setBrightness(level); lastSet = level }
func ours(_ level: Double) -> Bool { lastSet.map { abs($0 - level) < 0.003 } ?? false }

func tick() {
    let now = Date(), elapsed = min(max(now.timeIntervalSince(lastTick), 0), 3600); lastTick = now
    let idle = Mac.idleSeconds(); defer { prevIdle = idle }
    let l = Mac.brightness()
    if let l { history.append((now, l)); history.removeAll { $0.0 < now.addingTimeInterval(-360) } }
    learnKeyLevel(l, idle: idle)
    let p = policy
    defer { lastLevel = l }
    guard state["source"] as? String == "battery", Mac.powerSource() == "battery", let l else {
        // On the charger nothing shows; with the display asleep the budget refills for the whole time.
        if over { Log.line("gauge hidden (\(l.map(f4) ?? "display asleep"))") }
        spentWh = p.spend(spentWh, at: cap, scarcity: 1, for: elapsed)
        over = false; quiet = false; graceMeant = false; Cue.hide(); return
    }
    let changedByOther = (lastLevel.map { abs($0 - l) > 0.003 } ?? false) && !ours(l)
    // The person's own press: someone was at the Mac at this tick and the one before (macOS restoring the level after
    // its idle dim happens on the first input after a long idle, so it is not counted).
    let byUser = changedByOther && idle < 2 && prevIdle < 30
    if changedByOther { fadedByUs = false; lastOther = now }
    if byUser { lastPress = now }
    let (hours, hoursAtCap, ref) = readBattery(level: l)
    let s = p.scarcity(referenceHours: ref, hoursLeft: hoursAtCap)
    let cue = p.cue(level: l, scarcity: s)
    let text = hours.map { Terse.duration($0 * 3600) } ?? "–"
    let flashing = now.timeIntervalSince(lastPress) < flashSeconds
    /// The brief gauge after a change by hand (no button: it is gone before it could be pressed).
    func flash() { Cue.show(text, used: cue, color: Scale.color(cue), on: Mac.builtInDisplay().flatMap(NSScreen.showing)) }

    guard l > cap + 0.004 else {
        if over {
            Cue.hide()
            Cue.announce("Brightness back at the battery cap")
            Log.line("back at the cap (\(f4(l)), \(byUser ? "by hand" : fadedByUs ? "the fade" : "not by hand"))")
        } else if flashing { flash() } else { Cue.hide() }
        spentWh = p.spend(spentWh, at: l, scarcity: s, for: elapsed)
        if fading { fading = false; Log.line("fade reached the cap") }
        if quiet { quiet = false; Log.line("quiet fade reached the cap") }
        over = false; fadedByUs = false; holdUntil = nil; holds = 0; band = -1; graceMeant = false
        return
    }
    // The grace zone. Once the gauge is up, it stays until the level is a fifth of the zone below its edge, so small
    // changes the person did not make (auto-brightness near the edge) do not make it flicker; a change by hand uses the
    // edge itself.
    if byUser, let prev = lastLevel, l > prev, p.inGrace(level: l),
       now.timeIntervalSince(lastQuiet) < p.settings.holdSeconds, !graceMeant {
        graceMeant = true; Log.line("raised back into the grace zone by hand at \(f4(l)): taken as meant")
    }
    if !graceMeant && p.inGrace(level: l, margin: over && !byUser ? 0.8 : 1) {
        if over {
            over = false; band = -1
            Cue.announce("Brightness just above the battery cap")
            Log.line("into the grace zone at \(f4(l)) (\(byUser ? "by hand" : fadedByUs ? "the fade" : "not by hand"))")
        }
        if fading { fading = false; Log.line("fade handed to the quiet fade at \(f4(l))") }
        if flashing { flash() } else { Cue.hide() }
        spentWh = p.spend(spentWh, at: l, scarcity: s, for: elapsed)
        let held = holdUntil.map { now < $0 } ?? false
        if !paused && !held && now.timeIntervalSince(lastOther) >= settleSeconds {
            let next = p.fade(l, for: min(elapsed, 2))
            if next < l - 0.0005 { set(next); fadedByUs = true; lastQuiet = now }
            if !quiet { quiet = true; Log.line("quiet fade from \(f4(l))") }
        }
        return
    }
    if quiet { quiet = false; Log.line("quiet fade stopped at \(f4(l))") }
    if !over {
        over = true; fadedByUs = false
        if byUser && !graceMeant { Cue.sound() }
        Cue.announce("Brightness above the battery cap")
        Log.line("over the cap at \(f4(l)) (\(byUser ? "by hand" : "not by hand")); scarcity \(f4(s)), cue \(f4(cue)), budget spent \(f4(spentWh)) of \(f4(p.budgetWh)) Wh")
    }
    let screen = Mac.builtInDisplay().flatMap(NSScreen.showing)
    // Color bands for VoiceOver, with a margin so noise near a boundary does not make them flap.
    let edges = [1.0 / 3, 2.0 / 3]
    let raw = cue < edges[0] ? 0 : cue < edges[1] ? 1 : 2
    if band < 0 { band = raw } else if raw != band {
        let edge = edges[min(raw, band)]
        if abs(cue - edge) > 0.05 { band = raw; Cue.announce(["Green", "Amber", "Red"][raw]) }
    }

    if paused {
        Cue.show(text, used: cue, color: Scale.color(cue), button: .init(symbol: "pin.fill", name: "Resume dimming") {
            paused = false; Log.line("dimming resumed") }, on: screen)
        return
    }
    // A long gap (the Mac slept) refills first; only the last 2 s of it count as time above the cap.
    if elapsed > 2 { spentWh = p.spend(spentWh, at: cap, scarcity: s, for: elapsed - 2) }
    spentWh = p.spend(spentWh, at: l, scarcity: s, for: min(elapsed, 2))
    if p.isSpent(spentWh) { lastSpent = now }
    let spent = now.timeIntervalSince(lastSpent) < p.settings.holdSeconds
    if changedByOther, let prev = lastLevel, l > prev, spent {
        if now.timeIntervalSince(lastRaise) > 1 {   // one press can ramp over two ticks: count it once
            lastHold = holds == 0 ? p.hold(cue: cue) : lastHold / 2
            holds += 1
            holdUntil = max(holdUntil ?? now, now.addingTimeInterval(lastHold))
            Log.line("raised to \(f4(l)) during the fade; holding \(Int(lastHold)) s")
        }
        lastRaise = now
    }
    if spent && !(holdUntil.map { now < $0 } ?? false) {   // during a hold the fade waits
        let next = p.fade(l, for: min(elapsed, 2))
        if next < l - 0.0005 { set(next); fadedByUs = true }
        if !fading { fading = true; Log.line("fade started at \(f4(l))") }
    }
    if fading && !spent { fading = false; Log.line("fade stopped at \(f4(l))") }
    Cue.show(text, used: cue, color: Scale.color(cue), button: .init(symbol: "pause.fill", name: "Pause dimming until plugged in") {
        paused = true; Log.line("dimming paused until plugged in") }, on: screen)
}

// MARK: start

state["idleSamples"] = nil   // earlier versions kept the idle samples here; they have their own file now
Log.line("start, source \(Mac.powerSource()), state \(state.values), settings \(settingsFile.values)")
check("start", awake: false)
let rl = IOPSNotificationCreateRunLoopSource({ _ in check("power change", awake: true) }, nil).takeRetainedValue()
CFRunLoopAddSource(CFRunLoopGetMain(), rl, .commonModes)
NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
    lastWake = Date()
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { check("wake", awake: false) }
}
Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
    if Mac.idleSeconds() < 20, let src = state["source"] as? String, src == Mac.powerSource() { remember(src, "in use") }
    state.save()
}
Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
    settingsFile = StateFile(name: "brightness-by-power-settings"); calibration = StateFile(name: "brightness-by-power-calibration")
}
RunLoop.main.add(Timer(timeInterval: 0.5, repeats: true) { _ in tick() }, forMode: .common)
Helper.run()
