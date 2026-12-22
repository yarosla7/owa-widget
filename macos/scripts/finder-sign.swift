// Local release tool. Never link the signing key into the app or export it to CI.
import Foundation
import Security
import CryptoKit

enum Failure: Error {
    case usage, keychain(OSStatus), mismatch, archive
}

typealias SigningKey = Curve25519.Signing.PrivateKey

// The default macOS login keychain. No synchronizable attribute or file fallback.
let item: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "io.github.yarosla7.owa-widget.finder-release.v1",
    kSecAttrAccount as String: "Ed25519"
]

@MainActor func readKey() throws -> SigningKey {
    var query = item
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var value: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &value)
    guard status == errSecSuccess, let bytes = value as? Data else { throw Failure.keychain(status) }
    return try SigningKey(rawRepresentation: bytes)
}

@MainActor func initialize() throws -> SigningKey {
    do { return try readKey() }
    catch Failure.keychain(errSecItemNotFound) {
        let generated = SigningKey()
        var record = item
        record[kSecAttrLabel as String] = "OWA Widget • Release signing (yarosla7)"
        record[kSecValueData as String] = generated.rawRepresentation
        let status = SecItemAdd(record as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        let stored = try readKey()
        guard stored.publicKey.rawRepresentation == generated.publicKey.rawRepresentation else { throw Failure.mismatch }
        return stored
    }
}

func verifiedPin(_ key: SigningKey) throws -> String {
    let probe = Data(("OWA Widget signing check " + UUID().uuidString).utf8)
    let proof = try key.signature(for: probe)
    guard key.publicKey.isValidSignature(proof, for: probe) else { throw Failure.mismatch }
    return key.publicKey.rawRepresentation.base64EncodedString()
}

func signature(_ key: SigningKey, version: String, name: String, bytes: Data) throws -> Data {
    guard version.wholeMatch(of: /(?:0|[1-9][0-9]{0,5})(?:\.(?:0|[1-9][0-9]{0,5})){2}/) != nil
    else { throw Failure.archive }
    let tag: String
    switch name {
    case "OWAWidget-v\(version)-macos.zip":
        tag = "macos-manual-v" + version
        guard (1...100_000_000).contains(bytes.count) else { throw Failure.archive }
    case "OWA-Widget-Setup-x64.exe", "OWA-Widget-Setup-arm64.exe":
        tag = "v" + version
        guard (1...300_000_000).contains(bytes.count) else { throw Failure.archive }
    default: throw Failure.archive
    }
    let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    let message = Data("yarosla7/owa-widget\n\(tag)\n\(name)\n\(hash)\n".utf8)
    let proof = try key.signature(for: message)
    guard key.publicKey.isValidSignature(proof, for: message) else { throw Failure.mismatch }
    return proof
}

@MainActor func execute(_ args: [String]) throws {
    if args == ["self-test"] {
        let key = SigningKey()
        _ = try verifiedPin(key)
        for file in ["OWAWidget-v1.2.3-macos.zip","OWA-Widget-Setup-x64.exe","OWA-Widget-Setup-arm64.exe"] {
            let proof = try signature(key, version:"1.2.3", name:file, bytes:Data("fixture".utf8))
            guard proof.count == 64 else { throw Failure.mismatch }
        }
        do {
            _ = try signature(key, version:"1.2.3-rc", name:"OWA-Widget-Setup-x64.exe", bytes:Data([1]))
            throw Failure.mismatch
        } catch Failure.archive {}
        print("PASS offline signing test")
        return
    }
    if args == ["init"] { print(try verifiedPin(initialize())); return }
    guard args == ["public"] || (args.count == 4 && args[0] == "sign") else { throw Failure.usage }
    let key = try readKey()
    let pin = try verifiedPin(key)
    if args == ["public"] { print(pin); return }
    guard args[1] == pin else { throw Failure.mismatch }
    let path = URL(fileURLWithPath:args[3])
    let proof = try signature(key, version:args[2], name:path.lastPathComponent, bytes:Data(contentsOf:path))
    try proof.write(to:path.appendingPathExtension("sig"), options:.withoutOverwriting)
}

do { try execute(Array(CommandLine.arguments.dropFirst())) }
catch Failure.keychain(let status) {
    FileHandle.standardError.write(Data("Связка ключей macOS недоступна или доступ отклонён (\(status)). Проверьте доступ в своей сессии Mac.\n".utf8))
    exit(1)
}
catch {
    FileHandle.standardError.write(Data("Проверка ключа или пакета OWA не пройдена (\(error)).\n".utf8))
    exit(1)
}
