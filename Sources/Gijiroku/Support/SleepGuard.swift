import AppKit
import IOKit
import IOKit.pwr_mgt

/// Keeps the Mac awake while recording.
///
/// - Idle sleep is always prevented with a power assertion (no permission needed).
/// - Sleep on closing the lid can only be prevented with `pmset disablesleep 1`, which
///   needs root. When the user opts in, a one-time admin prompt installs a sudoers rule
///   that allows exactly `pmset -a disablesleep 0|1` without a password. The flag is
///   always turned back off when recording stops, when the app quits, and at launch.
@MainActor
final class SleepGuard {
    private static let sudoersPath = "/etc/sudoers.d/gijiroku"
    private static let activeKey = "disableSleepActive"
    private var assertion: IOPMAssertionID = 0

    // MARK: Recording

    func begin(preventLidSleep: Bool) {
        if assertion == 0 {
            IOPMAssertionCreateWithName(
                kIOPMAssertPreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Gijiroku is recording" as CFString,
                &assertion
            )
        }
        // If another tool already disabled sleep, leave it alone so that stopping the
        // recording does not turn that tool's setting off.
        if preventLidSleep, !Self.isSleepDisabled(), Self.isHelperInstalled(), Self.runPMSet(disable: true) {
            UserDefaults.standard.set(true, forKey: Self.activeKey)
        }
    }

    func end() {
        if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
        restoreLidSleep()
    }

    /// Turn `disablesleep` back off if this app turned it on (also after a crash).
    func restoreLidSleep() {
        guard UserDefaults.standard.bool(forKey: Self.activeKey) else { return }
        if Self.runPMSet(disable: false) {
            UserDefaults.standard.set(false, forKey: Self.activeKey)
        }
    }

    /// The current system-wide `disablesleep` value, read from `pmset -g` (no root needed).
    private static func isSleepDisabled() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        // Reading to the end also waits for the command, without spinning the run loop.
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return output.split(separator: "\n").contains { line in
            let fields = line.split(whereSeparator: \.isWhitespace)
            return fields.count == 2 && fields[0] == "SleepDisabled" && fields[1] == "1"
        }
    }

    // MARK: Lid

    /// true while the built-in display's lid is closed.
    static func isLidClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? Bool) ?? false
    }

    // MARK: Helper (sudoers rule)

    /// Whether `sudo -n pmset -a disablesleep 1` is allowed without a password.
    static func isHelperInstalled() -> Bool {
        run("/usr/bin/sudo", ["-n", "-l", "/usr/bin/pmset", "-a", "disablesleep", "1"]) == 0
    }

    /// Whether Gijiroku's own rule file exists (another tool's rule may also allow pmset).
    static var ownsRule: Bool { FileManager.default.fileExists(atPath: sudoersPath) }

    /// Ask for an administrator password once and install the rule.
    static func installHelper() -> Result<Void, Error> {
        let user = NSUserName()
        guard user.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            return .failure(HelperError.unsupportedUserName)
        }
        let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
        let script = """
        set -e
        tmp=$(mktemp)
        printf '%s\\n' '\(rule)' > "$tmp"
        /usr/sbin/visudo -cf "$tmp"
        /usr/bin/install -m 0440 -o root -g wheel "$tmp" \(sudoersPath)
        rm -f "$tmp"
        """
        return runAsAdmin(script)
    }

    static func uninstallHelper() -> Result<Void, Error> {
        runAsAdmin("/usr/bin/pmset -a disablesleep 0; rm -f \(sudoersPath)")
    }

    enum HelperError: LocalizedError {
        case unsupportedUserName
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedUserName: L("このユーザー名では設定できません。")
            case .failed(let message): message
            }
        }
    }

    private static func runAsAdmin(_ shell: String) -> Result<Void, Error> {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            return .failure(HelperError.failed(error[NSAppleScript.errorMessage] as? String ?? "\(error)"))
        }
        return .success(())
    }

    @discardableResult
    private static func runPMSet(disable: Bool) -> Bool {
        run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", disable ? "1" : "0"]) == 0
    }

    /// Runs a short command and waits for it. Waits on a semaphore rather than with
    /// `waitUntilExit()`, which spins the run loop and lets other work (SwiftUI updates,
    /// timers) run in the middle of the caller.
    private static func run(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return -1 }
        done.wait()
        return p.terminationStatus
    }
}
