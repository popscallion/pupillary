// `pupillary calibrate`: measures this Mac's screen at its worst case for content (DESIGN.md, "Calibration").
// On the charger (the battery chip's SystemLoad excludes charging), it covers the built-in display with white, holds
// each brightness level long enough for SystemLoad's minute of lag, then repeats two levels with black to show how much
// content matters on this panel. It fits power = wattsAtFull × level^gamma to the white readings and writes them, with
// the date, the Mac's model and the black readings, to ~/.config/brightness-by-power-calibration.json, which the helper
// reads within a minute. About 18 minutes; leave the Mac alone while it runs. PUPILLARY_CAL_HOLD sets the seconds per
// level (default 150).
import AppKit
import Stroma
import IOKit.pwr_mgt

enum Calibrate {
    static func run() -> Never {
        guard Mac.powerSource() == "charger" else {
            print("✗ plug the Mac in first: its power reading leaves out charging, so it is right only on the charger"); exit(2)
        }
        guard let display = Mac.builtInDisplay(), let screen = NSScreen.showing(display) else {
            print("✗ no built-in display is on"); exit(2)
        }
        let hold = Double(ProcessInfo.processInfo.environment["PUPILLARY_CAL_HOLD"] ?? "") ?? 150
        let original = Mac.brightness() ?? 0.5
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Keep the display awake for the whole run, and put the brightness back however it ends.
        var assertion: IOPMAssertionID = 0
        IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                    IOPMAssertionLevel(kIOPMAssertionLevelOn), "pupillary calibrate" as CFString, &assertion)
        restoreLevel = original
        for sig in [SIGINT, SIGTERM] {
            signal(sig) { _ in Mac.setBrightness(Calibrate.restoreLevel); print("✗ stopped; brightness put back"); exit(1) }
        }
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let steps: [(white: Bool, level: Double)] = [(true, 0), (true, 0.25), (true, 0.5), (true, 0.75), (true, 1),
                                                     (false, 1), (false, 0)]
        print("· calibrating: \(steps.count) steps of \(Int(hold)) s; leave the Mac alone")
        Thread.detachNewThread {
            var white: [Double: Double] = [:], black: [Double: Double] = [:]
            for (i, step) in steps.enumerated() {
                DispatchQueue.main.sync {
                    window.backgroundColor = step.white ? .white : .black
                    window.orderFrontRegardless()
                    Mac.setBrightness(step.level)
                }
                var samples: [Double] = []
                let start = Date()
                while Date().timeIntervalSince(start) < hold {
                    Thread.sleep(forTimeInterval: 5)
                    // Abort rather than fit wrong readings: unplugged, or the level moved (auto-brightness, a key).
                    if Mac.powerSource() != "charger" { abort("the Mac was unplugged") }
                    if let now = Mac.brightness(), abs(now - step.level) > 0.01 {
                        abort("the brightness moved (\(String(format: "%.3f", now)) instead of \(step.level)); turn off automatic brightness and try again")
                    }
                    if Date().timeIntervalSince(start) >= hold - 60, let b = Mac.battery(), b.loadW.isFinite, b.loadW > 0 {
                        samples.append(b.loadW)
                    }
                }
                let mean = samples.isEmpty ? .nan : samples.reduce(0, +) / Double(samples.count)
                if step.white { white[step.level] = mean } else { black[step.level] = mean }
                print("  \(i + 1)/\(steps.count) \(step.white ? "white" : "black") at \(step.level): \(String(format: "%.2f", mean)) W")
            }
            DispatchQueue.main.sync { window.orderOut(nil); Mac.setBrightness(original) }
            IOPMAssertionRelease(assertion)
            finish(white: white, black: black)
        }
        app.run()
        exit(0)
    }

    static var restoreLevel = 0.5
    static func abort(_ why: String) -> Never {
        Mac.setBrightness(restoreLevel); print("✗ \(why); brightness put back, nothing written"); exit(1)
    }

    static func finish(white: [Double: Double], black: [Double: Double]) -> Never {
        guard let base = white[0], base.isFinite else { print("✗ no reading at the dimmest level"); exit(1) }
        let points = white.filter { $0.key > 0 && $0.value.isFinite && $0.value - base > 0.05 }.map { (log($0.key), log($0.value - base)) }
        guard points.count >= 3 else { print("✗ too few usable readings to fit: \(white); nothing written"); exit(1) }
        let n = Double(points.count), sx = points.map(\.0).reduce(0, +), sy = points.map(\.1).reduce(0, +)
        let sxx = points.map { $0.0 * $0.0 }.reduce(0, +), sxy = points.map { $0.0 * $0.1 }.reduce(0, +)
        let gamma = (n * sxy - sx * sy) / (n * sxx - sx * sx)
        let watts = exp((sy - gamma * sx) / n)
        guard watts.isFinite, gamma.isFinite, watts > 0, gamma > 0 else { print("✗ the fit failed; nothing written"); exit(1) }
        var model = [CChar](repeating: 0, count: 64); var len = model.count
        sysctlbyname("hw.model", &model, &len, nil, 0)
        let cal = StateFile(name: "brightness-by-power-calibration")
        cal["screenWattsAtFull"] = watts
        cal["screenGamma"] = gamma
        cal["whiteWatts"] = Dictionary(uniqueKeysWithValues: white.filter { $0.value.isFinite }.map { ("\($0.key)", $0.value) })
        cal["blackWatts"] = Dictionary(uniqueKeysWithValues: black.filter { $0.value.isFinite }.map { ("\($0.key)", $0.value) })
        cal["measuredAt"] = ISO8601DateFormatter().string(from: Date())
        cal["model"] = String(cString: model)
        cal.save()
        let w1 = (white[1] ?? .nan) - base, b1 = (black[1] ?? .nan) - (black[0] ?? base)
        print(String(format: "✓ calibrated: screen %.2f W at full above its dimmest, gamma %.2f", watts, gamma))
        if b1.isFinite, w1.isFinite, w1 > 0 {
            print(String(format: "  content: black costs %.0f%% of white at full brightness (100%% means content does not matter)",
                         100 * b1 / w1))
        }
        print("  written to \(cal.url.path); the helper picks it up within a minute")
        exit(0)
    }
}
