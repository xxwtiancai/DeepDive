// Freefall 75d63e7 SecureFieldMask.swift, CapturePlan.swift and ProcessIdentity+Darwin.swift.
import AppKit
import ApplicationServices
import Darwin

public struct ProcessIdentity: Hashable, Sendable {
    public var pid: Int32
    public var startSec: Int
    public var startUsec: Int
    public init(pid: Int32, startSec: Int, startUsec: Int) {
        self.pid = pid
        self.startSec = startSec
        self.startUsec = startUsec
    }

    /// Frames may be emitted only while the bound process is the one running
    /// under that pid. `current` is nil once the pid has exited.
    public static func stillBound(_ bound: ProcessIdentity, current: ProcessIdentity?) -> Bool {
        current == bound
    }
}

extension ProcessIdentity {
    /// The running process under `pid` (pid + kernel start time), or nil if
    /// no process has that pid.
    public static func of(_ pid: pid_t) -> ProcessIdentity? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let t = info.kp_proc.p_starttime
        return ProcessIdentity(pid: pid, startSec: Int(t.tv_sec), startUsec: Int(t.tv_usec))
    }
}

public enum ManualAccessibility {
    static let messagingTimeout: Float = 0.08
    public enum AXRead<T> {
        case value(T)
        case absent
        case failed(AXError)

        init(_ err: AXError, _ value: T?) {
            switch err {
            case .success: self = value.map { .value($0) } ?? .failed(.failure)
            case .noValue, .attributeUnsupported: self = .absent
            default: self = .failed(err)
            }
        }
    }
    private static let manualLock = NSLock()
    nonisolated(unsafe) private static var manual = ManualLedger()
    /// Writes the flipped list in order, off the probe's lock.
    private static let saveQueue = DispatchQueue(label: "freefall.manual-accessibility-save")
    /// Where the flipped list is kept, so a crash or a forced quit cannot
    /// leave apps changed: set back at the next launch. Set by the app; nil
    /// (tests, tools) keeps the list in memory only.
    nonisolated(unsafe) public static var manualStateFile: URL?

    /// What became of asking one process for the flag.
    enum FlagOutcome: Equatable {
        case flipped  // it was off and this app turned it on: ours to set back
        case alreadyOn  // another assistive app, or the user: not ours to turn off
        case failed  // the set failed: asked again later
    }

    /// Which processes (by process instance, not pid: a process that reuses a
    /// pid is asked again) were asked, skipped, refused the flag, or had it
    /// turned on by this app. Kept apart from AX so its rules are tested.
    struct ManualLedger {
        var asked = Set<ProcessIdentity>()
        /// Checked and not listed (not Electron, not a known Chromium browser).
        var skipped = Set<ProcessIdentity>()
        var failedAt: [ProcessIdentity: Double] = [:]
        /// Turned on by this app: set back when capture stops and when the app quits.
        var flipped: [ProcessIdentity] = []
        /// A process whose set failed is asked again after this many seconds.
        static let retryAfter = 2.0

        func due(_ id: ProcessIdentity, now: Double) -> Bool {
            guard !asked.contains(id) else { return false }
            return failedAt[id].map { now - $0 >= Self.retryAfter } ?? true
        }

        /// Record an answer. True when the flipped list changed.
        mutating func record(_ id: ProcessIdentity, _ outcome: FlagOutcome, now: Double) -> Bool {
            switch outcome {
            case .flipped, .alreadyOn:
                asked.insert(id)
                failedAt[id] = nil
                guard outcome == .flipped else { return false }
                flipped.append(id)
                return true
            case .failed:
                failedAt[id] = now
                return false
            }
        }
    }

    /// Chromium browsers by bundle id: like Electron apps, they build the
    /// accessibility tree of their web content only when asked.
    static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary",
        "com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly",
        "company.thebrowser.Browser",  // Arc
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera", "com.operasoftware.OperaGX",
    ]

    /// Is this app asked for AXManualAccessibility: a Chromium browser, or an
    /// app built on Electron.
    static func wantsManualAccessibility(bundleID: String?, electron: Bool) -> Bool {
        electron || bundleID.map(chromiumBrowsers.contains) ?? false
    }

    /// Turn the flag on unless it already is.
    static func turnOn<E>(_ app: E, read: (E) -> AXRead<Bool>, set: (E) -> Bool) -> FlagOutcome {
        if case .value(true) = read(app) { return .alreadyOn }
        return set(app) ? .flipped : .failed
    }

    /// Electron apps and Chromium browsers build their accessibility tree only
    /// when asked, through AXManualAccessibility. That costs the app some
    /// memory and CPU while on, so the value is read first, set only when off,
    /// and set back afterwards (`restoreManualAccessibility`). Once per
    /// process, or again after `ManualLedger.retryAfter` when the set failed.
    /// (AXEnhancedUserInterface is never set: it changes window behaviour.)
    /// `force`: whatever the app (its focused page showed no content).
    public static func enableManualAccessibility(pid: pid_t, force: Bool = false) {
        manualLock.lock()
        defer { manualLock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        guard let id = ProcessIdentity.of(pid), manual.due(id, now: now) else { return }
        if !force {
            guard !manual.skipped.contains(id) else { return }
            let running = NSRunningApplication(processIdentifier: pid)
            let framework = running?.bundleURL?.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
            guard wantsManualAccessibility(bundleID: running?.bundleIdentifier,
                                           electron: framework.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
            else {
                manual.skipped.insert(id)
                return
            }
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        var focus: CFTypeRef?
        _ = AXNode(app).role
        AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focus)
        let outcome = turnOn(app, read: { el in
            var current: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(el, manualAccessibility, &current)
            return AXRead(err, current as? Bool)
        }, set: { AXUIElementSetAttributeValue($0, manualAccessibility, kCFBooleanTrue) == .success })
        if manual.record(id, outcome, now: now), let file = manualStateFile {
            let list = manual.flipped
            saveQueue.async { saveFlipped(list, to: file) }  // enqueued in order; written off the lock
        }
    }

    /// Turn AXManualAccessibility back off in every process this app turned
    /// it on for, and forget them. Called when the session closes and when
    /// the app quits, never on a capture restart inside a session (a restart
    /// would race the next capture's check). Synchronous and under the lock,
    /// so no check interleaves. A process that restarted under the same pid
    /// is left alone. After a crash or SIGKILL of Freefall the saved list is
    /// set back at the next launch (`restoreAfterCrash`).
    public static func restoreManualAccessibility() {
        manualLock.lock()
        for id in manual.flipped where ProcessIdentity.stillBound(id, current: ProcessIdentity.of(id.pid)) {
            let app = AXUIElementCreateApplication(id.pid)
            AXUIElementSetMessagingTimeout(app, messagingTimeout)
            AXUIElementSetAttributeValue(app, manualAccessibility, kCFBooleanFalse)
        }
        manual = ManualLedger()
        manualLock.unlock()
        // After any write still queued, and before returning: the app may be quitting.
        if let file = manualStateFile { saveQueue.sync { saveFlipped([], to: file) } }
    }

    /// The most rows the file keeps (the newest): enough for every app a
    /// session touches, small enough to read at launch.
    static let maxSavedRows = 64

    /// The flipped list on disk: [pid, start seconds, start microseconds]
    /// rows, the newest `maxSavedRows`; no file when empty.
    static func saveFlipped(_ ids: [ProcessIdentity], to file: URL) {
        guard !ids.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        let rows = ids.suffix(maxSavedRows).map { [Int($0.pid), $0.startSec, $0.startUsec] }
        if let data = try? JSONEncoder().encode(rows) { try? data.write(to: file, options: .atomic) }
    }

    static func loadFlipped(from file: URL) -> [ProcessIdentity] {
        guard let data = try? Data(contentsOf: file), let rows = try? JSONDecoder().decode([[Int]].self, from: data) else { return [] }
        return rows.compactMap { r in
            r.count == 3 ? ProcessIdentity(pid: Int32(truncatingIfNeeded: r[0]), startSec: r[1], startUsec: r[2]) : nil
        }
    }

    /// At launch, before any capture: a previous run that crashed or was
    /// killed left these processes with AXManualAccessibility on. Each one
    /// still running as the same process instance is set back; the list is
    /// then forgotten.
    public static func restoreAfterCrash() {
        guard let file = manualStateFile else { return }
        restoreAfterCrash(file: file, current: { ProcessIdentity.of($0) }, setOff: { pid in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, messagingTimeout)
            AXUIElementSetAttributeValue(app, manualAccessibility, kCFBooleanFalse)
        })
    }

    static func restoreAfterCrash(file: URL, current: (pid_t) -> ProcessIdentity?, setOff: (pid_t) -> Void) {
        for id in loadFlipped(from: file) where ProcessIdentity.stillBound(id, current: current(id.pid)) {
            setOff(id.pid)
        }
        try? FileManager.default.removeItem(at: file)
    }

    static let manualAccessibility = "AXManualAccessibility" as CFString
}
