//
//  RootfsManagementView.swift
//  MinisApp
//
//  UI for managing rootfs (reset, backup, restore)
//

import SwiftUI
import UniformTypeIdentifiers

struct RootfsManagementView: View {
    @StateObject private var viewModel = RootfsManagementViewModel()
    @ObservedObject private var deviceEnvironment = DeviceEnvironmentObserver.shared
    @State private var showFileBrowser = false
    @State private var showMinisDevFileImporter = false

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

            // [T-minisdev-rootfs-install] Independent from AOJIT: this is a
            // personal device-side Theos/SDK environment, not an Alpine package
            // manager and not an AOT switch.
            if viewModel.isInstalled || viewModel.isMinisDevOperation {
                minisDevSection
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
                    .disabled(viewModel.isProcessing || ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted)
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
                    .disabled(viewModel.isProcessing || ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted)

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
                    .disabled(viewModel.isProcessing || ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted)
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
                    .disabled(viewModel.isProcessing || !viewModel.isInstalled
                              || ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted)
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
            message: AppLocalized("This copies /root to temporary app storage, then resets RootFS. The backup is only tracked in this app process and may be lost after a force-quit or relaunch; save important data elsewhere first. If iSH has been opened, relaunch Minis and reset before opening a chat or terminal.")) {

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
        .fileImporter(isPresented: $showMinisDevFileImporter,
                      allowedContentTypes: [.gzip],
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
                     message: AppLocalized("Only the Minis-managed /root/MinisDev directory will be removed. Other files in /root will be left untouched.")) {
            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {}
            CompatAlertAction(AppLocalized("Remove"), role: .destructive) {
                viewModel.removeMinisDevEnvironment()
            }
        }
    }

    private var minisDevSection: some View {
        Section(header: Text(LKey("MinisDev Build Environment")),
                footer: VStack(alignment: .leading, spacing: 6) {
                    Text(AppLocalized("Installs only to Linux /root/MinisDev inside this RootFS. It never installs the .deb output. The archive is SHA-256 verified. RootFS Reset deletes this environment; keep your verified archive outside the RootFS and redeploy after reset. Do not rely on the temporary in-app /root backup surviving a force-quit or restart. Open environment.zip in Files and select the inner MinisDevOfflineKit.tar.gz. The included SDK is for personal use; do not upload it publicly."))
                    if let reason = viewModel.minisDevUnavailableReason {
                        Text(reason).foregroundColor(.orange)
                    }
                }, content: {
                    if !deviceEnvironment.info.kinds.contains(.roothide) {
                        Text(AppLocalized("This environment requires RootHide; deployment is disabled on this device."))
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                    HStack {
                        Text(AppLocalized("Status"))
                        Spacer()
                        Text(viewModel.minisDevStateText)
                            .foregroundColor(viewModel.minisDevIsManaged ? .secondary : .orange)
                    }

                    if let archiveName = viewModel.minisDevArchiveName {
                        Text(String(format: AppLocalized("Selected: %@"), archiveName))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }

                    Button {
                        showMinisDevFileImporter = true
                    } label: {
                        Label(AppLocalized("Choose MinisDevOfflineKit.tar.gz from Files"),
                              systemImage: CompatSymbol.resolve("doc.badge.arrow.up"))
                    }
                    .disabled(viewModel.isProcessing || !viewModel.canDeployMinisDev)

                    TextField(AppLocalized("Authorized HTTPS URL to MinisDevOfflineKit.tar.gz"),
                              text: $viewModel.minisDevDownloadURL)
                        .compat14TextInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .disabled(viewModel.isProcessing)

                    Button {
                        viewModel.downloadMinisDevFromURL()
                    } label: {
                        Label(AppLocalized("Download and Deploy"),
                              systemImage: CompatSymbol.resolve("arrow.down.circle"))
                    }
                    .disabled(viewModel.isProcessing || !viewModel.canDeployMinisDev
                              || viewModel.minisDevDownloadURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if viewModel.minisDevIsManaged {
                        CompatRoleButton(.destructive) {
                            viewModel.showMinisDevRemoveConfirmation = true
                        } label: {
                            Label(AppLocalized("Remove MinisDev Environment"),
                                  systemImage: CompatSymbol.resolve("trash"))
                        }
                        .disabled(viewModel.isProcessing || !viewModel.canDeployMinisDev)
                    }

                    if let missingTools = viewModel.minisDevMissingHostTools {
                        if missingTools.isEmpty {
                            Text(AppLocalized("Required device-side build tools were found during deployment. No deb packages were installed."))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            Text(String(format: AppLocalized("Environment deployed, but these device-side dependencies are missing: %@. V1 may need the listed host tools; v2 bundles its Alpine compiler runtime but still needs native link/sign tools. root-mode/sudo is only needed if Run Device Commands as Root is enabled. The archive’s optional debs were not installed."),
                                        missingTools.joined(separator: ", ")))
                                .font(.caption)
                                .foregroundColor(.orange)
                        }
                    } else if viewModel.minisDevIsManaged {
                        Text(AppLocalized("Host-tool availability was not recorded for this deployment. Replace the environment to check it; no deb packages are installed automatically."))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    if viewModel.isMinisDevOperation {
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
                    } else if !viewModel.minisDevStatusMessage.isEmpty {
                        Text(viewModel.minisDevStatusMessage)
                            .font(.caption)
                            .foregroundColor(viewModel.minisDevOperationSucceeded ? .green : .red)
                    }
        })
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

    private var backupURL: URL?
    private var pendingMinisDevArchiveURL: URL?
    private var minisDevDownloadTask: URLSessionDownloadTask?
    private var minisDevDownloadSession: URLSession?
    private var minisDevDownloadDelegate: MinisDevArchiveDownloadDelegate?
    private var minisDevShellHandle: DeviceShellProcessHandle?
    private var pendingArchiveIsTemporary = false
    private var minisDevImportCancelled = false

    var minisDevIsManaged: Bool {
        switch minisDevState {
        case .installed, .invalidManaged: return true
        default: return false
        }
    }

    @MainActor
    var canDeployMinisDev: Bool {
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
        switch minisDevState {
        case .absent: return AppLocalized("Not Deployed")
        case .installed(let digest): return String(format: AppLocalized("Deployed · %@"), digest)
        case .unmanagedConflict: return AppLocalized("Unmanaged /root/MinisDev — refusing to overwrite")
        case .invalidManaged(let reason): return String(format: AppLocalized("Managed environment needs repair: %@"), reason)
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
        isInstalled = RootfsManager.shared.isInstalled
        minisDevState = isInstalled ? MinisDevEnvironmentInstaller.state() : .absent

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

    /// Local import accepts the inner MinisDevOfflineKit.tar.gz. The user can
    /// tap environment.zip in Files first; the Files app expands that outer
    /// wrapper without Minis needing to hold the 424 MB ZIP and its decompressed
    /// copy in RAM.
    func importMinisDevArchive(from url: URL) {
        guard !isProcessing else { return }
        guard url.pathExtension.lowercased() == "gz" else {
            showMinisDevError(AppLocalized("Open environment.zip in Files first, then choose the inner MinisDevOfflineKit.tar.gz."))
            return
        }
        guard hasSpaceForArchiveAndDeployment else {
            showMinisDevError(minisDevSpaceErrorText)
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
                try Self.copyPickedArchive(from: url, to: local)
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.isMinisDevOperation = false
                    if self.minisDevImportCancelled {
                        self.minisDevImportCancelled = false
                        try? FileManager.default.removeItem(at: local)
                        self.showMinisDevError(AppLocalized("Import cancelled."))
                        return
                    }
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
    func downloadMinisDevFromURL() {
        guard !isProcessing else { return }
        guard hasSpaceForArchiveAndDeployment else {
            showMinisDevError(minisDevSpaceErrorText)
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
        switch minisDevState {
        case .installed, .invalidManaged:
            showMinisDevDeployConfirmation = true
        case .unmanagedConflict:
            discardPendingMinisDevArchive()
            showMinisDevError(AppLocalized("An unmanaged /root/MinisDev folder already exists. It was not changed."))
        case .absent:
            showMinisDevDeployConfirmation = true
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
        guard !isProcessing, canDeployMinisDev else {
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

    private var requiredMinisDevSourceSpace: Int64 {
        MinisDevEnvironmentInstaller.archiveByteCount
            + MinisDevEnvironmentInstaller.innerTarByteCount
            + MinisDevEnvironmentInstaller.expandedTreeBytes
            + (minisDevIsManaged ? MinisDevEnvironmentInstaller.expandedTreeBytes : 0)
            + 128 * 1024 * 1024
    }

    private var hasSpaceForArchiveAndDeployment: Bool {
        availableMinisDevSpace >= requiredMinisDevSourceSpace
    }

    private var minisDevSpaceErrorText: String {
        let free = ByteCountFormatter.string(fromByteCount: availableMinisDevSpace, countStyle: .file)
        let required = ByteCountFormatter.string(fromByteCount: requiredMinisDevSourceSpace, countStyle: .file)
        return String(format: AppLocalized("Not enough free space to stage and deploy the environment: need about %@, available %@. Free storage and try again."),
                      required, free)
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
