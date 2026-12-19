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


    /// App icon, flush left: the version block below reads as one header group
    /// instead of a centred hero image.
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

    var body: some View {
        List {
            // MARK: - Project Info
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    // Icon alone, flush left: the official layout has a single
                    // header image, not a pair.
                    HStack(alignment: .center, spacing: 12) {
                        appIconView
                        Spacer(minLength: 0)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text(AppLocalized("Minis Pro"))
                            .font(.title3.bold())
                        Text("Version \(appVersion)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        // 二改作者署名: one quiet caption line under the version,
                        // not a contributor card. Localized through the catalog
                        // like every other About string.
                        Text(AppLocalized("Modified by MikeHuang01"))
                            .font(.caption)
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
                        // r2 (build 60) About page: the GitHub row keeps the
                        // bare system symbol instead of a tinted disc.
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
                        // r2 (build 60): this row's icon is a bare SF Symbol.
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
