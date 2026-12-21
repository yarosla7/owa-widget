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
    @EnvironmentObject private var updater: UpdateCheckService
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

            Button {
                updater.installUpdate()
            } label: {
                Label(localization.copy("Обновить", "Update"), systemImage: "arrow.down.circle")
            }
            .accessibilityIdentifier("updates.install")
            .buttonStyle(.borderless)
            .disabled(updater.isChecking)
            Text(updater.status.isEmpty ? "GitHub Releases · yarosla7/owa-widget" : updater.status)
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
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
