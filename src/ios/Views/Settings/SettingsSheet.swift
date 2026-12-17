//
//  SettingsSheet.swift
//  Minis - home screen (session list, navigation, settings entry)
//
//  The settings screen presented from the home toolbar: its navigation
//  destinations and the top-level list linking to every settings page.
//
//  Map of the ContentView files: ContentView/ContentView.swift.
//

import SwiftUI

// MARK: - Settings Sheet

private enum SettingsDestination: Hashable {
    case providers
    case providerDetail(instanceId: String)
    case modelGroups
    case modelGroupDetail(groupId: String)
    case usage
    case skills
    // [T-ios-assistant-header-open-soul]
    case soul
    // [T-tools-master-switch]
    case tools
    // [T-opt-decouple]
    case modelOptimization
    case memory
    case storage
    case mountedFolders
    case sharedFolders
    case logs
    case appearance
    case background
    case about
    case permissions
    case environments
    // [T-mcp-oauth-deeplink]
    case mcpIntegrations
    case mcpServerDetail(serverId: String)
}

struct SettingsSheet: View {
    @Binding var showTerminal: Bool
    @AppStorage("appearanceMode") private var appearanceMode: Int = 0
    @Environment(\.presentationMode) private var presentationMode
    /// [T-ios26-settings-hang] Deliberately NOT `@ObservedObject`: subscribing
    /// to the whole coordinator made every one of its a dozen `@Published`
    /// writes (including the ones this sheet performs in `onAppear`) re-evaluate
    /// this entire body — 7 sections and 20 rows — while the sheet was still
    /// being laid out. Reads go through the singleton; the one event we actually
    /// care about is subscribed below.
    private var deepLink: DeepLinkCoordinator { DeepLinkCoordinator.shared }
    /// [ios14] `NavigationPath` is iOS 16; the sheet keeps a typed array and
    /// `Compat14PathStack` maps it onto `NavigationStack(path:)` (16) or a
    /// hidden `NavigationLink(isActive:)` push (14/15).
    @State private var navPath: [SettingsDestination] = []
    @State private var showFeedbackDialog = false
    /// [T-ios26-settings-hang] Present-time probe: `init` runs when the sheet
    /// is created, `onAppear` once its body has been built and laid out, so the
    /// delta is the cost the watchdog was measuring. Logged only when slow.
    nonisolated(unsafe) private static var presentStart: CFAbsoluteTime = 0

    init(showTerminal: Binding<Bool>) {
        self._showTerminal = showTerminal
        Self.presentStart = CFAbsoluteTimeGetCurrent()
    }

    var body: some View {
        Compat14PathStack(path: $navPath) {
            List {
                providersSection
                appearanceSection
                agentSection
                storageSection
                permissionsSection
                logsSection
                aboutSection

            }
            .compatInsetGroupedList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .compatTopBarTrailing) {
                    Button("Done") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .onAppear {
                if Self.presentStart > 0 {
                    let ms = (CFAbsoluteTimeGetCurrent() - Self.presentStart) * 1000
                    Self.presentStart = 0
                    if ms > 150 { NSLog("[SettingsSheet] present took %.0f ms", ms) }
                }
                applyPendingDeepLink()
                // Legacy flags — kept so older call sites keep working.
                if deepLink.showEnvironmentVariables {
                    navPath.append(SettingsDestination.environments)
                    deepLink.showEnvironmentVariables = false
                }
                if deepLink.showPermissions {
                    navPath.append(SettingsDestination.permissions)
                    deepLink.showPermissions = false
                }
                // Restore the user's location after a language-change rebuild.
                // AppearanceSettingsView's language picker writes this flag
                // right before flipping `appLanguage`, knowing the root
                // `.id(appLanguage)` will tear the whole tree down. ContentView
                // re-opens the sheet on re-mount; here we push back to the
                // destination so the user lands where they were, now rendered
                // in the new language.
                if let dest = UserDefaults.standard.string(forKey: "pendingSettingsReopen") {
                    UserDefaults.standard.removeObject(forKey: "pendingSettingsReopen")
                    switch dest {
                    case "appearance":
                        navPath.append(SettingsDestination.appearance)
                    default:
                        break
                    }
                }
            }
            .onReceive(DeepLinkCoordinator.shared.$pendingSettingsTarget.dropFirst()) { _ in
                applyPendingDeepLink()
            }        } destination: { dest in
            settingsDestination(dest)
        }
        .preferredColorScheme(appearanceMode == 1 ? .light : appearanceMode == 2 ? .dark : nil)
        .appFontScale()
    }


    /// Settings push destination.
    ///
    /// [ios14] Extracted from the old `.navigationDestination(for:)` modifier:
    /// that modifier is iOS 16, so the same switch has to be callable from
    /// `NavigationLink(destination:)` on the 14/15 `NavigationView` fallback
    /// inside `Compat14PathStack`.
    @ViewBuilder
    fileprivate func settingsDestination(_ dest: SettingsDestination) -> some View {
            switch dest {
            case .providers:
                ProviderInstancesView()
            case .providerDetail(let id):
                ProviderInstanceDetailView(instanceId: id)
            case .modelGroups:
                ModelGroupsView()
            case .modelGroupDetail(let id):
                ModelGroupDetailView(groupId: id)
            case .usage:
                UsageStatsView()
            case .skills:
                SkillsManagementView()
            case .soul:
                SoulSettingsView()
            case .tools:
                ToolsSettingsView()
            case .modelOptimization:
                ModelOptimizationSettingsView()
            case .memory:
                MemoryManagementView()
            case .storage:
                StorageManagementView()
            case .mountedFolders:
                MountedFoldersSettingsView()
            case .sharedFolders:
                SharedFoldersSettingsView()
            case .logs:
                // Pull a one-shot tab hint from the deep link router
                // (e.g. `?tab=config-audit`). LogManagementView clears
                // its local state independently; the published value
                // here is consumed once and reset to nil.
                LogManagementView(initialTab: deepLink.pendingLogsTab ?? "logs")
                    .onAppear { deepLink.pendingLogsTab = nil }
            case .appearance:
                AppearanceSettingsView()
            case .background:
                EnhancedBackgroundSettingsView()
            case .about:
                AboutView()
            case .environments:
                EnvironmentVariablesView()
            case .permissions:
                OffloadPermissionSettingsView()
            // [T-mcp-oauth-deeplink] Detail = the list view told to open
            // the server's edit sheet on appear; a deleted/unknown server
            // just lands on the list (no crash, sensible fallback).
            case .mcpIntegrations:
                MCPIntegrationsView()
            case .mcpServerDetail(let serverId):
                MCPIntegrationsView(initialEditServerId: serverId)
            }
    }

    /// Split out of `body` — [T-ios26-settings-hang] the whole sheet used to
    /// be one expression, and iOS 26/27 spent the watchdog budget building it.
    @ViewBuilder
    private var providersSection: some View {
        Section {
            NavigationLink {
                LazyDestination {
                    ProviderInstancesView()
                }
            } label: {
                if #available(iOS 26, *) {
                    Label { Text("Manage Providers") } icon: { SettingsRowIcon(symbol: "key.circle.fill", classic: true) }
                } else {
                    Label { Text("Manage Providers") } icon: { SettingsRowIcon(symbol: "lock.circle.fill", classic: true) }
                }
            }

            NavigationLink {
                LazyDestination {
                    ModelGroupsView()
                }
            } label: {
                Label { Text("Model Groups") } icon: { SettingsRowIcon(symbol: "gearshape.circle.fill", classic: true) }
            }

            NavigationLink {
                LazyDestination {
                    UsageStatsView()
                }
            } label: {
                Label { Text("Token Usage") } icon: { SettingsRowIcon(symbol: "chart.line.uptrend.xyaxis.circle.fill", classic: true) }
            }
        } header: {
            Text("LLM Providers")
        } footer: {
            Text("Configure which models the agent uses, manage API keys & OAuth for each provider, and create model groups for fallback or load balancing.")
        }
    }

    /// Split out of `body` — [T-ios26-settings-hang] the whole sheet used to
    /// be one expression, and iOS 26/27 spent the watchdog budget building it.
    @ViewBuilder
    private var appearanceSection: some View {
        Section(header: Text("Appearance")) {
            NavigationLink {
                LazyDestination {
                    AppearanceSettingsView()
                }
            } label: {
                Label {
                    Text("Appearance")
                } icon: {
                    SettingsRowIcon(symbol: "paintbrush.fill", size: 10.5, color: Color(UIColor.systemIndigo))
                }
            }
        }
    }

    /// Split out of `body` — [T-ios26-settings-hang] the whole sheet used to
    /// be one expression, and iOS 26/27 spent the watchdog budget building it.
    @ViewBuilder
    private var agentSection: some View {
        Section(header: Text("Agent Runtime")) {
            // [T-tools-granular-switches] First row: per-tool switches.
            NavigationLink {
                LazyDestination {
                    ToolsSettingsView()
                }
            } label: {
                Label {
                    Text(AppLocalized("Agent Tools"))
                } icon: {
                    SettingsRowIcon(symbol: "wrench.and.screwdriver.fill", size: 10.5, color: Color(UIColor.systemIndigo))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .id("settings.agent.tools")
            // [T-sub-agents-v1] Directly under Agent Tools: the two pages
            // are the tool surface (which tools exist) and the delegation
            // surface (who runs a delegated task), so they read as a pair.
            NavigationLink {
                LazyDestination {
                    HelperSettingsView()
                }
            } label: {
                Label {
                    Text(AppLocalized("Sub Agents"))
                } icon: {
                    // [T-agent-icon] Same violet and glyph the agent block
                    // and tool sheet use in chat, so the settings row reads
                    // as the same feature. `glyph` is the bare figure pair
                    // meant for a caller that already draws the disc — the
                    // wider person.2.wave.2 reached the edge of the 21pt
                    // circle at this section's icon size.
                    SettingsRowIcon(symbol: HelperAccent.glyph, size: 10.5, color: HelperAccent.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .id("settings.agent.subagents")
            NavigationLink {
                LazyDestination {
                    SkillsManagementView()
                }
            } label: {
                Label {
                    Text("Skills")
                } icon: {
                    SettingsRowIcon(symbol: "puzzlepiece.extension", size: 10.5, color: .blue)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            // [T-skill-settings-row-identity] Keep this row's List identity
            // stable when settings siblings are inserted or reordered. The
            // full-width content shape makes icon, title and disclosure-area
            // taps resolve against the same NavigationLink.
            .id("settings.agent.skills")
            NavigationLink {
                LazyDestination {
                    SoulSettingsView()
                }
            } label: {
                Label {
                    Text("Soul")
                } icon: {
                    SettingsRowIcon(symbol: "sparkles", size: 11, color: .pink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .id("settings.agent.soul")
            NavigationLink {
                LazyDestination {
                    MemoryManagementView()
                }
            } label: {
                Label {
                    Text("Memory")
                } icon: {
                    SettingsRowIcon(symbol: "brain.head.profile", size: 10.5, color: .purple)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .id("settings.agent.memory")
            NavigationLink {
                LazyDestination {
                    MCPIntegrationsView()
                }
            } label: {
                Label {
                    Text("MCP Integrations")
                } icon: {
                    SettingsRowIcon(symbol: "square.stack.3d.up", size: 10.5, color: Color(UIColor.systemTeal))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .id("settings.agent.mcp")
            NavigationLink {
                LazyDestination {
                    EnvironmentVariablesView()
                }
            } label: {
                Label {
                    Text("Environment Variables")
                } icon: {
                    SettingsRowIcon(symbol: "terminal", size: 10.5, color: .green)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .id("settings.agent.environmentVariables")
            // [T-background-settings-reachable] Keep the newly reachable page
            // at the end of this section so adding the row never shifts the
            // existing Skills/Soul/Memory/etc. NavigationLink positions. This
            // reduces SwiftUI List's positional-cell reuse churn around Skills.
            NavigationLink {
                LazyDestination {
                    EnhancedBackgroundSettingsView()
                }
            } label: {
                Label {
                    Text(AppLocalized("Enhanced Background Execution"))
                } icon: {
                    SettingsRowIcon(symbol: "moon.fill", size: 10.5, color: Color(UIColor.systemIndigo))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .id("settings.agent.enhancedBackground")
        }
    }

    /// Split out of `body` — [T-ios26-settings-hang] the whole sheet used to
    /// be one expression, and iOS 26/27 spent the watchdog budget building it.
    @ViewBuilder
    private var storageSection: some View {
        Section(header: Text("Storage")) {
            NavigationLink {
                LazyDestination {
                    StorageManagementView()
                }
            } label: {
                Label {
                    Text("Storage")
                } icon: {
                    SettingsRowIcon(symbol: "archivebox", size: 10.5, color: .blue)
                }
            }
            NavigationLink {
                LazyDestination {
                    SharedFoldersSettingsView()
                }
            } label: {
                Label {
                    Text("Shared Folders")
                } icon: {
                    SettingsRowIcon(symbol: "folder.fill.badge.person.crop", size: 10.5, color: .green)
                }
            }
            NavigationLink {
                LazyDestination {
                    MountedFoldersSettingsView()
                }
            } label: {
                Label {
                    Text("Mount External Folders")
                } icon: {
                    SettingsRowIcon(symbol: "externaldrive.badge.plus", size: 10.5, color: .orange)
                }
            }
            if #available(iOS 17.0, *) {
                NavigationLink {
                    LazyDestination {
                        // v2 is the default sync engine; legacy v1
                        // settings page is unreachable from here.
                        CloudSyncSettingsV2View()
                    }
                } label: {
                    Label {
                        Text("iCloud Sync")
                    } icon: {
                        SettingsRowIcon(symbol: "icloud", size: 10.5, color: Color.compatCyan)
                    }
                }
            }
            NavigationLink {
                LazyDestination {
                    BackupAndRestoreView()
                }
            } label: {
                Label {
                    // Not just "Backup": this screen is both halves of
                    // the feature, and on a new device restore is the
                    // only one the user is looking for.
                    Text("Backup & Restore")
                } icon: {
                    // arrow.triangle.2.circlepath reads as a round trip
                    // rather than a one-way export.
                    SettingsRowIcon(symbol: "arrow.triangle.2.circlepath", size: 10.5, color: Color(UIColor.systemIndigo))
                }
            }
        }
    }

    /// Split out of `body` — [T-ios26-settings-hang] the whole sheet used to
    /// be one expression, and iOS 26/27 spent the watchdog budget building it.
    @ViewBuilder
    private var permissionsSection: some View {
        Section(header: Text("Permissions")) {
            NavigationLink {
                LazyDestination {
                    OffloadPermissionSettingsView()
                }
            } label: {
                Label {
                    Text("Permissions")
                } icon: {
                    SettingsRowIcon(symbol: "lock.shield", size: 10.5, color: .red)
                }
            }
            if BiometricAuth.isAvailable {
                NavigationLink {
                    LazyDestination {
                        FaceIDProtectionSettingsView()
                    }
                } label: {
                    Label {
                        Text("\(BiometricAuth.biometryDisplayName) Protection")
                    } icon: {
                        // Match SF Symbol to the device's actual sensor — Touch ID
                        // devices showed a Face ID glyph here before.
                        SettingsRowIcon(symbol: BiometricAuth.biometryIconName, size: 11, color: Color(UIColor.systemTeal))
                    }
                }
            }
        }
    }

    /// Split out of `body` — [T-ios26-settings-hang] the whole sheet used to
    /// be one expression, and iOS 26/27 spent the watchdog budget building it.
    @ViewBuilder
    private var logsSection: some View {
        Section(header: Text("Logs")) {
            NavigationLink {
                LazyDestination {
                    LogManagementView()
                }
            } label: {
                Label {
                    Text("Logs")
                } icon: {
                    SettingsRowIcon(symbol: "doc.text", size: 10.5, color: .gray)
                }
            }
        }
    }

    /// Split out of `body` — [T-ios26-settings-hang] the whole sheet used to
    /// be one expression, and iOS 26/27 spent the watchdog budget building it.
    @ViewBuilder
    private var aboutSection: some View {
        Section(header: Text("About")) {
            NavigationLink {
                LazyDestination {
                    AboutView()
                }
            } label: {
                Label {
                    Text("About Minis")
                } icon: {
                    SettingsRowIcon(symbol: "info", size: 10.5, color: Color(UIColor.systemIndigo))
                }
            }
            Link(destination: URL(string: "https://openminis.github.io/privacy-policy.html")!) {
                Label {
                    Text("Privacy Policy")
                } icon: {
                    SettingsRowIcon(symbol: "hand.raised", size: 10.5, color: Color(UIColor.systemTeal))
                }
            }
            Button {
                showFeedbackDialog = true
            } label: {
                Label {
                    Text("Feedback")
                } icon: {
                    SettingsRowIcon(symbol: "bubble.left.and.bubble.right.fill", size: 10.5, color: Color(UIColor.systemIndigo))
                }
            }
            .foregroundColor(.primary)
            .compatConfirmationDialog("Feedback", isPresented: $showFeedbackDialog, titleVisibility: .visible) {

                CompatAlertAction("Report a Bug (GitHub)") {
                    if let url = Self.makeBugReportURL() { UIApplication.shared.open(url) }

                }
                CompatAlertAction("Feedback (Telegram)") {
                    if let url = URL(string: "https://t.me/+2NzhOJuzRyI1YmM1") { UIApplication.shared.open(url) }

                }
                CompatAlertAction("Feedback (Email)") {
                    if let url = Self.makeFeedbackEmailURL() { UIApplication.shared.open(url) }

                }
                CompatAlertAction("Cancel", role: .cancel) {

                }
            }
        }
    }


    /// Translate `DeepLinkCoordinator.pendingSettingsTarget` into a
    /// NavigationStack push and clear the pending value. Called from
    /// `onAppear` (cold-start deep link) and `onChange` (deep link
    /// arriving while the sheet is already open).
    ///
    /// `.environments` keeps its existing prefill semantics — the
    /// environments view consumes `pendingEnvVarCreate` separately on
    /// appear, so we only have to navigate here.
    private func applyPendingDeepLink() {
        guard let target = deepLink.pendingSettingsTarget else { return }
        // Reset path so deep links are predictable: a deep link always
        // lands on the requested destination as the only stack entry,
        // not on top of whatever the user was browsing earlier.
        navPath = []
        switch target {
        case .home:
            break // already at Settings root
        case .providers:
            navPath.append(SettingsDestination.providers)
        case .providerDetail(let id):
            navPath.append(SettingsDestination.providers)
            navPath.append(SettingsDestination.providerDetail(instanceId: id))
        case .modelGroups:
            navPath.append(SettingsDestination.modelGroups)
        case .modelGroupDetail(let id):
            navPath.append(SettingsDestination.modelGroups)
            navPath.append(SettingsDestination.modelGroupDetail(groupId: id))
        case .usage:
            navPath.append(SettingsDestination.usage)
        case .skills:
            navPath.append(SettingsDestination.skills)
        case .soul:
            navPath.append(SettingsDestination.soul)
        case .tools:
            navPath.append(SettingsDestination.tools)
        case .modelOptimization:
            navPath.append(SettingsDestination.modelOptimization)
        case .memory:
            navPath.append(SettingsDestination.memory)
        case .storage:
            navPath.append(SettingsDestination.storage)
        case .mountedFolders:
            navPath.append(SettingsDestination.mountedFolders)
        case .sharedFolders:
            navPath.append(SettingsDestination.sharedFolders)
        case .logs:
            navPath.append(SettingsDestination.logs)
        case .appearance:
            navPath.append(SettingsDestination.appearance)
        case .background:
            navPath.append(SettingsDestination.background)
        case .about:
            navPath.append(SettingsDestination.about)
        case .permissions:
            navPath.append(SettingsDestination.permissions)
        case .environments:
            navPath.append(SettingsDestination.environments)
        case .mcpIntegrations:
            navPath.append(SettingsDestination.mcpIntegrations)
        case .mcpServerDetail(let id):
            navPath.append(SettingsDestination.mcpServerDetail(serverId: id))
        }
        deepLink.pendingSettingsTarget = nil
    }

    /// Compose the feedback mailto URL with a prefilled body that includes
    /// app version, iOS version, and a machine identifier, plus a prompt
    /// asking the user to attach a screenshot manually (mailto:// can't
    /// auto-attach). Using URLComponents so the subject and body go through
    /// proper URL encoding without hand-rolling addingPercentEncoding calls.
    fileprivate static func makeFeedbackEmailURL() -> URL? {
        let bundle = Bundle.main
        let appVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = bundle.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let iosVersion = UIDevice.current.systemVersion
        let device = machineIdentifier()

        let body = """
        Please describe your feedback:


        ---
        App Version: \(appVersion) (\(build))
        iOS Version: \(iosVersion)
        Device: \(device)

        Screenshot (optional): Please attach a screenshot if relevant.
        """

        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "dev@openminis.app"
        components.queryItems = [
            URLQueryItem(name: "subject", value: "Minis Feedback"),
            URLQueryItem(name: "body", value: body),
        ]
        return components.url
    }

    /// Build the GitHub Issue URL with a bilingual bug-report template
    /// pre-filled with platform / OS / app / device info. SwiftUI `Link`
    /// hands the URL to UIApplication.shared.open, which routes to Safari.
    fileprivate static func makeBugReportURL() -> URL? {
        let bundle = Bundle.main
        let appVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = bundle.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let iosVersion = UIDevice.current.systemVersion
        let device = machineIdentifier()

        let body = """
        ## 📝 Problem Summary

        <!-- Briefly describe the issue you encountered -->


        ## 📱 Basic Information

        | Field | Value |
        |-------|-------|
        | Platform | iOS |
        | OS Version | iOS \(iosVersion) |
        | Minis Version | \(appVersion) (build \(build)) |
        | Device Model | \(device) |

        ## 🔁 Steps to Reproduce

        1.
        2.
        3.

        ## ❌ Error Details

        ```
        paste error here
        ```

        ## ✅ Expected Behavior



        ## 🗂️ Additional Information

        """

        var components = URLComponents(string: "https://github.com/OpenMinis/OpenMinis/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "template", value: "bug_report.md"),
            URLQueryItem(name: "title", value: "[Bug] "),
            URLQueryItem(name: "body", value: body),
        ]
        return components?.url
    }

    /// Returns the hardware model identifier, e.g. "iPhone16,2".
    /// `UIDevice.current.model` returns the generic "iPhone" / "iPad" and
    /// isn't useful in a bug report, so we fall back to utsname.
    private static func machineIdentifier() -> String {
        var sys = utsname()
        uname(&sys)
        let id = withUnsafePointer(to: &sys.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                String(cString: $0)
            }
        }
        return id.isEmpty ? UIDevice.current.model : id
    }
}

/// [T-ios27-settings-hang] Defers building a settings destination until it is
/// pushed. `NavigationLink { Destination() }` evaluates the destination's
/// initialiser while the ROOT list is being built, and many of these pages hold
/// `@ObservedObject var x = SomeStore.shared` — so opening Settings used to
/// initialise a dozen stores on the main thread at once (SkillStore opens
/// SQLite, reads every SKILL.md and installs bundled skills; MCPStore and
/// SubAgentStore read their files). On iOS 26/27 that work lands inside the
/// sheet-presentation layout pass and the tap appears to hang. Only this cheap
/// wrapper is created up front; the page itself is built when it is opened.
private struct LazyDestination<Content: View>: View {
    private let build: () -> Content

    init(@ViewBuilder _ build: @escaping () -> Content) {
        self.build = build
    }

    var body: Content { build() }
}

#Preview {
    ContentView()
}

// MARK: - Settings row icons [T-settings-plain-icons]

/// Appearance → Settings Icons: Colored (the original white glyph on a
/// colored disc) or Plain (a bare line glyph, like Claude's settings).
enum SettingsIconStyle: String {
    case colored
    case plain
    static let key = "settings.iconStyle"
}

struct SettingsRowIcon: View {
    let symbol: String
    var size: CGFloat = 10.5
    var color: Color = .blue
    /// The row used a plain `Label(systemImage:)` originally: keep that look
    /// in the Colored style.
    var classic: Bool = false
    @AppStorage(SettingsIconStyle.key) private var style: String = SettingsIconStyle.colored.rawValue

    /// "key.circle.fill" → "key": the outline glyph without its disc
    /// (whole name components only, so "circlepath" survives).
    private var plainSymbol: String {
        let parts = symbol.split(separator: ".").filter { $0 != "circle" && $0 != "fill" }
        let name = parts.joined(separator: ".")
        if name == "info" { return "info.circle" }
        return name.isEmpty ? symbol : name
    }

    var body: some View {
        if style == SettingsIconStyle.plain.rawValue {
            Image(systemName: CompatSymbol.resolve(plainSymbol))
                .font(.system(size: 17, weight: .regular))
                .foregroundColor(.primary)
                .frame(width: 25, height: 25)
        } else if classic {
            Image(systemName: CompatSymbol.resolve(symbol))
        } else {
            Image(systemName: CompatSymbol.resolve(symbol))
                .font(.system(size: size))
                .foregroundColor(.white)
                .frame(width: 25, height: 25)
                .compatBackground(color, in: Circle())
        }
    }
}

/// [T-settings-plain-icons] The colored-disc icon tile used across the
/// settings sub-pages, honouring Appearance → Settings Icons: Plain draws the
/// glyph alone in the text color. The status-colored tiles (backup history,
/// server type) keep their color as the glyph tint, since there it carries
/// meaning.
struct SettingsIconChrome: ViewModifier {
    let color: Color
    var font: Font? = nil
    let width: CGFloat
    let height: CGFloat
    /// nil = circle.
    var cornerRadius: CGFloat? = nil
    var keepsTint: Bool = false
    @AppStorage(SettingsIconStyle.key) private var style: String = SettingsIconStyle.colored.rawValue

    @ViewBuilder
    func body(content: Content) -> some View {
        if style == SettingsIconStyle.plain.rawValue {
            content
                .font(.system(size: max(15, min(width, height) * 0.62), weight: .regular))
                .foregroundColor(keepsTint ? color : .primary)
                .frame(width: width, height: height)
        } else if let cornerRadius {
            content
                .font(font)
                .foregroundColor(.white)
                .frame(width: width, height: height)
                .compatBackground(color, in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            content
                .font(font)
                .foregroundColor(.white)
                .frame(width: width, height: height)
                .compatBackground(color, in: Circle())
        }
    }
}

extension View {
    func settingsIconChrome(_ color: Color, font: Font? = nil, width: CGFloat, height: CGFloat,
                            cornerRadius: CGFloat? = nil, keepsTint: Bool = false) -> some View {
        modifier(SettingsIconChrome(color: color, font: font, width: width, height: height,
                                    cornerRadius: cornerRadius, keepsTint: keepsTint))
    }
}
