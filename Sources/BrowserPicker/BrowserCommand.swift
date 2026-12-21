import AppKit

@MainActor
protocol BrowserCommandRunning {
    func run(executable: URL, arguments: [String], appURL: URL, completion: @escaping @MainActor (Error?) -> Void)
}

@MainActor
struct SystemBrowserCommand: BrowserCommandRunning {
    // Injectable only for headless tests; production observes the exact child PID
    // and bundle path without sending Apple events or asking for Automation access.
    var isApplicationReady: @MainActor (Int32, URL) -> Bool = { pid, appURL in
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return !app.isTerminated && app.isFinishedLaunching && app.bundleURL?.resolvingSymlinksInPath() == appURL.resolvingSymlinksInPath()
    }
    var timeout: Duration = .seconds(30)

    func run(executable: URL, arguments: [String], appURL: URL, completion: @escaping @MainActor (Error?) -> Void) {
        BrowserCommandHandoff(executable: executable, arguments: arguments, appURL: appURL, isApplicationReady: isApplicationReady, timeout: timeout, completion: completion).start()
    }
}

@MainActor
private final class BrowserCommandHandoff {
    private let process = Process()
    private let appURL: URL
    private let isApplicationReady: @MainActor (Int32, URL) -> Bool
    private let timeout: Duration
    private var completion: (@MainActor (Error?) -> Void)?
    private var readiness: Task<Void, Never>?

    init(executable: URL, arguments: [String], appURL: URL, isApplicationReady: @escaping @MainActor (Int32, URL) -> Bool, timeout: Duration, completion: @escaping @MainActor (Error?) -> Void) {
        process.executableURL = executable; process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        self.appURL = appURL; self.isApplicationReady = isApplicationReady
        self.timeout = timeout; self.completion = completion
    }

    func start() {
        process.terminationHandler = { @Sendable [weak self] process in
            let status = process.terminationStatus
            Task { @MainActor [weak self] in self?.finished(status: status) }
        }
        do { try process.run() }
        catch { finish(error); return }
        readiness = Task { @MainActor in
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: timeout)
            while completion != nil {
                if !process.isRunning { finished(status: process.terminationStatus); return }
                // Chrome may quit between the running-app check and spawn. In that
                // case our child becomes the browser: finish when it is ready,
                // rather than waiting for the user to quit their new browser.
                if isApplicationReady(process.processIdentifier, appURL) { finish(nil); return }
                if clock.now >= deadline {
                    finish(NSError(domain: "BrowserPicker", code: 2, userInfo: [NSLocalizedDescriptionKey: "The browser did not accept the link in time. Try again or choose another browser."]))
                    return
                }
                do { try await Task.sleep(for: .milliseconds(20)) }
                catch { return }
            }
        }
    }

    private func finished(status: Int32) {
        finish(status == 0 ? nil : NSError(domain: "BrowserPicker", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Could not open the link in this browser. Try again or choose another browser."]))
    }

    private func finish(_ error: Error?) {
        guard let callback = completion else { return }
        completion = nil; readiness?.cancel(); readiness = nil
        // Never terminate the child: after a concurrent browser quit it may be
        // the user's long-lived browser, not a short-lived forwarding process.
        callback(error)
    }
}
