import CryptoKit
import Foundation
@testable import OWAWidget

@main
struct FinderChecks {
    static func main() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("owa-finder-" + UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: home) }
        let folder = home.appendingPathComponent("Downloads")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let key = Curve25519.Signing.PrivateKey()
        let pin = key.publicKey.rawRepresentation.base64EncodedString()
        let wrongKey = Curve25519.Signing.PrivateKey()
        let app = home.appendingPathComponent("OWAWidget.app")
        let contents = app.appendingPathComponent("Contents")
        let bin = contents.appendingPathComponent("MacOS/OWAWidget")
        let src = home.appendingPathComponent("test.c")
        try "int main() {return 1;}".write(to: src, atomically: true, encoding: .utf8)
        try fm.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        let name = "OWAWidget-v1.0.50-macos.zip"
        let tag = "macos-manual-v1.0.50"
        let base = ForkRelease.releases
        let current = "1.0.49"
        func zip(_ arch: [String] = ["arm64","x86_64"], version: String = "1.0.50", embedded: String? = nil) throws -> Data {
            let plist = ["CFBundleIdentifier": ForkRelease.appID, "CFBundleExecutable": "OWAWidget",
                         "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version,
                         "OWAFinderUpdatePublicKey": embedded ?? pin, "LSMinimumSystemVersion": "13.0"]
            try PropertyListEncoder().encode(plist).write(to: contents.appendingPathComponent("Info.plist"))
            try ForkInstaller.run("/usr/bin/clang", arch.flatMap { ["-arch",$0] } + [src.path, "-o", bin.path])
            try ForkInstaller.run("/usr/bin/codesign", ["--force","-s","-",app.path])
            let path = home.appendingPathComponent(UUID().uuidString + ".zip")
            try ForkInstaller.run("/usr/bin/ditto", ["-c","-k","--keepParent",app.path,path.path])
            return try Data(contentsOf: path)
        }
        func digest(_ data: Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
        func asset(_ filename: String, _ data: Data) -> [String:Any] {
            ["name":filename, "browser_download_url":base+"/download/"+tag+"/"+filename,
             "state":"uploaded","size":data.count,"digest":"sha256:"+digest(data)]
        }
        let good = try zip()
        func signature(_ bytes: Data, signer: Curve25519.Signing.PrivateKey, domain: String) throws -> Data {
            try signer.signature(for: Data("yarosla7/owa-widget\n\(domain)\n\(name)\n\(digest(bytes))\n".utf8))
        }
        func feed(_ data: Data, _ sig: Data, _ patch: [String:Any] = [:]) throws -> Data {
            let row: [String:Any] = ["tag_name":tag, "draft":false,"prerelease":false,
                "html_url":base+"/tag/"+tag, "assets":[asset(name,data),asset(name+".sig",sig)]]
            return try JSONSerialization.data(withJSONObject: [row.merging(patch){_,value in value}])
        }
        let sig = try signature(good, signer:key, domain:tag)
        let raw = try feed(good,sig)
        let release = try ForkRelease.select(raw,current:current,channel:.finder)!
        do {
            _ = try ForkRelease.select(raw,current:current)
            fatalError("Personal ZIP entered the automatic channel")
        } catch UpdateFailure.unavailable {}
        for v in ["1.0.50","1.0.51"] {
            let result = try ForkRelease.select(raw,current:v,channel:.finder)
            precondition(result == nil)
        }
        for patch in [["draft":true], ["prerelease":true], ["tag_name":"macos-v1.0.50"],
                      ["tag_name":tag+"-rc1"],["html_url":"https://example.invalid"],
                      ["assets":[asset(name,good)]], ["assets":[asset(name,good),asset(name,good),asset(name+".sig",sig)]]] as [[String:Any]] {
            do {
                _ = try ForkRelease.select(feed(good,sig,patch),current:current,channel:.finder)
                fatalError("Unexpected release accepted")
            } catch {}
        }
        print("PASS channel isolation, stable version, duplicate, origin, missing signature")
        func reject(_ bytes: Data, _ forged: Data? = nil, changed: Bool = false, corrupt: Bool = false) async throws {
            let proof = try forged ?? signature(bytes,signer:key,domain:tag)
            let item = try ForkRelease.select(feed(bytes,proof),current:current,channel:.finder)!
            do {
                _ = try await FinderUpdate.save(item,pin:pin,current:current,downloads:folder,
                    fetch: { asset in asset == item.signature ? proof : (corrupt ? Data(bytes.dropFirst()) : bytes) },
                    latest: { _ in changed ? nil : item })
                fatalError("Unexpected ZIP exported")
            } catch {}
            let files = try fm.contentsOfDirectory(atPath: folder.path)
            precondition(files.isEmpty)
        }
        try await reject(good, signature(good,signer:wrongKey,domain:tag))
        try await reject(good, signature(good,signer:key,domain:"macos-v1.0.50"))
        try await reject(good, corrupt:true)
        try await reject(good, changed:true)
        try await reject(zip(["arm64"]))
        try await reject(zip(version:"1.0.51"))
        try await reject(zip(embedded:wrongKey.publicKey.rawRepresentation.base64EncodedString()))
        print("PASS wrong key, cross-channel replay, corruption, stale feed, wrong arch, version and embedded key, cleanup")
        let expected = folder.appendingPathComponent(name)
        let sentinel = Data("existing".utf8)
        try sentinel.write(to:expected)
        let result = try await FinderUpdate.save(release,pin:pin,current:current,downloads:folder,
            fetch:{ $0 == release.signature ? sig : good },latest:{ _ in release })
        precondition(result != expected && (try? Data(contentsOf:expected)) == sentinel)
        precondition((try? Data(contentsOf:result)) == good)
        try ForkInstaller.run("/usr/bin/xattr", ["-p","com.apple.quarantine",result.path])
        print("PASS authenticated universal ZIP exported, quarantine present, no overwrite or launch")
    }
}
