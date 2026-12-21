import AppKit
import CryptoKit
import Foundation
@testable import OWAWidget

@main
struct UpdateChecks {
    @MainActor static func main() async {
        do { try await run() }
        catch UpdateFailure.launchServices {
            let message = "BLOCKED Launch Services unavailable. Run scripts/build-relaunch-qa.sh in a GUI session.\n"
            FileHandle.standardError.write(Data(message.utf8))
            exit(77)
        } catch {
            FileHandle.standardError.write(Data("FAIL \(error as NSError)\n".utf8))
            exit(1)
        }
    }

    @MainActor static func run() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: home) }
        let live = home.appendingPathComponent("OWAWidget.app")
        let staged = home.appendingPathComponent("candidate.app")
        let settings = home.appendingPathComponent("profile")
        let old = Data("old".utf8)
        let new = Data("new".utf8)
        try Data("profile-sentinel".utf8).write(to: settings)
        for (dir, data) in [(live,old),(staged,new)] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            try data.write(to: dir.appendingPathComponent("version"))
        }
        func read(_ dir: URL) -> Data? { try? Data(contentsOf: dir.appendingPathComponent("version")) }
        func rejected(_ test: () throws -> Void) {
            do { try test(); fatalError("Expected rejection") } catch { }
        }
        do {
            try await ForkInstaller.commit(live: live, staged: staged) { url in
                precondition(read(url) == new)
                throw UpdateFailure.identity
            }
            fatalError("Failed launch must roll back")
        } catch UpdateFailure.installation {}
        precondition(read(live) == old && read(staged) == new)
        rejected { try ForkInstaller.swap(live, home.appendingPathComponent("missing")) }
        precondition(read(live) == old)
        try await ForkInstaller.commit(live: live, staged: staged) { url in
            precondition(read(url) == new)
        }
        precondition(read(live) == new && read(staged) == old)
        precondition((try? Data(contentsOf: settings)) == Data("profile-sentinel".utf8))
        precondition(KeychainService.namespace(for: ForkRelease.appID) == "com.owawidget.OWAWidget")
        print("PASS macOS filesystem swap, rollback, missing candidate, external profile and Keychain namespace")
        if CommandLine.arguments.count == 4 {
            let first = URL(fileURLWithPath: CommandLine.arguments[1])
            let second = URL(fileURLWithPath: CommandLine.arguments[2])
            let folder = first.deletingLastPathComponent()
            func verify(_ version: String) throws {
                let marker = folder.appendingPathComponent("started-" + version)
                guard try String(contentsOf: marker, encoding: .utf8) == version else { throw UpdateFailure.installation }
            }
            guard let id = Bundle(url: first)?.bundleIdentifier, id.hasPrefix("local.owa.upgrade-test."),
                  Bundle(url: second)?.bundleIdentifier == id else { throw UpdateFailure.package }
            if CommandLine.arguments[3] == "--native-probe" {
                _ = NSApplication.shared
                let before = try [first, second].map { try fm.attributesOfItem(atPath: $0.path)[.systemFileNumber] as? NSNumber }
                do {
                    try ForkInstaller.checkLaunchServices(first)
                } catch UpdateFailure.launchServices {
                    // Exercise the production guard with two valid, signed local bundles.
                    do {
                        try await ForkInstaller.replaceAndRelaunch(live: first, staged: second, identifier: id)
                        throw UpdateFailure.installation
                    } catch UpdateFailure.launchServices {
                        let after = try [first, second].map { try fm.attributesOfItem(atPath: $0.path)[.systemFileNumber] as? NSNumber }
                        precondition(before == after && !before.contains(nil))
                        precondition(!fm.fileExists(atPath: folder.appendingPathComponent("started-1.1.0").path))
                        print("PASS unavailable session rejected before swap, both bundles unchanged")
                        throw UpdateFailure.launchServices
                    }
                }
                try await ForkInstaller.relaunch(first, identifier: id)
                try verify("1.0.0")
                try await ForkInstaller.replaceAndRelaunch(live: first, staged: second, identifier: id)
            } else {
                // Local test executable only, no downloaded code and no production fallback.
                func launch(_ bundle: URL) throws {
                    let probe = Process()
                    probe.executableURL = bundle.appendingPathComponent("Contents/MacOS/Probe")
                    probe.arguments = ["--process-probe"]
                    try probe.run()
                    probe.waitUntilExit()
                    precondition(probe.terminationStatus == 0)
                }
                try launch(first)
                try verify("1.0.0")
                try await ForkInstaller.commit(live: first, staged: second) { try launch($0) }
            }
            try verify("1.1.0")
            print("PASS " + CommandLine.arguments[3] + " started local probe 1.0.0, then 1.1.0 at the same path")
        }
        // The same inert, signed feed is consumed by both desktop clients and external tooling.
        struct Contract: Decodable {
            struct Target: Decodable {
                let platform, arch, prior, version, tag, file: String
            }
            let testPin: String
            let files: [String: Data]
            let targets: [Target]
        }
        let fixture = try Data(contentsOf: URL(fileURLWithPath: "../updates/contract.json"))
        let contract = try JSONDecoder().decode(Contract.self, from: fixture)
        let json = try JSONSerialization.jsonObject(with: fixture) as! [String: Any]
        let feed = json["feed"] as! [[String: Any]]
        let rawFeed = try JSONSerialization.data(withJSONObject: feed)
        let mac = contract.targets.filter { $0.platform == "darwin" }
        precondition(Set(mac.map(\.arch)) == ["arm64", "x64"] && Set(mac.map(\.file)).count == 1)
        for target in mac {
            let item = try ForkRelease.select(rawFeed, current: target.prior)!
            precondition(item.tag == target.tag && item.version == target.version && item.archive.name == target.file)
            try item.archive.verify(contract.files[target.file]!)
            try item.authenticate(contract.files[target.file + ".sig"]!, pin: contract.testPin)
            let repeatVersion = try ForkRelease.select(rawFeed, current: target.version)
            precondition(repeatVersion == nil)
            rejected { _ = try ForkRelease.select(JSONSerialization.data(withJSONObject: feed + feed), current: target.prior) }
        }
        print("PASS common release fixture: macOS universal, exact tag, version, digest and signature")
        let version = "1.10.0"
        let tag = "macos-v" + version
        let filename = "OWAWidget-v" + version + "-macos.zip"
        let base = ForkRelease.releases
        let key = Curve25519.Signing.PrivateKey()
        let pin = key.publicKey.rawRepresentation.base64EncodedString()
        func sha(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format:"%02x",$0) }.joined() }
        let payload = Data("yarosla7/owa-widget\n\(tag)\n\(filename)\n\(sha(new))\n".utf8)
        let sig = try key.signature(for: payload)
        func asset(_ name: String, _ bytes: Data) -> [String:Any] {
            ["name": name, "state":"uploaded","size":bytes.count,"digest":"sha256:"+sha(bytes),
             "browser_download_url":base+"/download/"+tag+"/"+name]
        }
        let file = asset(filename,new)
        let signature = asset(filename+".sig",sig)
        let row: [String:Any] = ["tag_name":tag, "draft":false,"prerelease":false,
                                 "html_url":base+"/tag/"+tag, "assets":[file,signature]]
        func select(_ patch:[String:Any] = [:], _ current:String = "1.9.9") throws -> ForkRelease? {
            let item = row.merging(patch) { _, rhs in rhs }
            return try ForkRelease.select(JSONSerialization.data(withJSONObject: [item]), current: current)
        }
        let release = try select()!
        try release.archive.verify(new)
        try release.authenticate(sig,pin:pin)
        rejected { try release.archive.verify(old) }
        rejected { try release.authenticate(sig, pin:"") }
        rejected { try release.authenticate(sig, pin:Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()) }
        rejected { try release.authenticate(Data(sig.dropFirst()),pin:pin) }
        rejected { try ForkInstaller.validate(live, version:version, pin:pin, installed: staged) }
        for patch in [["tag_name":"v1.10.0"],["draft":true],["prerelease":true],["tag_name":tag+"-rc1"],
                      ["html_url":"https://example.invalid"],["assets":[file]],["assets":[signature,file,file]],
                      ["assets":[signature,file.merging(["browser_download_url":"https://example.invalid"]) { _, rhs in rhs }]]] as [[String:Any]] {
            rejected { _ = try select(patch) }
        }
        for current in [version, "1.11.0"] {
            let result = try select([:],current)
            precondition(result == nil)
        }
        let from = URL(string:release.archive.browser_download_url)!
        let cdn = URL(string:"https://release-assets.githubusercontent.com/github-production-release-asset/a/b")!
        precondition(ReleaseDownload.allowRedirect(from:from,to:cdn))
        precondition(!ReleaseDownload.allowRedirect(from:ForkRelease.feed,to:cdn))
        precondition(!ReleaseDownload.allowRedirect(from:from,to:URL(string:"https://evil.invalid")!))
        print("PASS macOS release selection, downgrade, prerelease, duplicate, origin, signature, digest, redirect and malformed bundle")
    }
}
