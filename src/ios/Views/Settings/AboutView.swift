import SwiftUI
import UIKit

struct AboutView: View {
    private let appVersion: String = {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }()

    /// When this binary was built, from the executable's modification date.
    ///
    /// Exists because the version string alone cannot answer "is the fix I
    /// just shipped actually running on that device?" — CFBundleVersion is
    /// static across rebuilds, so an OTA install that silently didn't replace
    /// the app looks identical to one that did. That ambiguity has cost real
    /// debugging time on the test devices. Same source as the debug server's
    /// `buildDate`, but visible in Release too, where no debug server exists.
    /// [T-env-diagnostic-line] One line naming the RUNTIME environment, for
    /// bug reports.
    ///
    /// A macOS 27 rendering report cost a full round trip because nothing in
    /// the app said which environment it was: "Designed for iPad" (an
    /// unmodified iOS binary on Apple Silicon) and Mac Catalyst (UIKit bridged
    /// onto AppKit) look identical in a screenshot but share almost no
    /// rendering path, and the SDK release notes that explain a symptom apply
    /// to one and not the other. Guessing wrong sends the whole diagnosis down
    /// the wrong track.
    ///
    /// `isiOSAppOnMac` is the authoritative discriminator and is what
    /// distinguishes the two; `targetEnvironment(macCatalyst)` is resolved at
    /// COMPILE time, so it reports how this binary was built rather than where
    /// it is running — both are printed because the pair is what identifies
    /// the mode unambiguously.
    private let environmentLine: String = {
        let osv = ProcessInfo.processInfo.operatingSystemVersion
        let os = "\(osv.majorVersion).\(osv.minorVersion).\(osv.patchVersion)"
        let idiom: String = switch UIDevice.current.userInterfaceIdiom {
        case .phone: "phone"
        case .pad: "pad"
        case .mac: "mac"
        case .tv: "tv"
        case .carPlay: "carPlay"
        case .vision: "vision"
        default: "unspecified"
        }
        #if targetEnvironment(macCatalyst)
        let built = "catalyst"
        #else
        let built = "ios"
        #endif
        let onMac = ProcessInfo.processInfo.isiOSAppOnMac
        // "iOSAppOnMac" is Designed for iPad; "catalyst" built + not
        // isiOSAppOnMac is a true Catalyst run; otherwise a real device.
        let mode = onMac ? "iOSAppOnMac" : (built == "catalyst" ? "catalyst" : "device")
        return "\(mode) · \(idiom) · OS \(os) · built:\(built)"
    }()

    private let buildDate: String = {
        guard let url = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mod = attrs[.modificationDate] as? Date
        else { return "unknown" }
        let fmt = DateFormatter()
        // Local time, seconds included: this gets compared by eye against the
        // timestamp of a build that just finished.
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fmt.string(from: mod)
    }()


    // MARK: - Contributor block  [T-about-contributor]

    /// Copy for the contributor block. Deliberately literal Chinese rather than
    /// a String Catalog key: this is the maintainer's own dedication, and it
    /// should read identically whatever language the app is set to.
    private static let contributorTitle = "Pro 版本贡献者 sakknn"
    private static let contributorIntro = "Minis Pro 由 sakknn 维护，专注把设备能力用到极致。"
    private static let contributorButtonTitle = "加入 Sakknn"

    /// The QQ group invite, kept in one piece. Long query strings are easy to
    /// truncate by accident when they are split across lines, and a broken
    /// invite link fails silently (the page opens but refuses the join).
    private static let contributorGroupURL = "https://qun.qq.com/universal-share/share?ac=1&authKey=%2FR1jK4%2BlZz6skE3KofWjgFPzYlyjrqNFdumJ6wo%2Fm%2FBFi2gOleXLu6wKq0rCJ33F&busi_data=eyJncm91cENvZGUiOiIxNzE0NjE1MDUiLCJ0b2tlbiI6IjhsNmhGMmxDQXZhN0ZHNVRpZUZhRDk0aGQyZmQwOFl1Y2hwYWN6WXpXMHZzU1ZaRklveENnNW5SdTdoRzQ2VkkiLCJ1aW4iOiIzODY3NjMxOTUifQ%3D%3D&data=ac2smqmTkFdKGkaSh4g6aopCTJRPFx9j7T48LANfFhtHnAMxwoG1CRsabMehX7dLC8Vx6GfnJ52ulQura6oYxA&svctype=4&tempid=h5_group_info"

    /// App icon, pinned left so the contributor artwork can sit beside it.
    private var appIconView: some View {
        Group {
            if let icon = UIImage(named: "AppIcon60x60") ?? UIImage(named: "AppIcon") {
                Image(uiImage: icon)
                    .resizable()
            } else {
                Image(systemName: CompatSymbol.resolve("app.fill"))
                    .font(.system(size: 34))
                    .foregroundColor(.secondary)
            }
        }
        .frame(width: 80, height: 80)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color(UIColor.separator), lineWidth: 0.5)
        )
    }

    /// Contributor artwork, shipped as a loose bundle resource (registered in
    /// the Resources build phase) rather than an asset-catalog entry so the
    /// image is addressable by filename and survives a catalog rebuild.
    private var contributorArtwork: some View {
        Group {
            if let url = Bundle.main.url(forResource: "minis-pro-contributor", withExtension: "jpg"),
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color(UIColor.secondarySystemFill))
                    .overlay(
                        Image(systemName: CompatSymbol.resolve("person.crop.square"))
                            .font(.system(size: 30))
                            .foregroundColor(.secondary)
                    )
            }
        }
        .frame(width: 80, height: 80)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color(UIColor.separator), lineWidth: 0.5)
        )
    }

    var body: some View {
        List {
            // MARK: - Project Info
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    // Icon + contributor artwork side by side, flush left: the
                    // pair reads as one header block instead of a centred
                    // hero image.
                    HStack(alignment: .center, spacing: 12) {
                        appIconView
                        contributorArtwork
                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.contributorTitle)
                            .font(.headline)
                        Text(Self.contributorIntro)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            if let url = URL(string: Self.contributorGroupURL) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            // Centre the caption inside the bordered button.
                            // A bare Label hugs its content and, because the
                            // surrounding VStack is leading-aligned, the text
                            // sat against the left edge of the pill.
                            HStack(spacing: 6) {
                                Spacer(minLength: 0)
                                Image(systemName: CompatSymbol.resolve("person.badge.plus"))
                                Text(Self.contributorButtonTitle)
                                    .multilineTextAlignment(.center)
                                Spacer(minLength: 0)
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(Compat14BorderedProminentButtonStyle())
                        .compatControlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 2)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text(AppLocalized("Minis Pro"))
                            .font(.title3.bold())
                        Text("Version \(appVersion)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Text("Built \(buildDate)")
                            .font(.caption)
                            .foregroundColor(Color(UIColor.tertiaryLabel))
                            // Selectable so it can be copied into a bug report.
                            .compatTextSelection(.enabled)
                        // [T-env-diagnostic-line] Sits with the build date because
                        // it answers the same question — "what exactly is running?"
                        // — and gets copied into the same bug reports.
                        Text(environmentLine)
                            .font(.caption)
                            .foregroundColor(Color(UIColor.tertiaryLabel))
                            .compatTextSelection(.enabled)
                        Text(AppLocalized("Minis Pro is Your Fully Local, Fully Private On-Device Agent."))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            // MARK: - Links
            Section(header: Text(LKey("Links"))) {
                Link(destination: URL(string: "https://github.com/OpenMinis")!) {
                    Label {
                        HStack {
                            Text(AppLocalized("GitHub Repository"))
                                .foregroundColor(Color(UIColor.label))
                            Spacer()
                            Image(systemName: CompatSymbol.resolve("arrow.up.right.square"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } icon: {
                        SettingsRowIcon(symbol: "link.circle.fill", classic: true)
                    }
                }
                Link(destination: URL(string: "https://github.com/OpenMinis/OpenMinis/issues")!) {
                    Label {
                        HStack {
                            Text(AppLocalized("Report an Issue"))
                                .foregroundColor(Color(UIColor.label))
                            Spacer()
                            Image(systemName: CompatSymbol.resolve("arrow.up.right.square"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } icon: {
                        Image(systemName: CompatSymbol.resolve("exclamationmark.circle.fill"))
                    }
                }
            }
        }
        .compatInsetGroupedList()
        .navigationTitle(LKey("About"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
