import AppKit
import Foundation
import os.log

// MARK: - Version comparison

enum UpdateVersionComparison: Sendable {
    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        return s
    }

    /// Compares two dotted version strings. `.orderedAscending` means `lhs` is older than `rhs` (rhs is newer).
    static func compare(_ lhsRaw: String, _ rhsRaw: String) -> ComparisonResult {
        let lhs = normalize(lhsRaw)
        let rhs = normalize(rhsRaw)
        guard !lhs.isEmpty, !rhs.isEmpty else { return .orderedSame }
        guard lhs.contains(where: \.isNumber), rhs.contains(where: \.isNumber) else { return .orderedSame }

        let la = lhs.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let ra = rhs.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let maxCount = max(la.count, ra.count)

        for idx in 0 ..< maxCount {
            let lSeg = idx < la.count ? la[idx] : "0"
            let rSeg = idx < ra.count ? ra[idx] : "0"
            let (ln, ls) = parseSegment(lSeg)
            let (rn, rs) = parseSegment(rSeg)
            if ln != rn {
                return ln < rn ? .orderedAscending : .orderedDescending
            }
            if ls == rs { continue }
            if ls.isEmpty != rs.isEmpty {
                // Empty suffix = pure numeric release for this segment; non-empty = prerelease-style tail.
                return rs.isEmpty ? .orderedAscending : .orderedDescending
            }
            if ls < rs { return .orderedAscending }
            if ls > rs { return .orderedDescending }
        }
        return .orderedSame
    }

    private static func parseSegment(_ segment: String) -> (Int, String) {
        let s = segment.trimmingCharacters(in: .whitespaces)
        var i = s.startIndex
        while i < s.endIndex, s[i].isNumber {
            i = s.index(after: i)
        }
        let numStr = String(s[..<i])
        let rest = String(s[i...])
        let n = Int(numStr) ?? 0
        return (n, rest)
    }
}

// MARK: - Models

struct AvailableUpdate: Equatable, Sendable {
    let version: String
    let releaseURL: URL
    let publishedAt: Date
}

// MARK: - Service

@MainActor
final class UpdateCheckService: ObservableObject {
    @Published private(set) var availableUpdate: AvailableUpdate?
    @Published private(set) var isChecking = false
    @Published private(set) var status = ""
    private let bundle: Bundle
    private let defaults: UserDefaults
    private let appVersionOverride: String?
    private enum Keys { static let bannerSkippedVersion = "updateBanner.skippedVersion" }

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard, appVersionOverride: String? = nil) {
        self.bundle = bundle
        self.defaults = defaults
        self.appVersionOverride = appVersionOverride
    }

    var usesFinder: Bool {
        bundle.object(forInfoDictionaryKey: "OWAFinderUpdatePublicKey") != nil
    }

    func installUpdate() { Task { await checkNow() } }

    func checkNow() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let current = currentAppVersion()
        let channel: ForkRelease.Channel = usesFinder ? .finder : .automatic
        let keyName = usesFinder ? "OWAFinderUpdatePublicKey" : "OWAUpdatePublicKey"
        guard bundle.bundleIdentifier == ForkRelease.appID,
              let pin = bundle.object(forInfoDictionaryKey: keyName) as? String,
              Data(base64Encoded: pin)?.count == 32,
              !usesFinder || (bundle.object(forInfoDictionaryKey: "OWAUpdatePublicKey") as? String ?? "").isEmpty else {
            status = "В этой сборке нет действующего ключа проверки. Нужна однократная установка сборки с ключом."
            return
        }
        status = "Проверяем GitHub Releases…"
        DiagnosticLog.event("Manual fork update requested")
        do {
            guard let release = try await ReleaseDownload.latest(current: current, channel: channel) else {
                processNoUpdate()
                status = "Установлена актуальная версия."
                return
            }
            let alert = NSAlert()
            alert.messageText = "OWA Widget " + current + " → " + release.version
            let action = usesFinder
                ? "Скачать ZIP в «Загрузки» и проверить подпись форка? Замену приложения вы завершите в Finder. Пакет без заверения Apple, macOS может заблокировать запуск."
                : "Скачать, проверить и установить обновление? Виджет перезапустится."
            alert.informativeText = "GitHub Releases · yarosla7/owa-widget\nmacOS · Apple Silicon и Intel\n\n" + action
            alert.addButton(withTitle: "Отмена").keyEquivalent = "\r"
            alert.addButton(withTitle: usesFinder ? "Скачать и проверить" : "Обновить").keyEquivalent = ""
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertSecondButtonReturn else {
                status = "Обновление отменено."
                return
            }
            status = "Загружаем и проверяем подпись…"
            if channel == .finder {
                guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                else { throw UpdateFailure.finderSave }
                let zip = try await FinderUpdate.save(release, pin: pin, current: current, downloads: downloads)
                status = "ZIP версии \(release.version) проверен и сохранён в «Загрузках». Закройте виджет, распакуйте ZIP и замените OWAWidget в «Программах» через Finder."
                NSWorkspace.shared.activateFileViewerSelecting([zip])
                return
            }
            try await ForkInstaller.install(release, pin: pin, current: current, installed: bundle.bundleURL)
            NSApp.terminate(nil)
        } catch {
            DiagnosticLog.event("Manual fork update stopped")
            status = (error as? UpdateFailure ?? .network).localizedDescription
        }
    }

    private func currentAppVersion() -> String {
        appVersionOverride ?? (bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
    }

    func skip(version: String) {
        let v = UpdateVersionComparison.normalize(version)
        defaults.set(v, forKey: Keys.bannerSkippedVersion)
        if availableUpdate?.version == v { availableUpdate = nil }
    }

    func processFoundUpdate(version: String, fileURL: URL?, publishedAt: Date) {
        let v = UpdateVersionComparison.normalize(version)
        guard ForkRelease.stable(v), defaults.string(forKey: Keys.bannerSkippedVersion) != v,
              UpdateVersionComparison.compare(v, currentAppVersion()) == .orderedDescending,
              let url = URL(string: ForkRelease.releases + "/tag/" + (usesFinder ? ForkRelease.Channel.finder : .automatic).rawValue + v)
        else { availableUpdate = nil; return }
        availableUpdate = AvailableUpdate(version: v, releaseURL: url, publishedAt: publishedAt)
    }

    func processNoUpdate() { availableUpdate = nil }
}
