// Standalone native fixture. No OWAWidgetApp, network, Keychain or live account.
import Foundation
import AppKit
@testable import OWAWidget

@MainActor
final class RelaunchQA: NSObject, NSApplicationDelegate {
    let root = Bundle.main.bundleURL.deletingLastPathComponent()
    let status = NSTextField(wrappingLabelWithString: "Будут проверены только временные приложения с тестовыми настройками.")
    let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 540, height: 245),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let start = NSButton(title: "Проверить перезапуск", target: nil, action: nil)

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "OWA · Проверка запуска macOS"
        window.isReleasedWhenClosed = false
        status.frame = NSRect(x: 20, y: 60, width: 500, height: 162)
        start.frame = NSRect(x: 16, y: 15, width: 230, height: 34)
        start.target = self
        start.action = #selector(begin)
        window.contentView?.addSubview(status)
        window.contentView?.addSubview(start)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @objc func begin() {
        start.isEnabled = false
        status.stringValue = ""
        Task {
            do {
                try await exercise()
                show("PASS · Проверка пройдена")
            } catch {
                let err = error as NSError
                let cause = err.userInfo[NSUnderlyingErrorKey] as? NSError ?? err
                show("FAIL · \(cause.domain) \(cause.code) · \(err.localizedDescription)")
            }
        }
    }

    func show(_ line: String) {
        status.stringValue += line + "\n"
        try? status.stringValue.write(to: root.appendingPathComponent("qa-result.txt"), atomically: true, encoding: .utf8)
    }

    func exercise() async throws {
        let fm = FileManager.default
        let live = root.appendingPathComponent("Live/Probe.app")
        let good = root.appendingPathComponent("Next/Probe.app")
        let bad = root.appendingPathComponent("Fail/Probe.app")
        let receipt = root.appendingPathComponent("Live/receipt")
        guard root.lastPathComponent.hasPrefix("OWA-QA-"),
              let id = Bundle.main.bundleIdentifier, id.hasPrefix("local.owa.qa.") else { throw UpdateFailure.package }
        let subjectID = id + ".probe"
        func version(_ url: URL) throws -> String {
            guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  info["CFBundleIdentifier"] as? String == subjectID,
                  let version = info["CFBundleShortVersionString"] as? String else { throw UpdateFailure.package }
            return version
        }
        guard try version(live) == "1.0.0", try version(good) == "1.1.0", try version(bad) == "1.2.0"
        else { throw UpdateFailure.package }
        var seen = Set<String>()
        func verify(_ expected: String) throws {
            let line = try String(contentsOf: receipt, encoding: .utf8)
            let fields = line.split(separator: "|").map(String.init)
            guard fields.count == 4, fields[0] == expected, fields[1] == "teal", fields[2] == "false",
                  seen.insert(fields[3]).inserted else { throw UpdateFailure.installation }
            try fm.removeItem(at: receipt)
            show("\(expected) · PID \(fields[3]) · цвет teal · счётчики выключены")
        }
        try ForkInstaller.checkLaunchServices(live)
        show("Контрольный запуск через NSWorkspace")
        try await ForkInstaller.relaunch(live, identifier: subjectID)
        try verify("1.0.0")
        show("Замена на 1.1.0 по тому же пути")
        try await ForkInstaller.replaceAndRelaunch(live: live, staged: good, identifier: subjectID)
        try verify("1.1.0")
        guard try version(good) == "1.0.0" else { throw UpdateFailure.package }
        do {
            try await ForkInstaller.replaceAndRelaunch(live: live, staged: bad, identifier: subjectID)
            throw UpdateFailure.installation
        } catch UpdateFailure.relaunch {
            try verify("1.2.0")
        }
        guard try version(live) == "1.1.0", try version(bad) == "1.2.0" else { throw UpdateFailure.rollback }
        show("Откат после остановки 1.2.0 · повторный запуск")
        try await ForkInstaller.relaunch(live, identifier: subjectID)
        try verify("1.1.0")
        UserDefaults.standard.removePersistentDomain(forName: subjectID)
    }

    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = RelaunchQA()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@main
struct Main {
    @MainActor static func main() { RelaunchQA.main() }
}
