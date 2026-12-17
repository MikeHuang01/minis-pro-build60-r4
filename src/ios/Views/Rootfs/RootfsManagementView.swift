//
//  RootfsManagementView.swift
//  MinisApp
//
//  UI for managing rootfs (reset, backup, restore)
//

import SwiftUI
import UniformTypeIdentifiers

struct RootfsManagementView: View {
    @ObservedObject private var rootfsMaintenance = RootfsMaintenanceGate.shared
    @State private var showMaintenanceRestartConfirmation = false
    @StateObject private var viewModel = RootfsManagementViewModel()
    @State private var showFileBrowser = false
    @State private var showMinisDevFileImporter = false
    /// [T-rootfs-ui-minisdev-card] The card's reference details start folded:
    /// the single diagnosis and the actions are what it shows first.
    @State private var showMinisDevDetails = false

    var body: some View {
        List {
            if rootfsMaintenance.isActive {
                Section {
                    Label(AppLocalized("RootFS Maintenance Mode"), systemImage: CompatSymbol.resolve("wrench.and.screwdriver.fill"))
                        .foregroundColor(.green)
                    Text(AppLocalized("Linux is not running. Reset, backup, restore, or install RootFS now. After Reset & Backup, install RootFS before restoring the saved /root data."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Button(AppLocalized("Exit Maintenance Mode")) {
                        rootfsMaintenance.exit()
                        NotificationCenter.default.post(name: .rootfsMaintenanceExited, object: nil)
                    }
                }
            }
            Section(header: Text(LKey("Status"))) {
                HStack {
                    // The label used to be a hardcoded Text("Installed"), which
                    // read as a claim rather than a field name: with no rootfs
                    // present the row said "Installed ❌", contradicting both the
                    // icon and the "Install Rootfs" action right below it. Use a
                    // neutral field name and put the state in the value.
                    Text(AppLocalized("Status"))
                    Spacer()
                    Text(AppLocalized(Compat14LocalizationValue(viewModel.isInstalled ? "Installed" : "Not Installed")))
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

            // [T-runtime-jit-gating] Runtime JIT — the same section Settings ›
            // Tools hosts, so both pages edit one stored mode and there is no
            // second state to keep in sync.
            if viewModel.isInstalled {
                RuntimeJITSettingsSection()
            }

            // [T-minisdev-rootfs-install] Independent from AOJIT: this is a
            // personal device-side Theos/SDK environment, not an Alpine package
            // manager and not an AOT switch.
            if viewModel.isInstalled || viewModel.isMinisDevOperation || viewModel.hasAnyRootHideMinisDevCopy
                || viewModel.isCheckingMinisDevState || !viewModel.isRootHideTargetResolved {
                minisDevSection
            }

            // [T-container-network-dns GH#396]
            ContainerNetworkSection()

            Section(header: Text(LKey("Actions"))) {
                if !viewModel.isInstalled {
                    Button(action: { viewModel.install() }) {
                        Label(AppLocalized("Install Rootfs"), systemImage: CompatSymbol.resolve("arrow.down.circle.fill"))
                    }
                    .disabled(viewModel.isProcessing || ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted)
                }

                Button(action: { viewModel.showResetConfirmation = true }) {
                    Label(AppLocalized("Reset Rootfs"), systemImage: CompatSymbol.resolve("arrow.clockwise"))
                }
                .disabled(viewModel.isProcessing || ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted)

                Button(action: { viewModel.showResetWithBackupConfirmation = true }) {
                    Label(AppLocalized("Reset & Backup User Data"), systemImage: CompatSymbol.resolve("archivebox.fill"))
                }
                .disabled(viewModel.isProcessing || ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted)

                Button(action: { viewModel.restoreBackup() }) {
                    Label(AppLocalized("Restore User Data"), systemImage: CompatSymbol.resolve("arrow.up.circle.fill"))
                }
                .disabled(viewModel.isProcessing || !viewModel.hasBackup || !viewModel.isInstalled
                          || ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted)
                .opacity(viewModel.hasBackup ? 1 : 0.55)

                if !viewModel.isInstalled {
                    Text(AppLocalized("Install Rootfs before running Linux tools or managing a MinisDev RootFS copy."))
                        .font(.caption).foregroundColor(.secondary)
                }
                if ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted {
                    Text(AppLocalized("Quit and reopen Minis, then open Rootfs Management before any chat or terminal to reset or restore RootFS data."))
                        .font(.caption)
                        .foregroundColor(.orange)
                    Button(AppLocalized("Prepare Maintenance Restart")) {
                        showMaintenanceRestartConfirmation = true
                    }
                    .disabled(viewModel.isProcessing || KernelBootThread.isRunning)
                }
                if viewModel.hasBackup && !viewModel.isInstalled {
                    Text(AppLocalized("Install Rootfs again before restoring the saved user data."))
                        .font(.caption)
                        .foregroundColor(.secondary)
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
                    if ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted {
                        Text(AppLocalized("Restart Minis before installing, resetting, or restoring RootFS data. The Linux filesystem is mounted for this process."))
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }
            }
        }
        .compatInsetGroupedList()
        .navigationTitle(LKey("Rootfs Management"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            viewModel.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            viewModel.refresh()
        }
        .onDisappear {
            viewModel.discardPendingMinisDevArchiveIfIdle()
        }
        .compatAlert(AppLocalized("Reset Rootfs?"), isPresented: $viewModel.showResetConfirmation,
            message: AppLocalized("This deletes the entire RootFS and all data. If iSH has been opened in this app process, quit and relaunch Minis, then reset before opening a chat or terminal. Restart again after reset to reinstall.")) {

            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {

            }
            CompatAlertAction(AppLocalized("Reset"), role: .destructive) {
                viewModel.resetRootfs(keepUserData: false)

            }
        }
        .compatAlert(AppLocalized("Reset with Backup?"), isPresented: $viewModel.showResetWithBackupConfirmation,
            message: AppLocalized("This copies /root to persistent app storage, then resets RootFS. Reinstall RootFS before restoring the backup. If iSH has been opened, relaunch Minis and reset before opening a chat or terminal.")) {

            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {

            }
            CompatAlertAction(AppLocalized("Reset & Backup"), role: .destructive) {
                viewModel.resetRootfs(keepUserData: true)

            }
        }
        .compatAlert(AppLocalized("Prepare maintenance restart?"),
                     isPresented: $showMaintenanceRestartConfirmation,
                     message: AppLocalized("This only affects the next launch and expires in 10 minutes. Stop active sessions and backups, then force-quit Minis from the app switcher and reopen it. The first screen will stay on the session list so RootFS is not mounted.")) {
            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {}
            CompatAlertAction(AppLocalized("Prepare Restart")) {
                guard SessionActivityTracker.shared.busySessions.isEmpty,
                      !BackupRunController.shared.isRunning,
                      !viewModel.isProcessing else {
                    MinisToast.show(AppLocalized("Stop active sessions, backups, and RootFS operations before entering maintenance mode."))
                    return
                }
                guard !KernelBootThread.isRunning else {
                    MinisToast.show(AppLocalized("A RootFS boot is in progress. Wait for it to finish, then prepare the maintenance restart."))
                    return
                }
                rootfsMaintenance.requestForNextLaunch()
                MinisToast.show(AppLocalized("Maintenance restart is ready. Force-quit Minis, then reopen it within 10 minutes."), duration: 4)
            }
        }
        .sheet(isPresented: $showFileBrowser) {
            CompatNavigationStack {
                FileBrowserView(rootPath: RootfsManager.shared.dataPath, rootLabel: "/")
            }
        }
         .fileImporter(isPresented: $showMinisDevFileImporter,
                      allowedContentTypes: [.zip, .gzip, .data],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { viewModel.importMinisDevArchive(from: url) }
            case .failure(let error):
                viewModel.showMinisDevError(error.localizedDescription)
            }
        }
        .compatAlert(viewModel.minisDevConfirmationTitle,
                     isPresented: $viewModel.showMinisDevDeployConfirmation,
                     message: viewModel.minisDevConfirmationMessage) {
            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {
                viewModel.discardPendingMinisDevArchive()
            }
            if viewModel.minisDevIsManaged {
                CompatAlertAction(AppLocalized("Replace"), role: .destructive) {
                    viewModel.confirmMinisDevReplacement()
                }
            } else {
                CompatAlertAction(AppLocalized("Deploy")) {
                    viewModel.confirmMinisDevReplacement()
                }
            }
        }
         .compatAlert(AppLocalized("Remove MinisDev Environment?"),
                      isPresented: $viewModel.showMinisDevRemoveConfirmation,
                      message: AppLocalized("Only the Minis-managed Linux /root/MinisDev directory inside the current RootFS will be removed. Other files in /root and any RootHide Documents copy will be left untouched.")) {
            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {}
            CompatAlertAction(AppLocalized("Remove"), role: .destructive) {
                viewModel.removeMinisDevEnvironment()
            }
        }
    }

    // MARK: - MinisDev card
    //
    // [T-rootfs-ui-minisdev-card] Second device pass. The card used to say the
    // same failure twice — once as an orange section footer, once inside the
    // body — with a wall of grey caption paragraphs in between, and Files /
    // HTTPS / Download were `disabled` unless every prerequisite held, so on a
    // device where they did not the whole action area looked broken and
    // answered no tap at all.
    //
    // Now: one status line, ONE diagnostic summary that is not copied to a
    // second place, an action area that stays interactive and answers a
    // blocked tap with the reason, and the long reference details folded into
    // "Advanced". Only an operation in flight disables the controls.

    private var minisDevSection: some View {
        Section(header: Text(LKey("MinisDev Build Environment")),
                footer: VStack(alignment: .leading, spacing: 6) {
                     Text(AppLocalized("Imports environment.zip or MinisDevOfflineKit.tar.gz from Files. A ZIP is searched for the unique pinned kit archive; its SHA-256 is verified before deployment. The canonical build environment is Linux /root/MinisDev in this RootFS. A verified legacy RootHide Documents copy is detected to avoid duplicate deployment. RootFS Reset deletes the canonical copy; keep the original archive outside RootFS. The included SDK is for personal use; do not upload it publicly."))
                }, content: {
                    minisDevStatusRow

                    if let notice = viewModel.minisDevNotice {
                        Text(notice.message)
                            .font(.caption)
                            .foregroundColor(notice.tone.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let archiveName = viewModel.minisDevArchiveName {
                        Text(String(format: AppLocalized("Selected: %@"), archiveName))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }

                    // Actions. A prerequisite that does not hold is answered by
                    // the tap (the notice line above, plus a toast), never by a
                    // control that looks dead and says nothing.
                    Button {
                        beginMinisDevFileImport()
                    } label: {
                        Label(AppLocalized("Choose MinisDevOfflineKit.tar.gz from Files"),
                              systemImage: CompatSymbol.resolve("doc.badge.arrow.up"))
                    }
                    .disabled(minisDevControlsDisabled)

                    minisDevURLField

                    Button {
                        viewModel.downloadMinisDevFromURL()
                    } label: {
                        Label(AppLocalized("Download and Deploy"),
                              systemImage: CompatSymbol.resolve("arrow.down.circle"))
                    }
                    .disabled(minisDevControlsDisabled)

                    if viewModel.minisDevIsManaged {
                        CompatRoleButton(.destructive) {
                            beginMinisDevRemoval()
                        } label: {
                            Label(AppLocalized(Compat14LocalizationValue(viewModel.hasAnyRootHideMinisDevCopy ? "Remove RootFS MinisDev Copy" : "Remove MinisDev Environment")),
                                  systemImage: CompatSymbol.resolve("trash"))
                        }
                        .disabled(minisDevControlsDisabled)
                    }

                    if viewModel.isMinisDevOperation {
                        minisDevProgressRow
                    }

                    DisclosureGroup(isExpanded: $showMinisDevDetails) {
                        minisDevDetails
                    } label: {
                        Text(AppLocalized("Advanced"))
                            .font(.footnote)
                    }
        })
    }

    /// The card's one status line: field name above, state underneath, both
    /// left aligned so a long state wraps like prose instead of fighting a
    /// trailing column.
    private var minisDevStatusRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(AppLocalized("Status"))
                .font(.footnote)
            Text(viewModel.minisDevStateText)
                .font(.caption)
                .foregroundColor(viewModel.minisDevIsManaged ? .secondary : .orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Deploying from a URL is the alternative to a local archive, so the field
    /// is always editable and visibly a field (filled, rounded, monospaced);
    /// only an operation in flight locks it.
    private var minisDevURLField: some View {
        VStack(alignment: .leading, spacing: 5) {
            // URL is an acronym in every supported language. Keep it verbatim:
            // the existing catalog entry is intentionally "URL" for zh-Hans/
            // zh-Hant too, whereas MinisDevLocalizationTests requires Han
            // characters for every non-English AppLocalized call site.
            Text(verbatim: "URL")
                .font(.caption2)
                .foregroundColor(.secondary)
            TextField(AppLocalized("Authorized HTTPS URL to MinisDevOfflineKit.tar.gz"),
                      text: $viewModel.minisDevDownloadURL)
                .compat14TextInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.system(.footnote, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .compatBackground(Color(UIColor.tertiarySystemFill),
                                  in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .disabled(minisDevControlsDisabled)
        }
    }

    private var minisDevProgressRow: some View {
        HStack(spacing: 12) {
            if let fraction = viewModel.minisDevProgress {
                ProgressView(value: fraction)
                    .frame(maxWidth: 130)
            } else {
                ProgressView()
                    .compatControlSize(.small)
            }
            Text(viewModel.minisDevStatusMessage)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            CompatRoleButton(.cancel, AppLocalized("Cancel")) {
                viewModel.cancelMinisDevOperation()
            }
            .font(.caption)
        }
    }

    /// The reference detail the card used to spill as grey paragraphs. Folded
    /// here so the card opens with the diagnosis and the actions, while the
    /// read-only copy and host-tool notes stay one tap away.
    @ViewBuilder
    private var minisDevDetails: some View {
        if viewModel.hasBothMinisDevCopies {
            VStack(alignment: .leading, spacing: 2) {
                Text(AppLocalized("RootHide Documents"))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Text(viewModel.rootHideMinisDevStateText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(AppLocalized("The RootHide Documents copy is read-only. Only the canonical RootFS copy can be managed here."))
                .font(.caption2)
                .foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if viewModel.minisDevHasHiddenManaged || viewModel.minisDevHasLegacyRootHideCopy {
            Text(AppLocalized("A complete or verified legacy MinisDev environment already exists in RootHide Documents. This copy is read-only, and new deployment is blocked to avoid a duplicate."))
                .font(.caption2)
                .foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if viewModel.minisDevHasHiddenConflict {
            Text(AppLocalized("A MinisDev-named directory exists in RootHide Documents, but it is not a complete Minis-managed environment. It will not be overwritten or removed."))
                .font(.caption2)
                .foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if let reason = viewModel.minisDevRootHideUnavailableReason {
            Text(String(format: AppLocalized("Could not verify RootHide Documents; deployment is disabled: %@"), reason))
                .font(.caption2)
                .foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let missingTools = viewModel.minisDevMissingHostTools {
            if missingTools.isEmpty {
                Text(AppLocalized("Required device-side build tools were found during deployment. No deb packages were installed."))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(String(format: AppLocalized("Environment deployed, but these device-side dependencies are missing: %@. V1 may need the listed host tools; v2 bundles its Alpine compiler runtime but still needs native link/sign tools. root-mode/sudo is only needed if Run Device Commands as Root is enabled. The archive’s optional debs were not installed."),
                            missingTools.joined(separator: ", ")))
                    .font(.caption2)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if viewModel.minisDevIsManaged {
            Text(AppLocalized("Host-tool availability was not recorded for this deployment. Replace the environment to check it; no deb packages are installed automatically."))
                .font(.caption2)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Only an operation in flight locks the controls: every other
    /// prerequisite is reported by the tap itself, because a silently disabled
    /// row teaches the user nothing.
    private var minisDevControlsDisabled: Bool {
        viewModel.isProcessing || viewModel.isMinisDevOperation
    }

    private func beginMinisDevFileImport() {
        if let reason = viewModel.minisDevDeploymentUnavailableReason {
            presentMinisDevBlocker(reason)
            return
        }
        showMinisDevFileImporter = true
    }

    private func beginMinisDevRemoval() {
        if let reason = viewModel.minisDevUnavailableReason {
            presentMinisDevBlocker(reason)
            return
        }
        viewModel.showMinisDevRemoveConfirmation = true
    }

    /// Answer the tap: the card keeps the reason as its one diagnostic line,
    /// and a toast makes it visible without scrolling back up to it.
    private func presentMinisDevBlocker(_ reason: String) {
        viewModel.showMinisDevError(reason)
        MinisToast.show(reason, duration: 3.5)
    }
}

/// Bounded file download delegate for the pinned MinisDev tarball. URLSession
/// streams the response to disk, and an oversized Content-Length/body is
/// cancelled immediately instead of filling all remaining device storage.
private final class MinisDevArchiveDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let progress: (Int64, Int64) -> Void
    private let completion: (URL?, URLResponse?, Error?) -> Void
    private var stagedURL: URL?
    private var validationError: Error?

    init(progress: @escaping (Int64, Int64) -> Void,
         completion: @escaping (URL?, URLResponse?, Error?) -> Void) {
        self.progress = progress
        self.completion = completion
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > MinisDevEnvironmentInstaller.archiveByteCount
            || totalBytesWritten > MinisDevEnvironmentInstaller.archiveByteCount {
            validationError = MinisDevEnvironmentInstaller.InstallError.wrongSize(totalBytesWritten)
            downloadTask.cancel()
            return
        }
        progress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard request.url?.scheme?.lowercased() == "https" else {
            validationError = NSError(domain: "MinisDevDownload", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: AppLocalized("Refusing an HTTPS redirect to a non-HTTPS URL.")])
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: location.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? -1
            guard size == MinisDevEnvironmentInstaller.archiveByteCount else {
                validationError = MinisDevEnvironmentInstaller.InstallError.wrongSize(size)
                return
            }
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("MinisDev-download-\(UUID().uuidString).tar.gz")
            try FileManager.default.moveItem(at: location, to: destination)
            stagedURL = destination
        } catch {
            validationError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        completion(stagedURL, task.response, validationError ?? error)
        stagedURL = nil
    }
}

class RootfsManagementViewModel: ObservableObject {
    private static let backupPathDefaultsKey = "rootfsManagement.persistedBackupPath"
    @Published var isInstalled = false
    @Published var isProcessing = false
    @Published var statusMessage = ""
    @Published var resultMessage: String?
    @Published var lastOperationSuccess = false
    @Published var rootfsSize: Int64 = 0
    @Published var hasBackup = false
    @Published var showResetConfirmation = false
    @Published var showResetWithBackupConfirmation = false
    @Published var showMinisDevDeployConfirmation = false
    @Published var showMinisDevRemoveConfirmation = false
    @Published var minisDevDownloadURL = ""
    @Published private(set) var minisDevState: MinisDevEnvironmentInstaller.State = .absent
    @Published private(set) var minisDevArchiveName: String?
    @Published private(set) var minisDevStatusMessage = ""
    @Published private(set) var minisDevProgress: Double?
    @Published private(set) var minisDevOperationSucceeded = false
    @Published private(set) var isMinisDevOperation = false
    @Published private(set) var minisDevRootHideState: MinisDevEnvironmentInstaller.RootHideDocumentsState = .unavailable("")
    @Published private(set) var isCheckingMinisDevState = false

    private var backupURL: URL?
    private var pendingMinisDevArchiveURL: URL?
    private var minisDevDownloadTask: URLSessionDownloadTask?
    private var minisDevDownloadSession: URLSession?
    private var minisDevDownloadDelegate: MinisDevArchiveDownloadDelegate?
    private var minisDevShellHandle: DeviceShellProcessHandle?
    private var pendingArchiveIsTemporary = false
    private var minisDevImportCancelled = false
    private var refreshGeneration = UUID()

    var minisDevIsManaged: Bool {
        switch minisDevState {
        case .installed, .invalidManaged: return true
        default: return false
        }
    }

    var minisDevHasHiddenManaged: Bool {
        if case .installed = minisDevRootHideState { return true }
        return false
    }

    var minisDevHasHiddenConflict: Bool {
        if case .conflict = minisDevRootHideState { return true }
        return false
    }

    var minisDevRootHideUnavailableReason: String? {
        if case .unavailable(let reason) = minisDevRootHideState { return reason }
        return nil
    }

    var minisDevHasLegacyRootHideCopy: Bool {
        if case .legacy = minisDevRootHideState { return true }
        return false
    }

    var isBlockedByExistingRootHideCopy: Bool {
        switch minisDevRootHideState {
        case .installed, .legacy, .conflict, .unavailable: return true
        case .absent: return false
        }
    }

    var isRootHideTargetResolved: Bool {
        !isCheckingMinisDevState && {
            if case .unavailable = minisDevRootHideState { return false }
            return true
        }()
    }

    var hasAnyRootHideMinisDevCopy: Bool {
        switch minisDevRootHideState {
        case .installed, .legacy: return true
        case .conflict(let path, _): return path != nil
        case .unavailable, .absent: return false
        }
    }

    @Published private(set) var hasBothMinisDevCopies = false

    @MainActor
    var canDeployMinisDev: Bool {
        minisDevDeploymentUnavailableReason == nil
    }

    @MainActor
    var minisDevDeploymentUnavailableReason: String? {
        if isProcessing { return AppLocalized("Another RootFS operation is in progress. Wait for it to finish before importing or downloading an environment.") }
        if let reason = minisDevUnavailableReason { return reason }
        guard isInstalled else { return AppLocalized("RootFS is not installed. Install it first.") }
        if isCheckingMinisDevState { return AppLocalized("Checking RootHide Documents for an existing build environment…") }
        switch minisDevRootHideState {
        case .unavailable(let reason):
            return String(format: AppLocalized("Could not verify RootHide Documents; deployment is disabled: %@"), reason)
        case .installed, .legacy:
            return AppLocalized("A complete MinisDev environment already exists in RootHide Documents. New deployment is blocked to avoid a duplicate.")
        case .conflict(_, let reason):
            return String(format: AppLocalized("RootHide Documents copy needs manual review: %@"), reason)
        case .absent: return nil
        }
    }

    /// [T-rootfs-ui-minisdev-card] The ONE message the MinisDev card shows.
    ///
    /// The card used to print the same blocker twice (an orange footer line and
    /// another paragraph in the body) and then a chain of per-state grey
    /// paragraphs. Those states are mutually exclusive, so one value in
    /// priority order replaces all of them: the result or error of the last
    /// operation, the check in progress, an existing copy that must be reviewed
    /// by hand, and finally whatever blocks deployment right now. Pure
    /// presentation — no gating decision is taken here.
    struct MinisDevNotice {
        enum Tone {
            case success, warning, failure, info
            var color: Color {
                switch self {
                case .success: return .green
                case .warning: return .orange
                case .failure: return .red
                case .info: return .secondary
                }
            }
        }
        let message: String
        let tone: Tone
    }

    @MainActor
    var minisDevNotice: MinisDevNotice? {
        // An operation in flight owns that space: the progress row reports it.
        if isProcessing || isMinisDevOperation { return nil }
        if !minisDevStatusMessage.isEmpty {
            return MinisDevNotice(message: minisDevStatusMessage,
                                  tone: minisDevOperationSucceeded ? .success : .failure)
        }
        if isCheckingMinisDevState {
            return MinisDevNotice(message: AppLocalized("Checking RootHide Documents for an existing build environment…"),
                                  tone: .info)
        }
        if hasBothMinisDevCopies {
            return MinisDevNotice(message: AppLocalized("Both a RootFS-managed and RootHide Documents MinisDev environment are present. The RootHide Documents copy is read-only. No copy was changed."),
                                  tone: .warning)
        }
        if minisDevHasHiddenManaged || minisDevHasLegacyRootHideCopy {
            return MinisDevNotice(message: AppLocalized("A complete or verified legacy MinisDev environment already exists in RootHide Documents. This copy is read-only, and new deployment is blocked to avoid a duplicate."),
                                  tone: .warning)
        }
        if minisDevHasHiddenConflict {
            return MinisDevNotice(message: AppLocalized("A MinisDev-named directory exists in RootHide Documents, but it is not a complete Minis-managed environment. It will not be overwritten or removed."),
                                  tone: .warning)
        }
        if let reason = minisDevDeploymentUnavailableReason {
            return MinisDevNotice(message: reason, tone: .warning)
        }
        return nil
    }

    @MainActor
    var canRemoveMinisDev: Bool {
        minisDevUnavailableReason == nil
    }

    @MainActor
    var minisDevUnavailableReason: String? {
        guard DeviceEnvironmentInfo.current.kinds.contains(.roothide) else {
            return AppLocalized("MinisDev deployment requires the RootHide bootstrap and a detected RootHide environment.")
        }
        guard !RootfsManager.shared.didResetWhileBooted, !ISHKernel.shared.isBooted else {
            return AppLocalized("To deploy or remove this environment, relaunch Minis and open Rootfs Management before opening a chat; the Linux RootFS is already mounted in this process.")
        }
        guard SessionActivityTracker.shared.busySessions.isEmpty else {
            return AppLocalized("Stop all active sessions and terminals before changing the RootFS environment.")
        }
        return nil
    }

    var minisDevStateText: String {
        if hasBothMinisDevCopies {
            return AppLocalized("MinisDev exists in both RootFS and RootHide Documents; manual review required")
        }
        if minisDevHasHiddenConflict {
            if case .conflict(_, let reason) = minisDevRootHideState {
                return String(format: AppLocalized("RootHide Documents copy needs manual review: %@"), reason)
            }
        }
        if !minisDevIsManaged, case .installed(_, let digest) = minisDevRootHideState {
            return String(format: AppLocalized("Already deployed in RootHide Documents · %@"), digest)
        }
        if minisDevHasLegacyRootHideCopy {
            return AppLocalized("Legacy MinisDev detected in RootHide Documents (no Minis marker)")
        }
        if !minisDevIsManaged, case .conflict(_, let reason) = minisDevRootHideState {
            return String(format: AppLocalized("RootHide Documents copy needs manual review: %@"), reason)
        }
        switch minisDevState {
        case .absent: return AppLocalized("Not Deployed")
        case .installed(let digest): return String(format: AppLocalized("Deployed · %@"), digest)
        case .unmanagedConflict: return AppLocalized("Unmanaged /root/MinisDev — refusing to overwrite")
        case .invalidManaged(let reason): return String(format: AppLocalized("Managed environment needs repair: %@"), reason)
        }
    }

    var rootHideMinisDevStateText: String {
        switch minisDevRootHideState {
        case .unavailable(let reason): return String(format: AppLocalized("Could not verify RootHide Documents: %@"), reason)
        case .absent: return AppLocalized("Not present")
        case .installed(_, let digest): return String(format: AppLocalized("Managed copy · %@"), digest)
        case .legacy: return AppLocalized("Legacy copy · verified toolchain")
        case .conflict(_, let reason): return String(format: AppLocalized("Needs review: %@"), reason)
        }
    }

    var minisDevMissingHostTools: [String]? {
        MinisDevEnvironmentInstaller.missingHostTools()
    }

    var minisDevConfirmationTitle: String {
        minisDevIsManaged ? AppLocalized("Replace MinisDev Environment?") : AppLocalized("Deploy MinisDev Environment?")
    }

    var minisDevConfirmationMessage: String {
        // The selected/downloaded source archive already occupies app tmp by
        // the time this confirmation appears. Report *additional* space from
        // here forward; preflight before copying/downloading includes that
        // archive size separately.
        let required = MinisDevEnvironmentInstaller.innerTarByteCount
            + MinisDevEnvironmentInstaller.expandedTreeBytes
            + (minisDevIsManaged ? MinisDevEnvironmentInstaller.expandedTreeBytes : 0)
            + 128 * 1024 * 1024
        let free = ((try? FileManager.default.attributesOfFileSystem(
            forPath: RootfsManager.shared.dataPath.path)[.systemFreeSize]) as? NSNumber)?.int64Value ?? 0
        let requiredText = ByteCountFormatter.string(fromByteCount: required, countStyle: .file)
        let freeText = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        let digest = String(MinisDevEnvironmentInstaller.archiveSHA256.prefix(12))
        if minisDevIsManaged {
            return String(format: AppLocalized("Replace the managed environment with kit %@ at Linux /root/MinisDev? Estimated additional space: %@; available: %@. The previous managed version is retained temporarily for rollback. No .deb is installed."),
                          digest, requiredText, freeText)
        }
        return String(format: AppLocalized("Deploy kit %@ at Linux /root/MinisDev? Estimated additional space: %@; available: %@. This installs build tools only; no .deb is installed."),
                      digest, requiredText, freeText)
    }

    var rootfsPath: String {
        RootfsManager.shared.rootfsPath.path
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: rootfsSize, countStyle: .file)
    }

    func refresh() {
        let generation = UUID()
        refreshGeneration = generation
        isCheckingMinisDevState = true
        restorePersistedBackupIfAvailable()

        DispatchQueue.global(qos: .utility).async {
            let installed = RootfsManager.shared.isInstalled
            let canonicalState = installed ? MinisDevEnvironmentInstaller.state() : .absent
            let hiddenState = RootfsManager.minisDevRootHideDocumentsState()
            let rootfsSize = installed ? (try? RootfsManager.shared.getRootfsSize()) : nil
            let rootfsManaged: Bool
            switch canonicalState {
            case .installed, .invalidManaged: rootfsManaged = true
            case .absent, .unmanagedConflict: rootfsManaged = false
            }
            let hasHiddenCopy: Bool
            switch hiddenState {
            case .installed, .legacy: hasHiddenCopy = true
            case .conflict(let path, _): hasHiddenCopy = path != nil
            case .unavailable, .absent: hasHiddenCopy = false
            }

            DispatchQueue.main.async {
                guard self.refreshGeneration == generation else { return }
                self.isInstalled = installed
                self.minisDevState = canonicalState
                self.minisDevRootHideState = hiddenState
                self.hasBothMinisDevCopies = rootfsManaged && hasHiddenCopy
                if let rootfsSize { self.rootfsSize = rootfsSize }
                self.isCheckingMinisDevState = false
            }
        }
    }

    /// Local import accepts the outer environment ZIP or the inner gzip payload.
    /// File coordination stays around the provider read; ZIP member extraction
    /// is staged on disk before the installer validates the pinned digest.
    @MainActor
    func importMinisDevArchive(from url: URL) {
        if let reason = minisDevDeploymentUnavailableReason {
            showMinisDevError(reason)
            return
        }
        let suffix = url.pathExtension.lowercased()
        guard ["gz", "zip"].contains(suffix) else {
            showMinisDevError(AppLocalized("Choose environment.zip or the inner MinisDevOfflineKit.tar.gz file."))
            return
        }
        // Standard files are read directly into the final staged gzip. Mounted
        // paths need an extra coordinated snapshot before ZIP extraction.
        let mountedSourceCopies = MountedFolderCoordinator.isUnderMount(url) ? 2 : 0
        let selectedSourceSize = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value
            ?? MinisDevEnvironmentInstaller.archiveByteCount
        if !hasSpaceForArchiveAndDeployment(sourceCopies: mountedSourceCopies, sourceBytes: selectedSourceSize) {
            showMinisDevError(minisDevSpaceErrorText(sourceCopies: mountedSourceCopies, sourceBytes: selectedSourceSize))
            return
        }
        isProcessing = true
        isMinisDevOperation = true
        minisDevOperationSucceeded = false
        minisDevImportCancelled = false
        minisDevStatusMessage = AppLocalized("Copying selected archive from Files…")
        DispatchQueue.global(qos: .userInitiated).async {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let local = FileManager.default.temporaryDirectory
                .appendingPathComponent("MinisDev-import-\(UUID().uuidString).tar.gz")
            do {
                if MountedFolderCoordinator.isUnderMount(url) {
                    let source = FileManager.default.temporaryDirectory
                        .appendingPathComponent("MinisDev-source-\(UUID().uuidString).\(suffix)")
                    defer { try? FileManager.default.removeItem(at: source) }
                    try Self.copyPickedArchive(from: url, to: source)
                    _ = try RootfsManager.prepareMinisDevImportedArchive(from: source, to: local)
                } else {
                    var coordinatorError: NSError?
                    var copyError: Error?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges],
                                                   writingItemAt: local, options: .forReplacing,
                                                   error: &coordinatorError) { coordinatedSource, coordinatedDestination in
                        do {
                            _ = try RootfsManager.prepareMinisDevImportedArchive(from: coordinatedSource,
                                                                                 to: coordinatedDestination)
                        } catch { copyError = error }
                    }
                    if let coordinatorError { throw coordinatorError }
                    if let copyError { throw copyError }
                }
                DispatchQueue.main.async {
                    if self.minisDevImportCancelled {
                        self.minisDevImportCancelled = false
                        self.isProcessing = false
                        self.isMinisDevOperation = false
                        try? FileManager.default.removeItem(at: local)
                        self.showMinisDevError(AppLocalized("Import cancelled."))
                        return
                    }
                    self.isProcessing = false
                    self.isMinisDevOperation = false
                    self.beginMinisDevDeployment(localArchive: local, ownsArchive: true)
                }
            } catch {
                try? FileManager.default.removeItem(at: local)
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.isMinisDevOperation = false
                    self.minisDevImportCancelled = false
                    self.showMinisDevError(error.localizedDescription)
                }
            }
        }
    }

    /// Files/iCloud/third-party providers require coordinated reads so a cloud
    /// placeholder is materialized and the provider gets a consistent read
    /// window. Minis-mounted folders have an additional download/read wrapper.
    private static func copyPickedArchive(from source: URL, to destination: URL) throws {
        if MountedFolderCoordinator.isUnderMount(source) {
            try MountedFolderCoordinator.copy(from: source, to: destination)
            return
        }
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [.withoutChanges],
                                       writingItemAt: destination, options: .forReplacing,
                                       error: &coordinatorError) { coordinatedSource, coordinatedDestination in
            do {
                try FileManager.default.copyItem(at: coordinatedSource, to: coordinatedDestination)
            } catch {
                copyError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let copyError { throw copyError }
    }

    /// Download a direct HTTPS link to the inner `.tar.gz` archive. Do not put
    /// a GitHub PAT in this field; a public direct release URL or an authorized
    /// short-lived HTTPS URL is required. The pinned digest below is still the
    /// authority, not the host or its `.sha256` sidecar.
    @MainActor
    func downloadMinisDevFromURL() {
        if let reason = minisDevDeploymentUnavailableReason {
            showMinisDevError(reason)
            return
        }
        guard hasSpaceForArchiveAndDeployment(sourceCopies: 0, sourceBytes: 0) else {
            showMinisDevError(minisDevSpaceErrorText(sourceCopies: 0, sourceBytes: 0))
            return
        }
        let raw = minisDevDownloadURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https", url.host != nil else {
            showMinisDevError(AppLocalized("Enter a direct HTTPS link to MinisDevOfflineKit.tar.gz."))
            return
        }
        isProcessing = true
        isMinisDevOperation = true
        minisDevOperationSucceeded = false
        minisDevProgress = 0
        minisDevStatusMessage = AppLocalized("Downloading verified build environment…")

        // URLSession writes to a temporary file; this delegate cancels as soon
        // as the response exceeds the pinned size, preventing an arbitrary URL
        // from filling the app container before the final SHA check.
        let delegate = MinisDevArchiveDownloadDelegate { [weak self] written, expected in
            DispatchQueue.main.async {
                guard let self else { return }
                self.minisDevProgress = expected > 0 ? min(1, Double(written) / Double(expected)) : nil
            }
        } completion: { [weak self] location, response, error in
            guard let self else {
                if let location { try? FileManager.default.removeItem(at: location) }
                return
            }
            DispatchQueue.main.async {
                self.minisDevDownloadTask = nil
                self.minisDevDownloadSession?.invalidateAndCancel()
                self.minisDevDownloadSession = nil
                self.minisDevDownloadDelegate = nil
                self.minisDevProgress = nil
                guard error == nil,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      http.url?.scheme?.lowercased() == "https",
                      let location else {
                    if let location { try? FileManager.default.removeItem(at: location) }
                    self.isProcessing = false
                    self.isMinisDevOperation = false
                    if let urlError = error as? URLError, urlError.code == .cancelled {
                        self.showMinisDevError(AppLocalized("MinisDev download cancelled."))
                    } else {
                        self.showMinisDevError(error?.localizedDescription
                            ?? AppLocalized("The HTTPS download did not return a successful archive response."))
                    }
                    return
                }
                self.isProcessing = false
                self.isMinisDevOperation = false
                self.beginMinisDevDeployment(localArchive: location, ownsArchive: true)
            }
        }
        minisDevDownloadDelegate = delegate
        let delegateQueue = OperationQueue()
        delegateQueue.name = "com.openminis.minisdev-download"
        delegateQueue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: delegateQueue)
        minisDevDownloadSession = session
        let task = session.downloadTask(with: url)
        minisDevDownloadTask = task
        task.resume()
    }

    @MainActor
    private func beginMinisDevDeployment(localArchive: URL, ownsArchive: Bool) {
        guard !isProcessing else {
            if ownsArchive { try? FileManager.default.removeItem(at: localArchive) }
            return
        }
        minisDevArchiveName = localArchive.lastPathComponent
        pendingMinisDevArchiveURL = localArchive
        pendingArchiveIsTemporary = ownsArchive
        minisDevState = MinisDevEnvironmentInstaller.state()
        if isBlockedByExistingRootHideCopy {
            discardPendingMinisDevArchive()
            showMinisDevError(AppLocalized("A RootHide Documents MinisDev copy or conflict is present. Review or remove it explicitly before deployment."))
            return
        }
        guard isRootHideTargetResolved else {
            discardPendingMinisDevArchive()
            showMinisDevError(AppLocalized("The active RootHide Documents path could not be verified. Deployment is blocked to avoid a duplicate."))
            return
        }
        switch minisDevState {
        case .installed, .invalidManaged:
            showMinisDevDeployConfirmation = true
        case .unmanagedConflict:
            discardPendingMinisDevArchive()
            showMinisDevError(AppLocalized("An unmanaged /root/MinisDev folder already exists. It was not changed."))
        case .absent:
            if minisDevHasHiddenManaged {
                showMinisDevError(AppLocalized("A complete MinisDev environment is already installed in RootHide Documents. Remove it there first or keep using that environment; no duplicate deployment was started."))
            } else { showMinisDevDeployConfirmation = true }
        }
    }

    @MainActor
    func confirmMinisDevReplacement() {
        guard let archive = pendingMinisDevArchiveURL else { return }
        guard canDeployMinisDev else {
            showMinisDevError(AppLocalized("Stop active sessions and relaunch the app after a RootFS reset before changing the environment."))
            discardPendingMinisDevArchive()
            return
        }
        isProcessing = true
        isMinisDevOperation = true
        minisDevOperationSucceeded = false
        minisDevProgress = nil
        minisDevStatusMessage = AppLocalized("Verifying archive…")
        let replace = minisDevIsManaged
        let ownsArchive = pendingArchiveIsTemporary
        let shellHandle = DeviceShellProcessHandle()
        minisDevShellHandle = shellHandle
        DispatchQueue.global(qos: .userInitiated).async {
            defer { if ownsArchive { try? FileManager.default.removeItem(at: archive) } }
            do {
                try MinisDevEnvironmentInstaller.install(from: archive, replacingManaged: replace,
                    handle: shellHandle) { phase in
                    DispatchQueue.main.async { self.minisDevStatusMessage = phase }
                }
                DispatchQueue.main.async {
                    self.finishMinisDevOperation(success: true,
                        message: AppLocalized("MinisDev was deployed to Linux /root/MinisDev."))
                }
            } catch MinisDevEnvironmentInstaller.InstallError.currentAlreadyInstalled {
                DispatchQueue.main.async {
                    self.finishMinisDevOperation(success: true,
                        message: AppLocalized("This exact MinisDev environment is already deployed."))
                }
            } catch {
                DispatchQueue.main.async {
                    self.finishMinisDevOperation(success: false, message: error.localizedDescription)
                }
            }
        }
    }

    @MainActor
    func removeMinisDevEnvironment() {
        guard !isProcessing, canRemoveMinisDev else {
            showMinisDevError(AppLocalized("Stop active sessions and terminals before removing the environment."))
            return
        }
        isProcessing = true
        isMinisDevOperation = true
        minisDevOperationSucceeded = false
        minisDevStatusMessage = AppLocalized("Removing managed environment…")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try MinisDevEnvironmentInstaller.remove()
                DispatchQueue.main.async {
                    self.finishMinisDevOperation(success: true, message: AppLocalized("MinisDev environment removed."))
                }
            } catch {
                DispatchQueue.main.async {
                    self.finishMinisDevOperation(success: false, message: error.localizedDescription)
                }
            }
        }
    }

    func cancelMinisDevOperation() {
        if let minisDevDownloadTask {
            minisDevDownloadTask.cancel()
        } else if let minisDevShellHandle {
            minisDevShellHandle.cancel()
        } else {
            // FileProvider-coordinated copy cannot be interrupted safely in the
            // middle; mark it and discard its destination as soon as it returns.
            minisDevImportCancelled = true
        }
        minisDevStatusMessage = AppLocalized("Cancelling…")
    }

    func discardPendingMinisDevArchive() {
        guard let url = pendingMinisDevArchiveURL else { return }
        if pendingArchiveIsTemporary { try? FileManager.default.removeItem(at: url) }
        pendingMinisDevArchiveURL = nil
        pendingArchiveIsTemporary = false
        minisDevArchiveName = nil
    }

    func discardPendingMinisDevArchiveIfIdle() {
        guard !isProcessing else { return }
        discardPendingMinisDevArchive()
    }

    func showMinisDevError(_ message: String) {
        minisDevOperationSucceeded = false
        minisDevStatusMessage = message
    }

    private func finishMinisDevOperation(success: Bool, message: String) {
        isProcessing = false
        isMinisDevOperation = false
        minisDevShellHandle = nil
        minisDevDownloadTask = nil
        minisDevProgress = nil
        minisDevOperationSucceeded = success
        minisDevStatusMessage = message
        discardPendingMinisDevArchive()
        refresh()
    }

    private var availableMinisDevSpace: Int64 {
        ((try? FileManager.default.attributesOfFileSystem(
            forPath: RootfsManager.shared.dataPath.path)[.systemFreeSize]) as? NSNumber)?.int64Value ?? 0
    }

    private func requiredMinisDevSourceSpace(sourceCopies: Int, sourceBytes: Int64) -> Int64 {
        // `sourceCopies` is 0 for already coordinated Files/download staging
        // (the normalized gzip occupies one tmp copy), and 2 for a mounted
        // source requiring both a snapshot and a normalized gzip. Count the
        // selected archive's actual source size for mounted ZIP imports.
        MinisDevEnvironmentInstaller.archiveByteCount
            + (sourceCopies == 2 ? sourceBytes : 0)
            + MinisDevEnvironmentInstaller.innerTarByteCount
            + MinisDevEnvironmentInstaller.expandedTreeBytes
            + (minisDevIsManaged ? MinisDevEnvironmentInstaller.expandedTreeBytes : 0)
            + 128 * 1024 * 1024
    }

    private func hasSpaceForArchiveAndDeployment(sourceCopies: Int, sourceBytes: Int64) -> Bool {
        availableMinisDevSpace >= requiredMinisDevSourceSpace(sourceCopies: sourceCopies, sourceBytes: sourceBytes)
    }

    private func minisDevSpaceErrorText(sourceCopies: Int, sourceBytes: Int64) -> String {
        let free = ByteCountFormatter.string(fromByteCount: availableMinisDevSpace, countStyle: .file)
        let required = ByteCountFormatter.string(fromByteCount: requiredMinisDevSourceSpace(sourceCopies: sourceCopies, sourceBytes: sourceBytes), countStyle: .file)
        return String(format: AppLocalized("Not enough free space to stage and deploy the environment: need about %@, available %@. Free storage and try again."),
                      required, free)
    }

    func install() {
        isProcessing = true
        statusMessage = AppLocalized("Installing rootfs...")
        resultMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try RootfsManager.shared.installIfNeeded()

                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = true
                    self.resultMessage = "✅ " + AppLocalized("Rootfs installed successfully")
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = false
                    self.resultMessage = "❌ " + String(format: AppLocalized("Installation failed: %@"), error.localizedDescription)
                }
            }
        }
    }

    func resetRootfs(keepUserData: Bool) {
        isProcessing = true
        statusMessage = keepUserData ? AppLocalized("Backing up and resetting...") : AppLocalized("Resetting rootfs...")
        resultMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let backup = try RootfsManager.shared.reset(keepUserData: keepUserData)

                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = true
                    let previousBackup = self.backupURL
                    let persistedBackup = backup.flatMap { Self.persistBackupIfPossible($0) }
                    if let persistedBackup {
                        if let previousBackup, previousBackup.standardizedFileURL != persistedBackup.standardizedFileURL {
                            Self.removeBackupDirectory(containing: previousBackup)
                        }
                        self.backupURL = persistedBackup
                        self.hasBackup = true
                    } else if let backup {
                        if let previousBackup, Self.isRealDirectory(previousBackup) {
                            // Keep the previous verified persistent backup if
                            // this attempt could only create a temporary copy.
                            Self.removeBackupDirectory(containing: backup)
                            self.backupURL = previousBackup
                            self.hasBackup = true
                        } else {
                            self.backupURL = backup
                            self.hasBackup = true
                        }
                    } else {
                        // A previous verified backup remains available if this
                        // reset had no /root to snapshot; do not orphan/delete it.
                        self.hasBackup = self.backupURL.map(Self.isRealDirectory) ?? false
                    }

                    if keepUserData, persistedBackup != nil {
                        self.resultMessage = "✅ " + AppLocalized("Rootfs reset with backup created")
                    } else if keepUserData, backup != nil, previousBackup != nil, self.backupURL == previousBackup {
                        self.lastOperationSuccess = false
                        self.resultMessage = "❌ " + AppLocalized("Could not move the new backup to persistent storage. The previous backup remains available.")
                    } else if keepUserData, backup != nil {
                        self.resultMessage = "⚠️ " + AppLocalized("Could not move the backup to persistent storage. The temporary backup may be lost when the app exits.")
                    } else if keepUserData, self.hasBackup {
                        self.resultMessage = "✅ " + AppLocalized("No /root folder existed. The previously saved backup is still available.")
                    } else if keepUserData {
                        self.resultMessage = "✅ " + AppLocalized("Rootfs reset complete. No /root folder existed, so no backup was created.")
                    } else {
                        self.resultMessage = "✅ " + AppLocalized("Rootfs reset complete. Restart app to reinstall.")
                    }

                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = false
                    self.resultMessage = "❌ " + String(format: AppLocalized("Reset failed: %@"), error.localizedDescription)
                }
            }
        }
    }

    func restoreBackup() {
        guard let backupURL = backupURL else {
            resultMessage = "❌ " + AppLocalized("No backup available")
            return
        }

        isProcessing = true
        statusMessage = AppLocalized("Restoring user data...")
        resultMessage = nil

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let stagedRoot = backupURL
                try RootfsManager.shared.restoreUserData(from: stagedRoot)

                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = true
                    self.resultMessage = "✅ " + AppLocalized("User data restored successfully")
                    self.removePersistedBackup()
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.lastOperationSuccess = false
                    self.resultMessage = "❌ " + String(format: AppLocalized("Restore failed: %@"), error.localizedDescription)
                }
            }
        }
    }

    private func restorePersistedBackupIfAvailable() {
        guard let path = UserDefaults.standard.string(forKey: Self.backupPathDefaultsKey) else {
            hasBackup = backupURL.map(Self.isRealDirectory) ?? false
            return
        }
        let candidate = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].standardizedFileURL
        let support = appSupport.appendingPathComponent("RootfsBackups", isDirectory: true).standardizedFileURL
        let container = candidate.deletingLastPathComponent().standardizedFileURL
        guard candidate.lastPathComponent == "root",
              UUID(uuidString: container.lastPathComponent) != nil,
              container.deletingLastPathComponent().standardizedFileURL == support,
              Self.isRealDirectory(appSupport), Self.isRealDirectory(support),
              Self.isRealDirectory(container), Self.isRealDirectory(candidate) else {
            UserDefaults.standard.removeObject(forKey: Self.backupPathDefaultsKey)
            backupURL = nil
            hasBackup = false
            return
        }
        backupURL = candidate
        hasBackup = true
    }

    private static func persistBackupIfPossible(_ backupRoot: URL) -> URL? {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].standardizedFileURL
        let support = appSupport.appendingPathComponent("RootfsBackups", isDirectory: true).standardizedFileURL
        let destination = support.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: appSupport, withIntermediateDirectories: true)
            try fm.createDirectory(at: support, withIntermediateDirectories: true)
            guard Self.isRealDirectory(appSupport), Self.isRealDirectory(support),
                  Self.isRealDirectory(backupRoot), backupRoot.lastPathComponent == "root" else { return nil }
            try fm.moveItem(at: backupRoot.deletingLastPathComponent(), to: destination)
            let root = destination.appendingPathComponent("root", isDirectory: true).standardizedFileURL
            guard Self.isRealDirectory(destination), Self.isRealDirectory(root) else {
                try? fm.removeItem(at: destination)
                return nil
            }
            UserDefaults.standard.set(root.path, forKey: backupPathDefaultsKey)
            return root
        } catch {
            return nil
        }
    }

    private func removePersistedBackup() {
        if let backupURL { Self.removeBackupDirectory(containing: backupURL) }
        backupURL = nil
        hasBackup = false
        UserDefaults.standard.removeObject(forKey: Self.backupPathDefaultsKey)
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
    }

    private static func removeBackupDirectory(containing root: URL) {
        guard isRealDirectory(root), root.lastPathComponent == "root" else { return }
        let parent = root.deletingLastPathComponent().standardizedFileURL
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].standardizedFileURL
        let support = appSupport.appendingPathComponent("RootfsBackups", isDirectory: true).standardizedFileURL
        let isPersistentBackup = UUID(uuidString: parent.lastPathComponent) != nil
            && parent.deletingLastPathComponent().standardizedFileURL == support
            && isRealDirectory(appSupport) && isRealDirectory(support)
        let temporary = fm.temporaryDirectory.standardizedFileURL
        let isLegacyTemporaryBackup = parent.lastPathComponent.hasPrefix("rootfs-backup-")
            && parent.deletingLastPathComponent().standardizedFileURL == temporary
        if isPersistentBackup || isLegacyTemporaryBackup {
            try? FileManager.default.removeItem(at: parent)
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
            Picker(AppLocalized("DNS Mode"), selection: Binding(get: { mode }, set: { setMode($0) })) {
                Text(AppLocalized("Auto")).tag(ContainerDnsSettings.Mode.auto)
                Text(AppLocalized("Custom")).tag(ContainerDnsSettings.Mode.custom)
            }
            if mode == .custom {
                TextField(AppLocalized("One IPv4 or IPv6 address per line"), text: $draft)
                    .lineLimit(6)
                    .font(.system(.body, design: .monospaced))
                    .compat14TextInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.numbersAndPunctuation)
                if !parsed.invalid.isEmpty {
                    Text(String(format: AppLocalized("Not a valid IPv4 or IPv6 address: %@"), parsed.invalid.joined(separator: ", ")))
                        .font(.caption)
                        .foregroundColor(.red)
                } else if parsed.servers.isEmpty {
                    Text(AppLocalized("Enter at least one DNS server. Until then the system DNS is used."))
                        .font(.caption)
                        .foregroundColor(.orange)
                }
                Button(AppLocalized("Save DNS Servers")) { save() }
                    .disabled(!parsed.invalid.isEmpty || parsed.servers.isEmpty || !draftChanged)
            }
            if !inUse.isEmpty {
                CompatLabeledContent("In Use", value: inUse.joined(separator: "\n"))
                    .font(.system(.footnote, design: .monospaced))
            }
        } header: {
            Text(AppLocalized("Container Network"))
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
