// What pupillary reads from and sets on the Mac: the built-in display's brightness (macOS's own scale, through the
// private DisplayServices framework, the same one the brightness keys use), the power source, idle time, and the
// battery's remaining energy and the whole Mac's power draw.
import CoreGraphics
import Foundation
import IOKit
import IOKit.ps

private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
private let ds: (get: GetFn, set: SetFn) = {
    guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
          let g = dlsym(h, "DisplayServicesGetBrightness"), let s = dlsym(h, "DisplayServicesSetBrightness")
    else { FileHandle.standardError.write("DisplayServices is not available\n".data(using: .utf8)!); exit(2) }
    return (unsafeBitCast(g, to: GetFn.self), unsafeBitCast(s, to: SetFn.self))
}()

enum Mac {
    static func builtInDisplay() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16); var n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }
    /// The built-in display's level, 0...1, or nil while it is asleep or absent.
    static func brightness() -> Double? {
        guard let d = builtInDisplay(), CGDisplayIsAsleep(d) == 0 else { return nil }
        var b: Float = 0
        return ds.get(d, &b) == 0 ? Double(b) : nil
    }
    static func setBrightness(_ v: Double) {
        if let d = builtInDisplay() { _ = ds.set(d, Float(min(max(v, 0), 1))) }
    }
    /// "battery" or "charger".
    static func powerSource() -> String {
        let snap = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let t = IOPSGetProvidingPowerSourceType(snap)?.takeUnretainedValue() as String?
        return t == kIOPMBatteryPowerKey ? "battery" : "charger"
    }
    /// The battery chip's energy counter (millijoules the whole Mac has used; it steps once a minute), the time of its
    /// last update (seconds since 1970) and macOS's own average time to empty (minutes), when the chip reports them.
    static func telemetry() -> (energyMJ: Double, updated: Double, avgMinutes: Double?)? {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }
        func prop(_ k: String) -> Any? {
            IORegistryEntryCreateCFProperty(svc, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        guard let tel = prop("PowerTelemetryData") as? [String: Any],
              let e = (tel["AccumulatedSystemLoad"] as? NSNumber)?.doubleValue,
              let t = (prop("UpdateTime") as? NSNumber)?.doubleValue else { return nil }
        let avg = (prop("AvgTimeToEmpty") as? NSNumber)?.doubleValue
        return (e, t, avg.flatMap { $0 > 0 && $0 < 65535 ? $0 : nil })
    }
    /// Seconds since the last input from any keyboard, trackpad or mouse. The HID state counts the brightness keys,
    /// which the session state does not (they are handled by the system and never reach the session as events), so a
    /// press of those keys alone counts as someone at the Mac.
    static func idleSeconds() -> Double {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
    }
    /// Remaining battery energy (Wh), the battery's full energy as it is today (Wh: its worn capacity, so it follows
    /// wear), and the whole Mac's draw (W, the battery chip's SystemLoad, about a minute behind).
    static func battery() -> (whLeft: Double, fullWh: Double, loadW: Double)? {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }
        func prop(_ k: String) -> Any? {
            IORegistryEntryCreateCFProperty(svc, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        guard let data = prop("BatteryData") as? [String: Any],
              let mAh = (data["RemainingCapacity"] as? NSNumber)?.doubleValue,
              let mV = (prop("Voltage") as? NSNumber)?.doubleValue,
              let tel = prop("PowerTelemetryData") as? [String: Any],
              let mW = (tel["SystemLoad"] as? NSNumber)?.doubleValue
        else { return nil }
        let full = (prop("AppleRawMaxCapacity") as? NSNumber)?.doubleValue
            ?? (data["FullChargeCapacity"] as? NSNumber)?.doubleValue ?? mAh
        return (mAh * mV / 1e6, full * mV / 1e6, mW / 1000)
    }
}
