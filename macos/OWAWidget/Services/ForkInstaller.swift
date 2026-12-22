import AppKit
import Darwin
import Security
import UniformTypeIdentifiers

enum ForkInstaller {
    static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationReason == .exit, p.terminationStatus == 0 else { throw UpdateFailure.identity }
    }

    static func validate(_ app: URL, version: String, pin: String, installed: URL) throws {
        try validateContents(app, version: version, pin: pin, channel: .automatic)
        try validatePublisher(app, installed: installed)
    }

    static func validateContents(_ app: URL, version: String, pin: String, channel: ForkRelease.Channel) throws {
        guard try app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == ForkRelease.appID,
              info["CFBundleExecutable"] as? String == "OWAWidget",
              info["CFBundleShortVersionString"] as? String == version,
              info[channel == .finder ? "OWAFinderUpdatePublicKey" : "OWAUpdatePublicKey"] as? String == pin,
              channel != .finder || (info["OWAUpdatePublicKey"] as? String ?? "").isEmpty,
              let min = info["LSMinimumSystemVersion"] as? String,
              UpdateVersionComparison.compare(min, ProcessInfo.processInfo.operatingSystemVersion.numeric) != .orderedDescending
        else { throw UpdateFailure.package }
        try run("/usr/bin/lipo", [app.appendingPathComponent("Contents/MacOS/OWAWidget").path, "-verify_arch", "arm64", "x86_64"])
    }

    private static func validatePublisher(_ app: URL, installed: URL) throws {
        var old: SecStaticCode?
        var new: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags()
        guard SecStaticCodeCreateWithPath(installed as CFURL, flags, &old) == errSecSuccess, let old,
              SecCodeCopyDesignatedRequirement(old, flags, &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, flags, &new) == errSecSuccess, let new,
              SecStaticCodeCheckValidity(new, flags, requirement) == errSecSuccess else { throw UpdateFailure.identity }
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "--all-architectures", app.path])
        try run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path])
    }

    // Ask Launch Services about the current bundle before changing anything.
    // File existence, execute permission and isApplication alone also pass in a
    // session where the Launch Services database is inaccessible.
    static func checkLaunchServices(_ app: URL) throws {
        let fresh = URL(fileURLWithPath: app.path, isDirectory: true)
        guard let type = try? fresh.resourceValues(forKeys: [.contentTypeKey]).contentType,
              type.conforms(to: .applicationBundle) else { throw UpdateFailure.launchServices }
    }

    @MainActor
    static func relaunch(_ url: URL, identifier: String) async throws {
        // Read a fresh URL after RENAME_SWAP. No direct executable fallback.
        let target = URL(fileURLWithPath: url.path, isDirectory: true).resolvingSymlinksInPath()
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        let running = try await NSWorkspace.shared.openApplication(at: target, configuration: config)
        guard running.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              running.bundleIdentifier == identifier,
              running.bundleURL?.resolvingSymlinksInPath().path == target.path else {
            throw UpdateFailure.relaunch
        }
        try? await Task.sleep(for: .seconds(1))
        guard !running.isTerminated else { throw UpdateFailure.relaunch }
    }

    @MainActor
    static func replaceAndRelaunch(live: URL, staged: URL, identifier: String) async throws {
        try checkLaunchServices(live)
        try await commit(live: live, staged: staged) { url in
            do {
                try await relaunch(url, identifier: identifier)
            } catch {
                #if DEBUG
                if Bundle.main.bundleIdentifier == ForkRelease.appID {
                    let failure = error as NSError
                    let cause = failure.userInfo[NSUnderlyingErrorKey] as? NSError ?? failure
                    DiagnosticLog.event("Update relaunch failed domain=\(cause.domain) code=\(cause.code)")
                }
                #endif
                throw UpdateFailure.relaunch
            }
        }
    }

    // Always swap on the same volume. Never delete or partially overwrite the live bundle.
    static func swap(_ a: URL, _ b: URL) throws {
        guard renameatx_np(AT_FDCWD, a.path, AT_FDCWD, b.path, UInt32(RENAME_SWAP)) == 0
        else { throw UpdateFailure.installation }
    }

    @MainActor
    static func commit(live: URL, staged: URL, launch: (URL) async throws -> Void) async throws {
        try swap(live, staged)
        do {
            try await launch(live)
        } catch {
            do { try swap(live, staged) } catch { throw UpdateFailure.rollback }
            if case UpdateFailure.relaunch = error { throw UpdateFailure.relaunch }
            throw UpdateFailure.installation
        }
    }

    static func prepare(_ candidate: ForkRelease, pin: String, installed: URL, folder: URL) async throws -> URL {
        guard candidate.channel == .automatic else { throw UpdateFailure.package }
        let signature = try await ReleaseDownload.fetch(candidate.signature)
        try candidate.authenticate(signature, pin: pin)
        let bytes = try await ReleaseDownload.fetch(candidate.archive)
        try candidate.archive.verify(bytes)
        let zip = folder.appendingPathComponent(candidate.archive.name)
        try bytes.write(to: zip, options: .withoutOverwriting)
        let app = folder.appendingPathComponent("OWAWidget.app", isDirectory: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        // Mark Internet provenance before assessment and Launch Services.
        let quarantine = "0083;" + String(Int(Date().timeIntervalSince1970), radix: 16) + ";OWAWidget;" + UUID().uuidString
        try run("/usr/bin/xattr", ["-w", "com.apple.quarantine", quarantine, app.path])
        try validate(app, version: candidate.version, pin: pin, installed: installed)
        return app
    }

    @MainActor
    static func install(_ release: ForkRelease, pin: String, current: String, installed: URL) async throws {
        guard release.channel == .automatic else { throw UpdateFailure.package }
        try checkLaunchServices(installed)
        let fm = FileManager.default
        let folder = installed.deletingLastPathComponent().appendingPathComponent(".owa-update-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var cleanup = true
        defer { if cleanup { try? fm.removeItem(at: folder) } }
        let staged = try await prepare(release, pin: pin, installed: installed, folder: folder)
        guard try await ReleaseDownload.latest(current: current) == release,
              let info = NSDictionary(contentsOf: installed.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleShortVersionString"] as? String == current,
              info["CFBundleIdentifier"] as? String == ForkRelease.appID
        else { throw UpdateFailure.package }
        try Task.checkCancellation()
        do {
            try await replaceAndRelaunch(live: installed, staged: staged, identifier: ForkRelease.appID)
        } catch UpdateFailure.rollback {
            cleanup = false
            throw UpdateFailure.rollback
        }
    }
}

private extension OperatingSystemVersion {
    var numeric: String { "\(majorVersion).\(minorVersion).\(patchVersion)" }
}
