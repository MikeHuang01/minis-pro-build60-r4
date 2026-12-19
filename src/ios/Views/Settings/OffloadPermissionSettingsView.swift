import SwiftUI

/// Settings → Permissions.
///
/// [T-permission-v2] Rebuilt around the three-part model from the spec:
///   1. a global **approval mode** (Automatic / Manual / Allow All),
///   2. per-**action category** overrides (shell, file writes, browser, …),
///   3. the existing per-command **privacy** rows for `apple-*`,
/// plus a read-only device-capabilities block that only appears on a
/// jailbroken device.
///
/// [T-settings-row-white-screen] The payload of the one programmatic push on
/// this page. A single-case enum, not a `Bool`, because the destination must
/// receive a value rather than re-read the state that triggered it.
private enum BackgroundPage: Hashable {
    case background
}

struct OffloadPermissionSettingsView: View {
    @ObservedObject private var manager = OffloadPermissionManager.shared
    @ObservedObject private var configGate = MinisConfigPermissionStore.shared
    @ObservedObject private var correctionConsent = VoiceCorrectionCollectionConsent.shared
    @ObservedObject private var device = PermissionDeviceCapabilities.shared
    @ObservedObject private var voiceCatalog = BackgroundVoiceCatalog.shared
    @AppStorage(DeviceRootExecution.enabledKey) private var runAsRoot: Bool = true
    @State private var showClearCorrectionConfirm = false
    @State private var correctionDataCleared = false
    /// [T-settings-row-white-screen] Non-nil while the Background subpage is
    /// pushed. One value drives both "is something pushed" and "what is
    /// pushed", so the two can never disagree — that disagreement was what
    /// produced the blank page.
    @State private var backgroundPage: BackgroundPage?

    var body: some View {
        List {
            Section(header: Text(LKey("Background"))) {
                // [T-settings-row-white-screen] Was a Button that armed a
                // hidden `NavigationLink` with an `isActive:` binding whose
                // destination re-read `showBackgroundSettings` for itself:
                //
                //     <hidden link, isActive: $showBackgroundSettings> {
                //         if showBackgroundSettings { EnhancedBackgroundSettingsView() }
                //         else { EmptyView() }
                //     } label: { EmptyView() }.frame(width: 0, height: 0).hidden()
                //
                // (The literal old spelling is left out on purpose: the
                // standalone contract test greps this file as plain text for
                // the hidden-link API name and would match a COMMENT too, so
                // quoting the old snippet here is what made
                // `BackgroundSettingsReachabilityTests` fail once.)
                //
                // Two separate problems came out of that, both seen on a real
                // device:
                //
                //  1. The hidden link was a top-level view INSIDE the Section,
                //     so `List` gave it a row of its own. `.frame(0,0)` and
                //     `.hidden()` shrink and hide the CONTENT, they do not
                //     remove the row, so a blank ~44 pt band appeared under the
                //     "Background" row.
                //  2. `isActive` and the destination content are two separate
                //     reads of the same `@State`. When they disagree for a
                //     single pass the closure yields `EmptyView()` and SwiftUI
                //     pushes a real, empty, opaque screen — the all-white page
                //     with no title. This is the same defect already fixed for
                //     the provider row under [T-swipe-edit-white-screen]; see
                //     Views/Providers/SwipeEditDestination.swift.
                //
                // The row is now a plain Button that only captures the value,
                // and the push lives outside the List via `swipeEditDestination`,
                // whose destination takes the payload directly and therefore has
                // no branch that can collapse to nothing. It is also not tied to
                // the voice catalog being warm: the subpage renders its own
                // "Loading…" state, so navigation never has to wait.
                Button {
                    backgroundPage = .background
                    voiceCatalog.prefetchIfNeeded()
                } label: {
                    // Match the r2 source exactly: the original Label used a
                    // bare `location.circle.fill` glyph (no colored disc).
                    HStack(spacing: 8) {
                        Label { Text(LKey("Background")) } icon: {
                            SettingsRowIcon(symbol: "location.circle.fill", classic: true)
                        }
                        if !voiceCatalog.isReadyForCurrentLanguage {
                            ProgressView().compatControlSize(.mini)
                                .accessibilityLabel(Text(AppLocalized("Loading…")))
                        }
                        Spacer(minLength: 8)
                        Image(systemName: CompatSymbol.resolve("chevron.right"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(UIColor.tertiaryLabel))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
            }

            Section {
                Toggle(AppLocalized("Allow minis-config"), isOn: $configGate.enabled)
            } header: {
                Text(AppLocalized("Configuration Tool"))
            } footer: {
                Text(AppLocalized("When disabled, the agent cannot read or modify any settings via minis-config. The change history at Logs → Config Changes remains accessible. The agent will receive a permission_denied error and can guide you via deep links instead."))
            }

            approvalModeSection
            actionCategorySection

            Section(header: Text(LKey("Privacy"))) {
                ForEach(settingsCommands, id: \.name) { cmd in
                    CommandPermissionRow(command: cmd)
                }
            }

            Section {
                Toggle(AppLocalized("Collect voice correction data",
                              comment: "Permissions: toggle for voice-correction learning data collection"),
                       isOn: $correctionConsent.isEnabled)
                CompatRoleButton(.destructive) {
                    showClearCorrectionConfirm = true
                } label: {
                    Label(LKey("Clear Collected Data",
                                 comment: "Permissions: wipe voice-correction learning data"),
                          systemImage: CompatSymbol.resolve("trash"))
                }
            } header: {
                Text(AppLocalized("Voice Correction Learning"))
            } footer: {
                Text(AppLocalized("When enabled, your manual fixes to voice transcripts (original → corrected pairs), accepted/rejected AI corrections, and frequently typed terms are stored in a local on-device database to make future voice corrections smarter. Nothing is uploaded. Default is off; existing data stays until you clear it."))
            }
            .compatConfirmationDialog(
                AppLocalized("Clear all collected voice correction data?",
                       comment: "Permissions: confirm wipe of correction learning data"),
                isPresented: $showClearCorrectionConfirm,
                titleVisibility: .visible) {

                CompatAlertAction(AppLocalized("Clear All", comment: "Confirm clearing correction data"), role: .destructive) {
                    Task {
                        if let db = VoiceCorrectionDB.shared {
                            await db.clearTable("confusion_dictionary")
                            await db.clearTable("typed_vocabulary")
                            await db.clearTable("correction_events")
                        }
                        correctionDataCleared = true
                    }

                }
                CompatAlertAction(AppLocalized("Cancel", comment: "Cancel"), role: .cancel) {

                }
            }
            .compatAlert(AppLocalized("Voice correction data cleared",
                          comment: "Permissions: wipe done confirmation"),
                   isPresented: $correctionDataCleared) {

                CompatAlertAction(AppLocalized("OK")) {

                }
            }

            if device.isJailbroken {
                deviceCapabilitiesSection
            }
        }
        .compatInsetGroupedList()
        // [T-settings-row-white-screen] The push lives OUTSIDE the List: no row
        // is consumed, and the destination cannot collapse to a blank page.
        .swipeEditDestination(item: $backgroundPage) { _ in
            EnhancedBackgroundSettingsView()
        }
        .navigationTitle(LKey("Permissions"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .compatTopBarTrailing) {
                Button(AppLocalized("Allow All")) {
                    // [T-permission-v2] Was "Set All Bypass": flip the global
                    // mode instead of writing bypass into every row, and leave
                    // the blocked-level categories pinned to Ask Every Time.
                    manager.allowAllActions()
                    // The minis-config master switch is a separate store from
                    // OffloadPermissionManager (different subsystem) so its
                    // own setAllBypass doesn't touch it. Flip it on here so
                    // "Allow All" really does enable everything the user can
                    // see on this screen.
                    configGate.enabled = true
                }
            }
        }
        .onAppear {
            device.probe()
            // Warm the system TTS catalog before the user taps Background.
            // This runs once per bundle/language and performs its speech-daemon
            // query and large-list processing off the main actor.
            voiceCatalog.prefetchIfNeeded()
        }
    }

    // MARK: - Section 1: approval mode

    private var approvalModeSection: some View {
        Section {
            ForEach(AgentPermissionMode.allCases) { mode in
                Button {
                    manager.setMode(mode)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.title)
                                .foregroundColor(.primary)
                            Text(mode.subtitle)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if manager.mode == mode {
                            Image(systemName: CompatSymbol.resolve("checkmark"))
                                .font(.body.bold())
                                .foregroundColor(.accentColor)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
            }
        } header: {
            Text(AppLocalized("Approval Mode"))
        } footer: {
            Text(AppLocalized("Automatic asks once per session for medium-risk actions and every time for high-risk ones. Allow All never asks — except for blocked-level actions, which always require approval."))
        }
    }

    // MARK: - Section 2: action categories

    private var actionCategorySection: some View {
        Section {
            ForEach(PermissionCategory.allCases) { category in
                if !category.isJailbreakOnly || device.isJailbroken {
                    CategoryPermissionRow(category: category)
                }
            }
        } header: {
            Text(AppLocalized("Action Categories"))
        } footer: {
            Text(AppLocalized("Follow Global uses the approval mode above. An explicit choice here overrides it for that action category."))
        }
    }

    // MARK: - Section 4: device capabilities (jailbreak only)

    private var deviceCapabilitiesSection: some View {
        Section {
            HStack {
                Text(AppLocalized("JIT Acceleration"))
                Spacer()
                Text(jitText)
                    .foregroundColor(.secondary)
            }
            HStack {
                Text(AppLocalized("System File Access"))
                Spacer()
                Text(fileAccessText)
                    .foregroundColor(.secondary)
            }
            HStack {
                Text(AppLocalized("Root Execution"))
                Spacer()
                Text(rootText)
                    .foregroundColor(.secondary)
            }
            // [T-signing-entitlements] What the installer actually kept.
            HStack(alignment: .top) {
                Text(AppLocalized("Signature Entitlements"))
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    entitlementLine("no-sandbox", SigningEntitlements.noSandbox)
                    entitlementLine("platform-application", SigningEntitlements.platformApplication)
                    entitlementLine("persona-mgmt", SigningEntitlements.personaManagement)
                }
            }
            // [T-trollstore-root] Only offered once root was really observed.
            if device.rootExecution == true {
                Toggle(AppLocalized("Run Device Commands as Root"), isOn: $runAsRoot)
            }
            Button {
                device.probe()
            } label: {
                Label(AppLocalized("Probe Again"), systemImage: CompatSymbol.resolve("arrow.clockwise"))
            }
            .disabled(device.isProbing)
        } header: {
            Text(AppLocalized("Device Capabilities"))
        } footer: {
            // [T-sandbox-detect] Say why everything reads "Unavailable" when the
            // install itself is still sandboxed.
            if DeviceEnvironmentInfo.current.isSandboxed {
                Text(AppLocalized("Only shown on a Jailbroken device. These capabilities are detected, not granted here.")
                    + "\n\n"
                    + AppLocalized("This copy of Minis still runs inside the iOS app sandbox, because its signature carries no system entitlements. Install Minis-TrollStore.tipa with TrollStore (or sign the IPA with Minis-TrollStore.entitlements via ldid) to get system file access, a device shell and root."))
            } else {
                Text(AppLocalized("Only shown on a Jailbroken device. These capabilities are detected, not granted here."))
            }
        }
    }

    private func entitlementLine(_ name: String, _ present: Bool) -> some View {
        Text((present ? "✓ " : "✗ ") + name)
            .font(.system(.caption, design: .monospaced))
            .foregroundColor(present ? .green : .red)
    }

    // [T-device-capabilities-probe] Probed values, "…" while the probe runs.
    private var jitText: String {
        guard let available = device.jitAvailable else { return "…" }
        if !available { return AppLocalized("Unavailable") }
        return device.jitEnabled ? AppLocalized("Enabled") : AppLocalized("Available")
    }

    private var fileAccessText: String {
        switch device.fileAccess {
        case .unknown: return "…"
        case .none: return AppLocalized("Unavailable")
        case .readOnly: return AppLocalized("Read-only")
        case .readWrite: return AppLocalized("Read & Write")
        }
    }

    private var rootText: String {
        guard let root = device.rootExecution else { return "…" }
        guard root else { return AppLocalized("Unavailable") }
        return runAsRoot ? AppLocalized("On") : AppLocalized("Off")
    }

    private var settingsCommands: [OffloadCommandInfo] {
        OffloadPermissionManager.allCommands.filter { $0.showInSettings }
    }
}

// MARK: - Rows

private struct CommandPermissionRow: View {
    let command: OffloadCommandInfo
    @ObservedObject private var manager = OffloadPermissionManager.shared

    @State private var level: OffloadPermissionLevel

    init(command: OffloadCommandInfo) {
        self.command = command
        _level = State(initialValue: OffloadPermissionManager.shared.permissionLevel(for: command.name))
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(command.displayLabel)
                Text(command.description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Picker(AppLocalized(""), selection: $level) {
                ForEach(OffloadPermissionLevel.allCases, id: \.self) { lvl in
                    Text(lvl.displayName).tag(lvl)
                }
            }
            .pickerStyle(.menu)
            .onChange(of: level) { newValue in
                manager.setPermissionLevel(newValue, for: command.name)
            }
        }
    }
}

/// One action category with a Menu on the right (spec §5.5 Section 2).
private struct CategoryPermissionRow: View {
    let category: PermissionCategory
    @ObservedObject private var manager = OffloadPermissionManager.shared
    @State private var selection: OffloadPermissionLevel

    init(category: PermissionCategory) {
        self.category = category
        _selection = State(initialValue: OffloadPermissionManager.shared.overrideLevel(for: category))
    }

    var body: some View {
        HStack {
            Text(category.title)
            Spacer()
            Menu {
                option(.followGlobal)
                Divider()
                option(.bypass)
                option(.askOnce)
                option(.askEveryTime)
                option(.notAllowed)
            } label: {
                HStack(spacing: 4) {
                    Text(selection.displayName)
                        .foregroundColor(.accentColor)
                    Image(systemName: CompatSymbol.resolve("chevron.up.chevron.down"))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func option(_ level: OffloadPermissionLevel) -> some View {
        Button {
            selection = level
            manager.setOverride(level, for: category)
        } label: {
            if selection == level {
                Label(level.displayName, systemImage: CompatSymbol.resolve("checkmark"))
            } else {
                Text(level.displayName)
            }
        }
    }
}
