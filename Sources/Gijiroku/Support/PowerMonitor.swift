import Foundation
import IOKit.ps

/// Tracks whether the Mac runs on AC power, and reports changes.
@MainActor
final class PowerMonitor: ObservableObject {
    @Published private(set) var isOnAC: Bool = PowerMonitor.readIsOnAC()
    /// Charge of the internal battery in percent; nil on Macs without a battery.
    @Published private(set) var batteryPercent: Int? = PowerMonitor.readBatteryPercent()
    /// Called whenever the power source or the charge changes.
    var onChange: (() -> Void)?
    /// Called when the Mac goes from battery to AC power.
    var onACConnected: (() -> Void)?

    private var source: CFRunLoopSource?

    init() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    func refresh() {
        let now = Self.readIsOnAC()
        let was = isOnAC
        isOnAC = now
        batteryPercent = Self.readBatteryPercent()
        if now, !was { onACConnected?() }
        onChange?()
    }

    /// GIJIROKU_FAKE_BATTERY_PERCENT=n pretends the battery is at n % (for testing).
    nonisolated static func readBatteryPercent() -> Int? {
        if let fake = ProcessInfo.processInfo.environment["GIJIROKU_FAKE_BATTERY_PERCENT"], let n = Int(fake) { return n }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = desc[kIOPSCurrentCapacityKey] as? Int,
                  let max = desc[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return current * 100 / max
        }
        return nil
    }

    /// Desktops without a battery count as AC.
    /// GIJIROKU_FAKE_BATTERY=1 pretends to run on battery (for testing the power queue).
    nonisolated static func readIsOnAC() -> Bool {
        if ProcessInfo.processInfo.environment["GIJIROKU_FAKE_BATTERY"] == "1" { return false }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        else { return true }
        return type == kIOPMACPowerKey
    }
}
