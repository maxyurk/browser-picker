// Headless regression checks: no NSApplication, browser launch, or desktop UI.
import AppKit
import PickerCore

@MainActor
private final class BackgroundWorkspace: BrowserWorkspaceOpening {
    var running = false
    var error: NSError?
    var requestCount = 0
    var lastURLs: [URL] = []
    var lastFileAddress: String?
    var activates = true
    var allowsSubstitution = true
    var arguments: [String] = []
    var createsInstance = false
    func isRunningApplication(at appURL: URL, bundleID: String) -> Bool { running }
    func open(_ urls: [URL], withApplicationAt appURL: URL, configuration: NSWorkspace.OpenConfiguration, completionHandler: @escaping BrowserOpenCompletion) {
        lastURLs = urls; lastFileAddress = nil
        finish(configuration, completionHandler)
    }
    func openApplication(at appURL: URL, configuration: NSWorkspace.OpenConfiguration, completionHandler: @escaping BrowserOpenCompletion) {
        lastURLs = []
        lastFileAddress = configuration.appleEvent?.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue
        finish(configuration, completionHandler)
    }
    private func finish(_ configuration: NSWorkspace.OpenConfiguration, _ completion: @escaping BrowserOpenCompletion) {
        requestCount += 1; activates = configuration.activates
        allowsSubstitution = configuration.allowsRunningApplicationSubstitution
        arguments = configuration.arguments; createsInstance = configuration.createsNewApplicationInstance
        let failure = error
        DispatchQueue.global(qos: .userInitiated).async {
            dispatchPrecondition(condition: .notOnQueue(.main))
            completion(nil, failure)
        }
    }
}

@MainActor
private final class BackgroundCommand: BrowserCommandRunning {
    var error: NSError?
    var requestCount = 0
    var executable: URL?
    var arguments: [String] = []
    func run(executable: URL, arguments: [String], appURL: URL, completion: @escaping @MainActor (Error?) -> Void) {
        requestCount += 1; self.executable = executable; self.arguments = arguments
        let failure = error
        DispatchQueue.global(qos: .userInitiated).async {
            Task { @MainActor in completion(failure) }
        }
    }
}

@main
@MainActor
enum BrowserLauncherChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-picker-callback-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Fixture.app")
        let executable = bundle.appendingPathComponent("Contents/MacOS/Fixture")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let plist: [String: Any] = ["CFBundleIdentifier": "test.browser-picker.callback", "CFBundleExecutable": "Fixture", "CFBundlePackageType": "APPL", "CrProductDirName": "FixtureChromium"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let destination = Destination(id: "fixture", name: "Fixture", bundleID: "test.browser-picker.callback", appPath: bundle.path)
        let workspace = BackgroundWorkspace()
        let command = BackgroundCommand()
        let profileRoot = root.appendingPathComponent("Application Support")
        let profileDirectory = profileRoot.appendingPathComponent("FixtureChromium/Profile 2")
        try FileManager.default.createDirectory(at: profileDirectory, withIntermediateDirectories: true)
        let launcher = BrowserLauncher(workspace: workspace, command: command, profileRoot: profileRoot)
        var checks = 0
        func check(_ value: Bool, _ message: String) {
            checks += 1
            guard value else { fatalError(message) }
        }
        func launch(_ url: URL, in target: Destination? = nil, privateWindow: Bool = false, background: Bool = false) async -> Error? {
            await withCheckedContinuation { continuation in
                launcher.open(url, in: target ?? destination, privateWindow: privateWindow, background: background) { error in
                    MainActor.preconditionIsolated()
                    continuation.resume(returning: error)
                }
            }
        }
        let repository = SettingsRepository(url: root.appendingPathComponent("settings.json"))
        let targets = [URL(string: "https://example.com/remember")!, URL(fileURLWithPath: "/tmp/report #日本語 %.html")]
        for target in targets {
            workspace.error = nil
            var configuration = Configuration()
            let result = await launch(target)
            check(result == nil, "Background success must reach the main actor without crashing")
            try configuration.remember(url: target, destinationID: destination.id)
            try repository.save(configuration)
            let saved = try repository.load().configuration
            let next = target.isFileURL ? URL(fileURLWithPath: "/another/folder/new.pdf") : URL(string: "https://example.com/again")!
            check(try Router.route(LinkRequest(url: next), configuration: saved, destinations: [destination]) == .open(next, destination, privateWindow: false), "Remembered choice must survive the asynchronous callback and reload")
            check(target.isFileURL ? workspace.lastFileAddress == target.absoluteString : workspace.lastURLs == [target], "The exact link or file address must reach the opener")
            check(!workspace.allowsSubstitution, "Opening must not substitute a different browser copy")
            workspace.error = NSError(domain: "BrowserLauncherChecks", code: 42, userInfo: [NSLocalizedDescriptionKey: "Expected failure"])
            let before = try Data(contentsOf: repository.url)
            let failure = await launch(target, background: true) as NSError?
            check(failure?.domain == "BrowserLauncherChecks" && failure?.code == 42, "Background errors must reach the main actor unchanged")
            check(!workspace.activates, "Background opening must remain in the background")
            check(try Data(contentsOf: repository.url) == before, "Failed opening must leave saved settings unchanged")
        }
        workspace.error = nil
        for index in 0..<100 {
            check(await launch(URL(string: "https://example.com/burst/\(index)")!) == nil, "Repeated background callbacks must remain safe")
        }
        check(workspace.requestCount == 104, "Each launch must call the workspace exactly once")
        let profiled = Destination(id: "fixture:Profile 2", name: "Fixture profile", bundleID: destination.bundleID, appPath: bundle.path, profile: "Profile 2", supportsPrivate: true)
        let chromium = Destination(id: "fixture", name: "Fixture", bundleID: destination.bundleID, appPath: bundle.path, supportsPrivate: true)
        let web = URL(string: "https://example.com/a?quote=%22&literal=$(touch%20never);#日本語")!
        let file = URL(fileURLWithPath: "/missing/a #日本語 % $(never).html")
        for target in [profiled, chromium] {
            for url in [web, file] {
                for privateMode in [false, true] where target.profile != nil || privateMode {
                    workspace.running = true
                    let oldWorkspaceCount = workspace.requestCount
                    let oldCommandCount = command.requestCount
                    check(await launch(url, in: target, privateWindow: privateMode) == nil, "Warm Chromium handoff must succeed")
                    check(command.requestCount == oldCommandCount + 1 && workspace.requestCount == oldWorkspaceCount, "Warm profile/private launches must bypass Launch Services")
                    check(command.executable == executable, "The exact selected app executable must be used")
                    check(command.arguments == (try ChromeProfiles.arguments(url: url, profile: target.profile, privateWindow: privateMode)), "Profile, privacy, and exact URL must remain separate arguments")
                    command.error = NSError(domain: "ExpectedCommandFailure", code: 7)
                    check((await launch(url, in: target, privateWindow: privateMode) as NSError?)?.domain == "ExpectedCommandFailure", "A failed fast handoff must reach the picker without a duplicate retry")
                    command.error = nil
                    for running in [false, true] {
                        workspace.running = running
                        let background = running
                        let beforeCommand = command.requestCount
                        let beforeWorkspace = workspace.requestCount
                        check(await launch(url, in: target, privateWindow: privateMode, background: background) == nil, "Cold and background launches must succeed through AppKit")
                        check(command.requestCount == beforeCommand && workspace.requestCount == beforeWorkspace + 1, "Cold/background launches must use only the native app API")
                        check(workspace.arguments == (try ChromeProfiles.arguments(url: url, profile: target.profile, privateWindow: privateMode)), "Native launches must preserve all arguments")
                        check(workspace.createsInstance && !workspace.allowsSubstitution && workspace.activates == !background, "Native launches must deliver flags to the exact app and preserve background activation")
                    }
                }
            }
        }
        workspace.running = true
        let commandsBeforePlain = command.requestCount
        check(await launch(web) == nil && command.requestCount == commandsBeforePlain, "A plain browser must keep its direct native URL handoff")
        let requestsBeforeInvalid = command.requestCount + workspace.requestCount
        let invalid = Destination(id: "fixture:invalid", name: "Invalid", bundleID: destination.bundleID, appPath: bundle.path, profile: "../Default", supportsPrivate: true)
        check(await launch(web, in: invalid) != nil, "Invalid profile directories must fail before execution")
        try FileManager.default.removeItem(at: profileDirectory)
        check(await launch(web, in: profiled) != nil, "Removed profiles must fail before execution")
        check(command.requestCount + workspace.requestCount == requestsBeforeInvalid, "Invalid profile attempts must never reach an opener")
        try FileManager.default.createDirectory(at: profileDirectory, withIntermediateDirectories: true)
        for _ in 0..<100 { check(await launch(web, in: profiled) == nil, "Repeated profile handoffs must remain safe") }

        // Exercise the real Process implementation using only tiny CLI fixtures.
        // Never execute the browser fixture bundle or an installed browser.
        let recorder = root.appendingPathComponent("record-arguments")
        try Data("#!/bin/sh\nprintf '%s\\0' \"$@\" > \"$0.bin\"\n".utf8).write(to: recorder)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: recorder.path)
        let system = SystemBrowserCommand(isApplicationReady: { _, _ in false }, timeout: .seconds(2))
        func run(_ runner: SystemBrowserCommand, executable: URL, arguments: [String]) async -> Error? {
            await withCheckedContinuation { continuation in
                runner.run(executable: executable, arguments: arguments, appURL: bundle) { error in
                    MainActor.preconditionIsolated(); continuation.resume(returning: error)
                }
            }
        }
        let exactArgs = try ChromeProfiles.arguments(url: web, profile: "Profile 2", privateWindow: true) + [file.absoluteString]
        check(await run(system, executable: recorder, arguments: exactArgs) == nil, "A successful real CLI handoff must complete")
        let actualArgs = try Data(contentsOf: URL(fileURLWithPath: recorder.path + ".bin"))
        check(actualArgs == Data((exactArgs.joined(separator: "\0") + "\0").utf8), "Unicode, spaces, shell metacharacters and URL encoding must survive byte for byte")
        let failure = await run(system, executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "exit 7"]) as NSError?
        check(failure?.domain == "BrowserPicker" && failure?.code == 7, "Real nonzero exit status must be reported")
        check(await run(system, executable: root.appendingPathComponent("missing"), arguments: []) != nil, "Spawn failure must complete with an error")
        check(await run(system, executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "kill -TERM $$"]) != nil, "Signal termination must be reported")

        for becomesBrowser in [false, true] {
            var childPID: Int32 = 0
            var callbacks = 0
            var result: Error?
            let runner = SystemBrowserCommand(isApplicationReady: { pid, _ in childPID = pid; return becomesBrowser }, timeout: .milliseconds(40))
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                runner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["0.3"], appURL: bundle) { error in
                    MainActor.preconditionIsolated(); callbacks += 1; result = error
                    if callbacks == 1 { continuation.resume() }
                }
            }
            check(becomesBrowser ? result == nil : result != nil, "Cold-launch races must finish on readiness; unresponsive handoffs must time out")
            check(childPID > 0 && kill(childPID, 0) == 0, "Neither readiness nor timeout may terminate the browser child")
            try await Task.sleep(for: .milliseconds(400))
            check(callbacks == 1, "Later process exit must never complete a handoff twice")
        }
        let start = ContinuousClock.now
        for _ in 0..<30 { check(await run(system, executable: URL(fileURLWithPath: "/usr/bin/true"), arguments: []) == nil, "Repeated real Process handoffs must complete safely") }
        print("Browser launcher checks: \(checks) passed; 30 CLI handoffs in \(start.duration(to: .now)); no browser or desktop UI opened.")
    }
}
