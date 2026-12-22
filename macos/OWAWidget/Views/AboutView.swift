import SwiftUI

struct AboutView: View {
    private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    private static let appIcon = NSImage(named: "AppIcon") ?? NSImage(named: "AppIcon.icns")
    private static let profileURL = URL(string: "https://github.com/yarosla7")!
    private var versionLabel: String {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return version }
        return "\(version) (\(build))"
    }
    private static let githubRepositoryURL = URL(string: "https://github.com/yarosla7/owa-widget")!

    @EnvironmentObject private var localization: LocalizationService
    @State private var isProfileHovered = false
    @State private var isGitHubHovered = false

    var body: some View {
        VStack(spacing: 12) {
            if let appIcon = Self.appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 72, height: 72)
                    .accessibilityLabel(localization.tr("app.name"))
            } else {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 48))
                    .foregroundColor(.accentColor)
                    .frame(width: 72, height: 72)
                    .accessibilityLabel(localization.tr("app.name"))
            }

            Text(localization.tr("app.name"))
                .font(.title2.bold())

            Text(localization.tr("about.version", versionLabel))
                .foregroundStyle(.secondary)

            UpdateControls()
            Divider().frame(width: 200)

            Text(localization.tr("about.description"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)

            HStack(spacing: 6) {
                Link(localization.copy("Янин Я. В.", "Yaroslav Yanin"), destination: Self.profileURL)
                    .underline(isProfileHovered)
                    .foregroundStyle(isProfileHovered ? Color.accentColor : Color.secondary)
                    .onHover { hovering in
                        isProfileHovered = hovering
                    }
                Text("·").foregroundStyle(.secondary)
                Link(localization.tr("about.github"), destination: Self.githubRepositoryURL)
                    .underline(isGitHubHovered)
                    .foregroundStyle(isGitHubHovered ? Color.accentColor : Color.secondary)
                    .onHover { hovering in
                        isGitHubHovered = hovering
                    }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


struct UpdateSettingsView: View {
    @EnvironmentObject private var localization: LocalizationService
    @EnvironmentObject private var updater: UpdateCheckService

    var body: some View {
        VStack(spacing: 16) {
            Text("OWA Widget " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                .font(.title2.bold())
            if updater.usesFinder {
                Text(localization.copy(
                    "Виджет скачает ZIP после подтверждения и проверит подпись форка. Замену приложения вы завершите в Finder.",
                    "After confirmation, the widget downloads the ZIP and verifies the fork signature. Finish replacing the app in Finder."))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            UpdateControls()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct UpdateControls: View {
    @EnvironmentObject private var localization: LocalizationService
    @EnvironmentObject private var updater: UpdateCheckService

    var body: some View {
        Button {
            updater.installUpdate()
        } label: {
            Label(localization.tr("updates.check"), systemImage: "arrow.down.circle")
        }
        .accessibilityIdentifier("updates.install")
        .buttonStyle(.bordered)
        .disabled(updater.isChecking)
        Text(updater.status.isEmpty ? "GitHub Releases · yarosla7/owa-widget" : updater.status)
            .font(.caption).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}
