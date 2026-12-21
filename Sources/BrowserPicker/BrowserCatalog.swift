import AppKit
import PickerCore

@MainActor
enum BrowserCatalog {
    static func application(at url: URL) -> Bundle? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !id.isEmpty,
              id.caseInsensitiveCompare(Bundle.main.bundleIdentifier ?? "") != .orderedSame,
              bundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String != "BrowserPicker",
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return bundle
    }
    static func discover(customPaths: [String] = []) -> [Destination] {
        let workspace = NSWorkspace.shared
        let registered = ["http", "https"].flatMap { workspace.urlsForApplications(toOpen: URL(string: $0 + "://example.com")!) }
        var applications: [String: Bundle] = [:]
        for url in registered {
            guard let bundle = application(at: url), let id = bundle.bundleIdentifier,
                  BrowserSupport.isBrowser(info: bundle.infoDictionary ?? [:], registeredForWebURLs: true) else { continue }
            if applications[id] == nil { applications[id] = bundle }
            // Choose macOS's preferred copy consistently when multiple versions exist.
            if let preferred = workspace.urlForApplication(withBundleIdentifier: id), let primary = application(at: preferred),
               BrowserSupport.isBrowser(info: primary.infoDictionary ?? [:], registeredForWebURLs: true) { applications[id] = primary }
        }
        for path in customPaths where path.hasPrefix("/") {
            if let bundle = application(at: URL(fileURLWithPath: path)), let id = bundle.bundleIdentifier { applications[id] = bundle }
        }
        let sorted = applications.values.sorted {
            let left = BrowserSupport.displayName(info: $0.infoDictionary ?? [:], fallback: $0.bundleURL.deletingPathExtension().lastPathComponent)
            let right = BrowserSupport.displayName(info: $1.infoDictionary ?? [:], fallback: $1.bundleURL.deletingPathExtension().lastPathComponent)
            let order = left.localizedStandardCompare(right)
            return order == .orderedSame ? ($0.bundleIdentifier ?? "") < ($1.bundleIdentifier ?? "") : order == .orderedAscending
        }
        var destinations: [Destination] = []
        for bundle in sorted {
            let id = bundle.bundleIdentifier!
            let app = bundle.bundleURL
            let info = bundle.infoDictionary ?? [:]
            let name = BrowserSupport.displayName(info: info, fallback: app.deletingPathExtension().lastPathComponent)
            let dataSubdirectory = BrowserSupport.chromiumDataSubdirectory(info: info, bundleID: id)
            destinations.append(Destination(id: id, name: name, bundleID: id, appPath: app.path, supportsPrivate: dataSubdirectory != nil))
            if let dataSubdirectory {
                let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support").appendingPathComponent(dataSubdirectory)
                if let data = try? Data(contentsOf: root.appendingPathComponent("Local State")) {
                    for profile in ChromeProfiles.read(data) where directoryExists(root.appendingPathComponent(profile.directory)) {
                        destinations.append(Destination(id: id + ":" + profile.directory, name: name + " · " + profile.name, bundleID: id, appPath: app.path, profile: profile.directory, supportsPrivate: true))
                    }
                }
            }
        }
        return destinations
    }
    static func directoryExists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

// AppKit's older SDK declarations do not mark these callbacks Sendable even
// though Launch Services invokes them on a background queue. Keep that boundary
// explicit so Swift cannot infer MainActor isolation before the callback hops.
typealias BrowserOpenCompletion = @Sendable (NSRunningApplication?, Error?) -> Void

@MainActor
protocol BrowserWorkspaceOpening {
    func isRunningApplication(at appURL: URL, bundleID: String) -> Bool
    func open(_ urls: [URL], withApplicationAt appURL: URL, configuration: NSWorkspace.OpenConfiguration, completionHandler: @escaping BrowserOpenCompletion)
    func openApplication(at appURL: URL, configuration: NSWorkspace.OpenConfiguration, completionHandler: @escaping BrowserOpenCompletion)
}

@MainActor
private struct SystemBrowserWorkspace: BrowserWorkspaceOpening {
    func isRunningApplication(at appURL: URL, bundleID: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath() == appURL.resolvingSymlinksInPath()
        }
    }
    func open(_ urls: [URL], withApplicationAt appURL: URL, configuration: NSWorkspace.OpenConfiguration, completionHandler: @escaping BrowserOpenCompletion) {
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration, completionHandler: completionHandler)
    }
    func openApplication(at appURL: URL, configuration: NSWorkspace.OpenConfiguration, completionHandler: @escaping BrowserOpenCompletion) {
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration, completionHandler: completionHandler)
    }
}

@MainActor
final class BrowserLauncher {
    private let workspace: any BrowserWorkspaceOpening
    private let command: any BrowserCommandRunning
    private let profileRoot: URL
    init(workspace: (any BrowserWorkspaceOpening)? = nil, command: (any BrowserCommandRunning)? = nil, profileRoot: URL? = nil) {
        self.workspace = workspace ?? SystemBrowserWorkspace()
        self.command = command ?? SystemBrowserCommand()
        self.profileRoot = profileRoot ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    }
    var simulated = false
    var onSimulatedOpen: ((URL, Destination, Bool, Bool) -> Void)?
    func open(_ url: URL, in destination: Destination, privateWindow: Bool, background: Bool, completion: @escaping @MainActor (Error?) -> Void) {
        if simulated { onSimulatedOpen?(url, destination, privateWindow, background); completion(nil); return }
        let appURL = URL(fileURLWithPath: destination.appPath)
        guard let bundle = BrowserCatalog.application(at: appURL), bundle.bundleIdentifier == destination.bundleID else {
            completion(NSError(domain: "BrowserPicker", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(destination.name) is no longer installed. Choose another browser."]))
            return
        }
        if privateWindow && !destination.supportsPrivate { completion(PickerError.invalidRule("This browser does not support private-window routing.")); return }
        if destination.profile != nil || privateWindow {
            do {
                guard let subdirectory = BrowserSupport.chromiumDataSubdirectory(info: bundle.infoDictionary ?? [:], bundleID: destination.bundleID) else {
                    throw PickerError.invalidRule("Profile and private-window routing are unavailable for this browser.")
                }
                if let profile = destination.profile {
                    let root = profileRoot.appendingPathComponent(subdirectory)
                    guard ChromeProfiles.validDirectory(profile), BrowserCatalog.directoryExists(root.appendingPathComponent(profile)) else { throw PickerError.invalidProfile }
                }
                let args = try ChromeProfiles.arguments(url: url, profile: destination.profile, privateWindow: privateWindow)
                if !background, workspace.isRunningApplication(at: appURL, bundleID: destination.bundleID), let executable = bundle.executableURL {
                    // Chromium forwards command-line requests to its existing process.
                    // Avoid `open -n` and its extra Launch Services/Dock launch cycle.
                    command.run(executable: executable, arguments: args, appURL: appURL, completion: completion)
                } else {
                    // Let macOS manage cold launches and background activation. A new
                    // instance is necessary for arguments to reach a running browser.
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.arguments = args
                    configuration.activates = !background
                    configuration.createsNewApplicationInstance = true
                    configuration.allowsRunningApplicationSubstitution = false
                    workspace.openApplication(at: appURL, configuration: configuration) { @Sendable _, error in
                        Task { @MainActor in completion(error) }
                    }
                }
            } catch { completion(error) }
        } else {
            let configuration = NSWorkspace.OpenConfiguration(); configuration.activates = !background
            configuration.allowsRunningApplicationSubstitution = false
            if url.isFileURL {
                // Opening a document makes Launch Services check that it exists.
                // Deliver its address as a URL event so the browser handles the file.
                let event = NSAppleEventDescriptor(eventClass: AEEventClass(kInternetEventClass), eventID: AEEventID(kAEGetURL), targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
                event.setParam(NSAppleEventDescriptor(string: url.absoluteString), forKeyword: AEKeyword(keyDirectObject))
                configuration.appleEvent = event
                workspace.openApplication(at: appURL, configuration: configuration) { @Sendable _, error in
                    Task { @MainActor in completion(error) }
                }
                return
            }
            workspace.open([url], withApplicationAt: appURL, configuration: configuration) { @Sendable _, error in
                Task { @MainActor in completion(error) }
            }
        }
    }
}
