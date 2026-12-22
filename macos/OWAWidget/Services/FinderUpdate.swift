import Foundation
import Darwin

// The personal channel only exports a quarantined ZIP. It never replaces or opens an application.
enum FinderUpdate {
    typealias Fetch = @Sendable (ForkRelease.Asset) async throws -> Data
    typealias Latest = @Sendable (String) async throws -> ForkRelease?

    static func save(_ release: ForkRelease, pin: String, current: String, downloads: URL,
                     fetch: Fetch = { try await ReleaseDownload.fetch($0) },
                     latest: Latest = { try await ReleaseDownload.latest(current: $0, channel: .finder) }) async throws -> URL {
        guard release.channel == .finder, ForkRelease.stable(current),
              UpdateVersionComparison.compare(release.version, current) == .orderedDescending
        else { throw UpdateFailure.package }
        try release.authenticate(try await fetch(release.signature), pin: pin)
        let bytes = try await fetch(release.archive)
        try release.archive.verify(bytes)
        try Task.checkCancellation()

        let fm = FileManager.default
        let staging = downloads.appendingPathComponent(".owa-" + UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { throw UpdateFailure.finderSave }
        defer { try? fm.removeItem(at: staging) }
        let zip = staging.appendingPathComponent(release.archive.name)
        do {
            try bytes.write(to: zip, options: .withoutOverwriting)
            let quarantine = "0083;" + String(Int(Date().timeIntervalSince1970), radix: 16) + ";OWAWidget;" + UUID().uuidString
            try ForkInstaller.run("/usr/bin/xattr", ["-w", "com.apple.quarantine", quarantine, zip.path])
        } catch { throw UpdateFailure.finderSave }

        // Inspect only after authenticating the exact tag, filename and ZIP bytes.
        let check = staging.appendingPathComponent("check", isDirectory: true)
        try ForkInstaller.run("/usr/bin/ditto", ["-x", "-k", zip.path, check.path])
        let app = check.appendingPathComponent("OWAWidget.app", isDirectory: true)
        let entries = try fm.contentsOfDirectory(atPath: check.path).filter { $0 != "__MACOSX" }
        guard entries == ["OWAWidget.app"] else { throw UpdateFailure.package }
        try ForkInstaller.validateContents(app, version: release.version, pin: pin, channel: .finder)
        try ForkInstaller.run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "--all-architectures", app.path])
        guard try await latest(current) == release else { throw UpdateFailure.package }
        try Task.checkCancellation()
        try release.archive.verify(Data(contentsOf: zip))
        try ForkInstaller.run("/usr/bin/xattr", ["-p", "com.apple.quarantine", zip.path])
        let destination = downloads.appendingPathComponent(release.archive.name)
        // Never overwrite an existing file or follow a destination symlink.
        if renameatx_np(AT_FDCWD, zip.path, AT_FDCWD, destination.path, UInt32(RENAME_EXCL)) == 0 {
            return destination
        }
        guard errno == EEXIST else { throw UpdateFailure.finderSave }
        let other = downloads.appendingPathComponent("OWAWidget-v" + release.version + "-" + UUID().uuidString + ".zip")
        guard renameatx_np(AT_FDCWD, zip.path, AT_FDCWD, other.path, UInt32(RENAME_EXCL)) == 0 else {
            throw UpdateFailure.finderSave
        }
        return other
    }
}
