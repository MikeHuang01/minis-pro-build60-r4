//
//  RootfsManagementView.swift
//  MinisApp
//
//  UI for managing rootfs (reset, backup, restore)
//

import SwiftUI

struct RootfsManagementView: View {
    @StateObject private var viewModel = RootfsManagementViewModel()
    @State private var showFileBrowser = false

    var body: some View {
        List {
            Section(header: Text(LKey("Status"))) {
                HStack {
                    // The label used to be a hardcoded Text("Installed"), which
                    // read as a claim rather than a field name: with no rootfs
                    // present the row said "Installed ❌", contradicting both the
                    // icon and the "Install Rootfs" action right below it. Use a
                    // neutral field name and put the state in the value.
                    Text(AppLocalized("Status"))
                    Spacer()
                    Text(viewModel.isInstalled ? "Installed" : "Not Installed")
                        .foregroundColor(.secondary)
                    Image(systemName: CompatSymbol.resolve(viewModel.isInstalled ? "checkmark.circle.fill" : "xmark.circle.fill"))
                        .foregroundColor(viewModel.isInstalled ? .green : .red)
                }

                if viewModel.isInstalled {
                    HStack {
                        Text(AppLocalized("Size"))
                        Spacer()
                        if viewModel.rootfsSize > 0 {
                            Text(viewModel.formattedSize)
                                .foregroundColor(.secondary)
                        } else {
                            ProgressView()
                                .compatControlSize(.small)
                        }
                    }

                    HStack {
                        Text(AppLocalized("Path"))
                        Spacer()
                        Text(viewModel.rootfsPath)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            if viewModel.isInstalled {
                Section(header: Text(LKey("Browse"))) {
                    Button(action: { showFileBrowser = true }) {
                        Label {
                            Text(AppLocalized("Browse Files"))
                        } icon: {
                            Image(systemName: CompatSymbol.resolve("folder.fill"))
                                .font(.system(size: 9))
                                .foregroundColor(.white)
                                .frame(width: 25, height: 25)
                                .compatBackground(.blue, in: Circle())
                        }
                    }
                }

                MirrorsSectionView()
            }

            // [T-ios-aojit] AOT-compiled JIT images for the Shell Container.
            if viewModel.isInstalled {
                AOJITSettingsSection()
            }

            // [T-container-network-dns GH#396]
            ContainerNetworkSection()

            Section(header: Text("Actions")) {
                if !viewModel.isInstalled {
                    Button(action: { viewModel.install() }) {
                        Label {
                            Text(AppLocalized("Install Rootfs"))
                        } icon: {
                            Image(systemName: CompatSymbol.resolve("arrow.down.circle.fill"))
                                .font(.system(size: 9))
                                .foregroundColor(.white)
                                .frame(width: 25, height: 25)
                                .compatBackground(.green, in: Circle())
                        }
                    }
                    .disabled(viewModel.isProcessing)
                } else {
                    Button(action: { viewModel.showResetConfirmation = true }) {
                        Label {
                            Text(AppLocalized("Reset Rootfs"))
                        } icon: {
                            Image(systemName: CompatSymbol.resolve("arrow.clockwise"))
                                .font(.system(size: 9))
                                .foregroundColor(.white)
                                .frame(width: 25, height: 25)
                                .compatBackground(.orange, in: Circle())
                        }
                    }
                    .disabled(viewModel.isProcessing)

                    Button(action: { viewModel.showResetWithBackupConfirmation = true }) {
                        Label {
                            Text(AppLocalized("Reset & Backup User Data"))
                        } icon: {
                            Image(systemName: CompatSymbol.resolve("archivebox.fill"))
                                .font(.system(size: 9))
                                .foregroundColor(.white)
                                .frame(width: 25, height: 25)
                                .compatBackground(Color(UIColor.systemIndigo), in: Circle())
                        }
                    }
                    .disabled(viewModel.isProcessing)
                }

                if viewModel.hasBackup {
                    Button(action: { viewModel.restoreBackup() }) {
                        Label {
                            Text(AppLocalized("Restore User Data"))
                        } icon: {
                            Image(systemName: CompatSymbol.resolve("arrow.up.circle.fill"))
                                .font(.system(size: 9))
                                .foregroundColor(.white)
                                .frame(width: 25, height: 25)
                                .compatBackground(Color(UIColor.systemTeal), in: Circle())
                        }
                    }
                    .disabled(viewModel.isProcessing || !viewModel.isInstalled)
                }
            }

            if viewModel.isProcessing {
                Section {
                    HStack {
                        ProgressView()
                        Text(viewModel.statusMessage)
                            .foregroundColor(.secondary)
                    }
                }
            }

            if let message = viewModel.resultMessage {
                Section {
                    Text(message)
                        .font(.callout)
                        .foregroundColor(viewModel.lastOperationSuccess ? .green : .red)
                }
            }

            Section(header: Text(LKey("Info"))) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(AppLocalized("About Rootfs"))
                        .font(.headline)

                    Text(AppLocalized("The rootfs contains the Alpine Linux filesystem. Resetting will delete all data and restore to factory state."))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Text(AppLocalized("• Reset: Delete everything\n• Backup: Save /root directory\n• Restore: Recover saved data"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .compatInsetGroupedList()
        .navigationTitle(LKey("Rootfs Management"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            viewModel.refresh()
        }
        .compatAlert(AppLocalized("Reset Rootfs?"), isPresented: $viewModel.showResetConfirmation,
            message: AppLocalized("This will delete the entire rootfs. All data will be lost. The app will need to restart to reinstall.")) {

            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {

            }
            CompatAlertAction(AppLocalized("Reset"), role: .destructive) {
                viewModel.resetRootfs(keepUserData: false)

            }
        }
        .compatAlert(AppLocalized("Reset with Backup?"), isPresented: $viewModel.showResetWithBackupConfirmation,
            message: AppLocalized("This will backup your /root directory, then reset the rootfs. You can restore the backup later.")) {

            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {

            }
            CompatAlertAction(AppLocalized("Reset & Backup"), role: .destructive) {
                viewModel.resetRootfs(keepUserData: true)

            }
        }
        .sheet(isPresented: $showFileBrowser) {
            CompatNavigationStack {
                FileBrowserView(rootPath: RootfsManager.shared.dataPath, rootLabel: "/")
            }
        }
    }
}

class RootfsManagementViewModel: ObservableObject {
    @Published var isInstalled = false
    @Published var isProcessing = false
    @Published var statusMessage = ""
    @Published var resultMessage: String?
    @Published var lastOperationSuccess = false
    @Published var rootfsSize: Int64 = 0
    @Published var hasBackup = false
    @Published var showResetConfirmation = false
    @Published var showResetWithBackupConfirmation = false

    private var backupURL: URL?

    var rootfsPath: String {
        RootfsManager.shared.rootfsPath.path
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: rootfsSize, countStyle: .file)
    }

    func refresh() {
        isInstalled = RootfsManager.shared.isInstalled

        if isInstalled {
            DispatchQueue.global(qos: .utility).async {
                do {
                    let size = try RootfsManager.shared.getRootfsSize()
                    DispatchQueue.main.async {
                        self.rootfsSize = size
                    }
                } catch {
                    print("Failed to get rootfs size: \(error)")
                }
            }
        }
    }

    func install() {
        isProcessing = true
        statusMessage = "Installing rootfs..."
        resultMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try RootfsManager.shared.installIfNeeded()

                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = true
                    self.resultMessage = "✅ Rootfs installed successfully"
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = false
                    self.resultMessage = "❌ Installation failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func resetRootfs(keepUserData: Bool) {
        isProcessing = true
        statusMessage = keepUserData ? "Backing up and resetting..." : "Resetting rootfs..."
        resultMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let backup = try RootfsManager.shared.reset(keepUserData: keepUserData)

                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = true
                    self.backupURL = backup
                    self.hasBackup = backup != nil

                    if keepUserData {
                        self.resultMessage = "✅ Rootfs reset with backup created"
                    } else {
                        self.resultMessage = "✅ Rootfs reset complete. Restart app to reinstall."
                    }

                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = false
                    self.resultMessage = "❌ Reset failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func restoreBackup() {
        guard let backupURL = backupURL else {
            resultMessage = "❌ No backup available"
            return
        }

        isProcessing = true
        statusMessage = "Restoring user data..."
        resultMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try RootfsManager.shared.restoreUserData(from: backupURL)

                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = true
                    self.resultMessage = "✅ User data restored successfully"
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = false
                    self.resultMessage = "❌ Restore failed: \(error.localizedDescription)"
                }
            }
        }
    }
}

#Preview {
    CompatNavigationStack {
        RootfsManagementView()
    }
}

// MARK: - Container Network [T-container-network-dns GH#396]

/// DNS for the Shell Container: follow the system (Auto, default) or use the
/// servers entered here (Custom). Parsing, validation and the resolv.conf
/// content live in `ContainerDnsSettings` (NetworkMonitor.swift); this view
/// only edits the two settings and applies them.
struct ContainerNetworkSection: View {
    @AppStorage(ContainerDnsSettings.modeKey) private var modeRaw = ContainerDnsSettings.Mode.auto.rawValue
    @AppStorage(ContainerDnsSettings.serversKey) private var savedServers = ""
    @State private var draft = ""
    @State private var inUse: [String] = []
    /// [T-list-onappear-once] See AOJITSettingsSection.didLoad.
    @State private var didLoad = false

    private var mode: ContainerDnsSettings.Mode { ContainerDnsSettings.Mode(rawValue: modeRaw) ?? .auto }
    private var parsed: ContainerDnsSettings.Parsed { ContainerDnsSettings.parse(draft) }
    private var draftChanged: Bool { parsed.servers != ContainerDnsSettings.parse(savedServers).servers }

    var body: some View {
        Section {
            Picker("DNS Mode", selection: Binding(get: { mode }, set: { setMode($0) })) {
                Text("Auto").tag(ContainerDnsSettings.Mode.auto)
                Text("Custom").tag(ContainerDnsSettings.Mode.custom)
            }
            if mode == .custom {
                TextField("One IPv4 or IPv6 address per line", text: $draft)
                    .lineLimit(6)
                    .font(.system(.body, design: .monospaced))
                    .compat14TextInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.numbersAndPunctuation)
                if !parsed.invalid.isEmpty {
                    Text("Not a valid IPv4 or IPv6 address: \(parsed.invalid.joined(separator: ", "))")
                        .font(.caption)
                        .foregroundColor(.red)
                } else if parsed.servers.isEmpty {
                    Text("Enter at least one DNS server. Until then the system DNS is used.")
                        .font(.caption)
                        .foregroundColor(.orange)
                }
                Button("Save DNS Servers") { save() }
                    .disabled(!parsed.invalid.isEmpty || parsed.servers.isEmpty || !draftChanged)
            }
            if !inUse.isEmpty {
                CompatLabeledContent("In Use", value: inUse.joined(separator: "\n"))
                    .font(.system(.footnote, design: .monospaced))
            }
        } header: {
            Text("Container Network")
        } footer: {
            Text(mode == .auto
                 ? "Auto follows the system DNS and updates on every network change. Keep Auto when a proxy app runs in Fake-IP or TUN mode, or a VPN provides DNS."
                 : "Custom writes only these servers to the container's /etc/resolv.conf and keeps them when the network changes. Separate addresses with new lines or commas; Linux uses the first 3.")
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            draft = ContainerDnsSettings.parse(savedServers).servers.joined(separator: "\n")
            refreshInUse()
        }
    }

    private func setMode(_ newMode: ContainerDnsSettings.Mode) {
        modeRaw = newMode.rawValue
        apply()
    }

    private func save() {
        let result = parsed
        guard result.invalid.isEmpty, !result.servers.isEmpty else { return }
        savedServers = result.servers.joined(separator: "\n")
        draft = savedServers
        apply()
    }

    /// Rewrite the container's resolv.conf now, the same way a network change does.
    private func apply() {
        ISHKernel.shared.refreshDns()
        refreshInUse()
    }

    /// The nameservers the container is using right now, read back from the
    /// host file bind-mounted as /etc/resolv.conf.
    private func refreshInUse() {
        let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MinisChat/dns/resolv.conf")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        inUse = text.split(separator: "\n")
            .filter { $0.hasPrefix("nameserver ") }
            .map { String($0.dropFirst("nameserver ".count)) }
    }
}
