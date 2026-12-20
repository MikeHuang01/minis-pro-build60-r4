import SwiftUI
import UIKit

struct AboutView: View {
    @ObservedObject private var deviceEnvironment = DeviceEnvironmentObserver.shared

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


    /// The official About page uses a centred app icon above its metadata.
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
        .frame(width: 92, height: 92)
        .clipShape(RoundedRectangle(cornerRadius: 21))
        .overlay(
            RoundedRectangle(cornerRadius: 21)
                .stroke(Color(UIColor.separator), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.08), radius: 5, x: 0, y: 2)
    }

    /// Only a genuine App Store receipt identifies an App Store installation.
    /// Other installs are labelled from the environment probe, never guessed
    /// from the bundle identifier or signature appearance.
    private var distributionChannel: String {
        if let receiptURL = Bundle.main.appStoreReceiptURL,
           FileManager.default.fileExists(atPath: receiptURL.path) {
            return AppLocalized("App Store")
        }
        return deviceEnvironment.info.isTrollStore
            ? AppLocalized("TrollStore")
            : AppLocalized("SideLoad")
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .center, spacing: 8) {
                    appIconView
                        .padding(.bottom, 8)

                    Text(AppLocalized("Minis"))
                        .font(.title2.bold())
                        .foregroundColor(Color(UIColor.label))
                    Text(String(format: AppLocalized("Version %@"), appVersion))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text(String(format: AppLocalized("Built %@"), buildDate))
                        .font(.caption)
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                        .compatTextSelection(.enabled)
                    Text(String(format: AppLocalized("Channel: %@"), distributionChannel))
                        .font(.caption)
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                    Text(AppLocalized("Modified by MikeHuang01"))
                        .font(.caption)
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                    Text(environmentLine)
                        .font(.caption)
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                        .compatTextSelection(.enabled)
                    Text(AppLocalized("Minis is your fully local, fully private on-device Agent."))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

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
                        SettingsRowIcon(symbol: "link", color: .blue)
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
                        SettingsRowIcon(symbol: "exclamationmark", color: .blue)
                    }
                }
            }
        }
        .compatInsetGroupedList()
        .navigationTitle(LKey("About"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
