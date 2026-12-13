import Foundation
import IOKit.ps

/// Tracks whether the Mac runs on AC power, and reports changes.
@MainActor
final class PowerMonitor: ObservableObject {
    @Published private(set) var isOnAC: Bool = PowerMonitor.readIsOnAC()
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

    private func refresh() {
        let now = Self.readIsOnAC()
        let was = isOnAC
        isOnAC = now
        if now, !was { onACConnected?() }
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
