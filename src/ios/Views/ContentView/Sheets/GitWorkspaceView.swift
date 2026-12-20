//
//  GitWorkspaceView.swift
//  Minis - home screen (session list, navigation, settings entry)
//
//  [T-git-workspace] "Git Workspace": the git repositories the user keeps in
//  the Linux (iSH) environment.
//
//  - Repository list: scanned from the HOST side (no shell needed), two
//    levels deep under /var/minis/workspace and /var/mobile/Documents. The
//    guest path /x lives at RootfsManager.shared.dataPath/x. The current
//    branch is read straight from `.git/HEAD`.
//  - Repository detail: `git status --short`, `git log --oneline -20`,
//    per-file `git diff`, Commit all / Pull / Push. Commands run through
//    `ISHExecutionCoordinator.shared.execute` (the same non-UI entry point
//    MCPStore.refreshTools uses), so no chat view model is involved.
//  - GitHub token: kept in the iOS Keychain (service "minis.git.github") and
//    handed to git for https://github.com/ remotes only, through
//    GIT_CONFIG_* environment assignments inside the shell script (fed over
//    stdin), so it is never written to a file, never part of git's argv and
//    never logged.
//
//  Map of the ContentView files: ContentView/ContentView.swift.
//

import SwiftUI
import UIKit
import Security

// MARK: - Repository model  [T-git-workspace]

struct GitWorkspaceRepo: Identifiable, Hashable {
    /// Guest path, unique per repository.
    var id: String { guestPath }
    let name: String
    /// Path inside Linux, e.g. /var/minis/workspace/myapp.
    let guestPath: String
    /// The same folder on the iOS side (under RootfsManager.dataPath).
    let hostURL: URL
    /// Current branch from .git/HEAD; nil when HEAD could not be read.
    let branch: String?
    /// Session whose fs_context the shell runs in, so per-session paths
    /// (/var/minis/workspace) resolve to the folder that was scanned.
    let sessionId: String
}

// MARK: - Disk access (no shell)  [T-git-workspace]

enum GitWorkspaceDisk {
    /// Guest roots scanned for repositories.
    static let guestRoots = ["/var/minis/workspace", "/var/mobile/Documents"]

    static func hostURL(forGuest guestPath: String) -> URL {
        RootfsManager.shared.dataPath.appendingPathComponent(String(guestPath.dropFirst()))
    }

    /// True when Linux has a git binary.
    static var isGitInstalled: Bool {
        FileManager.default.fileExists(atPath: hostURL(forGuest: "/usr/bin/git").path)
    }

    /// The chat session whose workspace is currently linked at
    /// dataPath/var/minis/workspace (a symlink to
    /// Library/MinisChat/minis/<sid>/workspace). /var/minis/workspace is routed
    /// per session inside Linux, so commands must run in that session's
    /// fs_context to see the same files the list was built from. Falls back
    /// to a dedicated synthetic session (like MCPStore's "mcp-settings").
    static func linkedSessionId() -> String {
        let fallback = "git-workspace"
        let link = hostURL(forGuest: "/var/minis/workspace")
        let resolved = link.resolvingSymlinksInPath().standardized.path
        let base = AIChatViewModel.minisPersistentBase.resolvingSymlinksInPath().standardized.path
        guard resolved.hasPrefix(base + "/") else { return fallback }
        let tail = resolved.dropFirst(base.count + 1).split(separator: "/")
        guard tail.count == 2, tail[1] == "workspace", !tail[0].isEmpty else { return fallback }
        return String(tail[0])
    }

    /// Scan both roots two levels deep for folders that contain `.git`.
    static func scanRepositories() -> [GitWorkspaceRepo] {
        let fm = FileManager.default
        let sid = linkedSessionId()
        var result: [GitWorkspaceRepo] = []

        func isDirectory(_ url: URL) -> Bool {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
        func hasGit(_ url: URL) -> Bool {
            fm.fileExists(atPath: url.appendingPathComponent(".git").path)
        }
        func subfolders(_ url: URL) -> [String] {
            guard let names = try? fm.contentsOfDirectory(atPath: url.path) else { return [] }
            return names
                .filter { !$0.hasPrefix(".") && isDirectory(url.appendingPathComponent($0)) }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        func add(_ host: URL, guest: String, name: String) {
            result.append(GitWorkspaceRepo(name: name,
                                           guestPath: guest,
                                           hostURL: host,
                                           branch: currentBranch(repoHost: host),
                                           sessionId: sid))
        }

        for guestRoot in guestRoots {
            // Resolve the root symlink (workspace -> session dir,
            // var/mobile -> /private/var/mobile) before listing it.
            let root = hostURL(forGuest: guestRoot).resolvingSymlinksInPath()
            guard isDirectory(root) else { continue }
            for child in subfolders(root) {
                let childHost = root.appendingPathComponent(child)
                let childGuest = guestRoot + "/" + child
                if hasGit(childHost) {
                    add(childHost, guest: childGuest, name: child)
                    continue
                }
                for grandchild in subfolders(childHost) {
                    let host = childHost.appendingPathComponent(grandchild)
                    if hasGit(host) {
                        add(host, guest: childGuest + "/" + grandchild, name: grandchild)
                    }
                }
            }
        }
        return result
    }

    /// Current branch read from .git/HEAD (follows a `gitdir:` file for
    /// worktrees and submodules). Detached HEAD shows the short hash.
    static func currentBranch(repoHost: URL) -> String? {
        let fm = FileManager.default
        var gitDir = repoHost.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: gitDir.path, isDirectory: &isDir) else { return nil }
        if !isDir.boolValue {
            guard let text = try? String(contentsOf: gitDir, encoding: .utf8),
                  let first = text.split(separator: "\n").first,
                  first.hasPrefix("gitdir:") else { return nil }
            let target = first.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            if target.hasPrefix("/") {
                gitDir = hostURL(forGuest: target)
            } else {
                gitDir = repoHost.appendingPathComponent(target)
            }
        }
        guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) else {
            return nil
        }
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("ref:") {
            var ref = trimmed.dropFirst(4).trimmingCharacters(in: .whitespaces)
            if ref.hasPrefix("refs/heads/") { ref = String(ref.dropFirst("refs/heads/".count)) }
            return ref.isEmpty ? nil : ref
        }
        guard !trimmed.isEmpty else { return nil }
        return AppLocalized("Detached HEAD") + " " + String(trimmed.prefix(7))
    }
}

// MARK: - GitHub token in the Keychain  [T-git-workspace]

enum GitHubTokenKeychain {
    private static let service = "minis.git.github"
    private static let account = "token"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else { return nil }
        return token
    }

    static var hasToken: Bool { load() != nil }

    @discardableResult
    static func save(_ token: String) -> Bool {
        let data = Data(token.utf8)
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(baseQuery as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            for (key, value) in attrs { add[key] = value }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status == errSecSuccess
    }

    static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

// MARK: - Shell runner  [T-git-workspace]

enum GitWorkspaceShell {
    struct Output {
        let text: String
        let exitCode: Int
        var succeeded: Bool { exitCode == 0 }
    }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// `git` with options every call needs: repos under /var/mobile belong to
    /// the device user, not Linux root, so git's ownership check must not
    /// refuse them; paths stay unescaped and output uncolored for parsing.
    static let git = "git -c safe.directory='*' -c core.quotepath=off -c color.ui=never"

    /// Run `command` in Linux through the execution coordinator. Never logs
    /// the command (it may carry the token assignment).
    static func run(_ command: String, sessionId: String, timeout: TimeInterval) async -> Output {
        guard ISHKernel.shared.isBooted else {
            return Output(text: AppLocalized("The Shell Container is not running yet. Open the terminal once, then try again."),
                          exitCode: -1)
        }
        do {
            let result = try await ISHExecutionCoordinator.shared.execute(
                sessionId: sessionId,
                command: command,
                timeout: timeout,
                lineCallback: { _ in },
                partialCallback: { _ in },
                pidCallback: { _ in }
            )
            return Output(text: clean(result.output, exitCode: result.exitCode), exitCode: result.exitCode)
        } catch {
            return Output(text: error.localizedDescription, exitCode: -1)
        }
    }

    /// Drop the coordinator's model-facing annotations from the output.
    private static func clean(_ output: String, exitCode: Int) -> String {
        if output == "(command completed with no output)" { return "" }
        var text = output
        let marker = "(exit code: \(exitCode))"
        if text.hasSuffix(marker) {
            text = String(text.dropLast(marker.count))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Environment assignments that hand the token to git for
    /// https://github.com/ URLs only (URL-scoped http.<url>.extraHeader), with
    /// any stored credential helper disabled. Returned as a shell prefix; the
    /// script travels over stdin, so the token is not in any argv.
    static func credentialPrefix() -> String {
        var prefix = "GIT_TERMINAL_PROMPT=0 "
        guard let token = GitHubTokenKeychain.load() else { return prefix }
        let basic = Data("x-access-token:\(token)".utf8).base64EncodedString()
        prefix += "GIT_CONFIG_COUNT=2 "
            + "GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0= "
            + "GIT_CONFIG_KEY_1=http.https://github.com/.extraHeader "
            + "GIT_CONFIG_VALUE_1=" + quote("Authorization: Basic " + basic) + " "
        return prefix
    }
}

// MARK: - Root view  [T-git-workspace]

@MainActor
final class GitWorkspaceListModel: ObservableObject {
    @Published var repos: [GitWorkspaceRepo] = []
    @Published var isScanning = false
    @Published var hasToken = false

    func reload() {
        refreshTokenState()
        guard !isScanning else { return }
        isScanning = true
        Task.detached(priority: .userInitiated) {
            let found = GitWorkspaceDisk.scanRepositories()
            await MainActor.run {
                self.repos = found
                self.isScanning = false
            }
        }
    }

    func refreshTokenState() {
        let now = GitHubTokenKeychain.hasToken
        if now != hasToken { hasToken = now }
    }
}

/// Git Workspace screen. `GitWorkspaceView()` presents it as a sheet with its
/// own navigation stack and a Done button; pass `embedsNavigation: false` to
/// push it onto an existing navigation stack instead.
struct GitWorkspaceView: View {
    private let embedsNavigation: Bool
    @StateObject private var model = GitWorkspaceListModel()
    @State private var didLoad = false
    @Environment(\.presentationMode) private var presentationMode

    init(embedsNavigation: Bool = true) {
        self.embedsNavigation = embedsNavigation
    }

    var body: some View {
        if embedsNavigation {
            CompatNavigationStack {
                content
            }
        } else {
            content
        }
    }

    private var content: some View {
        List {
            Section(header: Text(AppLocalized("Credentials"))) {
                NavigationLink {
                    GitHubTokenView(onChange: { model.refreshTokenState() })
                } label: {
                    HStack {
                        Label(AppLocalized("GitHub Token"), systemImage: CompatSymbol.resolve("key.fill"))
                        Spacer()
                        Text(model.hasToken ? AppLocalized("Saved") : AppLocalized("Not set"))
                            .foregroundColor(.secondary)
                    }
                }
            }

            Section(header: Text(AppLocalized("Git Repositories")),
                    footer: Text(AppLocalized("Folders with a .git directory in /var/minis/workspace and /var/mobile/Documents, up to two levels deep."))) {
                if model.repos.isEmpty {
                    if model.isScanning {
                        HStack {
                            ProgressView()
                            Text(AppLocalized("Scanning…"))
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Text(AppLocalized("No Git repositories found."))
                            .foregroundColor(.secondary)
                    }
                } else {
                    ForEach(model.repos) { repo in
                        CompatValueNavigationLink(value: repo,
                                                   destination: { GitRepositoryDetailView(repo: repo) },
                                                   label: {
                            GitRepoRow(repo: repo)
                        })
                    }
                }
            }
        }
        .compatInsetGroupedList()
        .navigationTitle(AppLocalized("Git Workspace"))
        .compatNavigationDestination(for: GitWorkspaceRepo.self) { repo in
            GitRepositoryDetailView(repo: repo)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if embedsNavigation {
                    Button(AppLocalized("Done")) {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    model.reload()
                } label: {
                    Image(systemName: CompatSymbol.resolve("arrow.clockwise"))
                }
                .disabled(model.isScanning)
            }
        }
        .onAppear {
            // [T-list-onappear-once] Scan once per visit; the token row is
            // cheap and only republishes when it changed.
            model.refreshTokenState()
            guard !didLoad else { return }
            didLoad = true
            model.reload()
        }
    }
}

private struct GitRepoRow: View {
    let repo: GitWorkspaceRepo

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: CompatSymbol.resolve("folder.fill"))
                    .foregroundColor(.accentColor)
                Text(repo.name)
                    .font(.headline)
                    .lineLimit(1)
            }
            Text(repo.guestPath)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
            HStack(spacing: 4) {
                Image(systemName: CompatSymbol.resolve("arrow.triangle.branch"))
                Text(repo.branch ?? AppLocalized("Unknown branch"))
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundColor(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Repository detail  [T-git-workspace]

struct GitStatusEntry: Identifiable, Hashable {
    var id: String { code + path }
    /// Two-letter `git status --short` code, e.g. " M", "A ", "??".
    let code: String
    let path: String
    var isUntracked: Bool { code == "??" }
}

@MainActor
final class GitRepositoryModel: ObservableObject {
    let repo: GitWorkspaceRepo
    /// The old initializer read the rootfs path synchronously. The first probe
    /// now runs from refresh(), after this detail is actually presented.
    @Published var gitInstalled = false
    @Published var branch: String?
    @Published var status: [GitStatusEntry] = []
    @Published var commits: [String] = []
    @Published var statusError: String?
    @Published var isLoading = false
    /// Name of the action running now (Pull, Push, …); nil when idle.
    @Published var runningAction: String?
    @Published var lastOutput: String?
    @Published var lastOutputFailed = false

    init(repo: GitWorkspaceRepo) {
        self.repo = repo
        self.branch = repo.branch
    }

    var isBusy: Bool { isLoading || runningAction != nil }

    private var cd: String { "cd " + GitWorkspaceShell.quote(repo.guestPath) + " && " }

    func refresh() {
        gitInstalled = GitWorkspaceDisk.isGitInstalled
        let host = repo.hostURL
        Task.detached(priority: .userInitiated) {
            let b = GitWorkspaceDisk.currentBranch(repoHost: host)
            await MainActor.run { self.branch = b }
        }
        guard gitInstalled, !isLoading else { return }
        isLoading = true
        let git = GitWorkspaceShell.git
        let sid = repo.sessionId
        let statusCmd = cd + git + " status --short 2>&1"
        let logCmd = cd + git + " log --oneline -20 2>&1"
        Task {
            let statusOut = await GitWorkspaceShell.run(statusCmd, sessionId: sid, timeout: 120)
            let logOut = await GitWorkspaceShell.run(logCmd, sessionId: sid, timeout: 120)
            if statusOut.succeeded {
                self.status = Self.parseStatus(statusOut.text)
                self.statusError = nil
            } else {
                self.status = []
                self.statusError = statusOut.text
            }
            // A repository without commits makes `git log` fail; show no
            // commits rather than the error.
            self.commits = logOut.succeeded
                ? logOut.text.split(separator: "\n").map(String.init)
                : []
            self.isLoading = false
        }
    }

    nonisolated static func parseStatus(_ text: String) -> [GitStatusEntry] {
        text.split(separator: "\n").compactMap { raw in
            let line = String(raw)
            guard line.count > 3 else { return nil }
            let code = String(line.prefix(2))
            var path = String(line.dropFirst(3))
            // Renames: "R  old -> new" — the new path is the one on disk.
            if let range = path.range(of: " -> ") {
                path = String(path[range.upperBound...])
            }
            if path.count >= 2, path.hasPrefix("\""), path.hasSuffix("\"") {
                path = String(path.dropFirst().dropLast())
            }
            return GitStatusEntry(code: code, path: path)
        }
    }

    func commitAll(message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastOutput = AppLocalized("Enter a commit message.")
            lastOutputFailed = true
            return
        }
        let git = GitWorkspaceShell.git
        perform(AppLocalized("Commit"),
                cd + git + " add -A 2>&1 && " + git + " commit -m " + GitWorkspaceShell.quote(trimmed) + " 2>&1",
                timeout: 300)
    }

    func pull() {
        perform(AppLocalized("Pull"),
                cd + GitWorkspaceShell.credentialPrefix() + GitWorkspaceShell.git
                    + " -c credential.helper= pull --ff-only 2>&1",
                timeout: 600)
    }

    func push() {
        perform(AppLocalized("Push"),
                cd + GitWorkspaceShell.credentialPrefix() + GitWorkspaceShell.git
                    + " -c credential.helper= push 2>&1",
                timeout: 600)
    }

    func installGit() {
        perform(AppLocalized("Install Git"), "apk add git 2>&1", timeout: 900)
    }

    private func perform(_ name: String, _ command: String, timeout: TimeInterval) {
        guard runningAction == nil else { return }
        runningAction = name
        let sid = repo.sessionId
        Task {
            let out = await GitWorkspaceShell.run(command, sessionId: sid, timeout: timeout)
            self.lastOutput = out.text.isEmpty
                ? (out.succeeded ? AppLocalized("Done.") : AppLocalized("Failed."))
                : out.text
            self.lastOutputFailed = !out.succeeded
            self.runningAction = nil
            self.refresh()
        }
    }
}

struct GitRepositoryDetailView: View {
    let repo: GitWorkspaceRepo
    @StateObject private var model: GitRepositoryModel
    @State private var didLoad = false
    @State private var showCommitPrompt = false
    @State private var commitMessage = ""

    init(repo: GitWorkspaceRepo) {
        self.repo = repo
        _model = StateObject(wrappedValue: GitRepositoryModel(repo: repo))
    }

    var body: some View {
        List {
            Section(header: Text(AppLocalized("Repository"))) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(repo.guestPath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                    HStack(spacing: 4) {
                        Image(systemName: CompatSymbol.resolve("arrow.triangle.branch"))
                        Text(model.branch ?? AppLocalized("Unknown branch"))
                    }
                    .font(.subheadline)
                }
                .padding(.vertical, 2)
            }

            if model.gitInstalled {
                actionsSection
                changesSection
                commitsSection
            } else {
                installSection
            }

            if let output = model.lastOutput {
                Section(header: Text(AppLocalized("Output"))) {
                    Text(output)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(model.lastOutputFailed ? .red : .primary)
                        .compatTextSelection(.enabled)
                }
            }
        }
        .compatInsetGroupedList()
        .navigationTitle(repo.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if model.isBusy {
                    ProgressView()
                } else {
                    Button {
                        model.refresh()
                    } label: {
                        Image(systemName: CompatSymbol.resolve("arrow.clockwise"))
                    }
                }
            }
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            model.refresh()
        }
        .compatAlert(AppLocalized("Commit All Changes"),
                     isPresented: $showCommitPrompt,
                     message: AppLocalized("Stages every change (git add -A) and commits it.")) {
            CompatAlertInput(AppLocalized("Commit message"), text: $commitMessage)
            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {}
            CompatAlertAction(AppLocalized("Commit")) {
                model.commitAll(message: commitMessage)
                commitMessage = ""
            }
        }
    }

    private var actionsSection: some View {
        Section(header: Text(AppLocalized("Actions"))) {
            if let running = model.runningAction {
                HStack {
                    ProgressView()
                    Text(running + "…")
                        .foregroundColor(.secondary)
                }
            }
            Button {
                showCommitPrompt = true
            } label: {
                Label(AppLocalized("Commit All…"), systemImage: CompatSymbol.resolve("checkmark.circle"))
            }
            .disabled(model.runningAction != nil || model.status.isEmpty)
            Button {
                model.pull()
            } label: {
                Label(AppLocalized("Pull"), systemImage: CompatSymbol.resolve("arrow.down.circle"))
            }
            .disabled(model.runningAction != nil)
            Button {
                model.push()
            } label: {
                Label(AppLocalized("Push"), systemImage: CompatSymbol.resolve("arrow.up.circle"))
            }
            .disabled(model.runningAction != nil)
        }
    }

    private var changesSection: some View {
        Section(header: Text(AppLocalized("Changes"))) {
            if let error = model.statusError {
                Text(error)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.red)
            } else if model.status.isEmpty {
                Text(model.isLoading ? AppLocalized("Loading…") : AppLocalized("Working tree clean"))
                    .foregroundColor(.secondary)
            } else {
                ForEach(model.status) { entry in
                    NavigationLink {
                        GitFileDiffView(repo: repo, entry: entry)
                    } label: {
                        HStack(spacing: 8) {
                            Text(entry.code)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(Self.color(for: entry.code))
                                .frame(width: 24, alignment: .leading)
                            Text(entry.path)
                                .font(.system(.footnote, design: .monospaced))
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
    }

    private var commitsSection: some View {
        Section(header: Text(AppLocalized("Recent Commits"))) {
            if model.commits.isEmpty {
                Text(model.isLoading ? AppLocalized("Loading…") : AppLocalized("No commits yet"))
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(model.commits.enumerated()), id: \.offset) { item in
                    Text(item.element)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(2)
                }
            }
        }
    }

    private var installSection: some View {
        Section(header: Text(AppLocalized("Git Not Installed"))) {
            Text(AppLocalized("Git is not installed in the Linux environment. Running “apk add git” installs it."))
                .font(.callout)
            if let running = model.runningAction {
                HStack {
                    ProgressView()
                    Text(running + "…")
                        .foregroundColor(.secondary)
                }
            } else {
                Button {
                    model.installGit()
                } label: {
                    Label(AppLocalized("Install Git"), systemImage: CompatSymbol.resolve("arrow.down.circle"))
                }
            }
        }
    }

    static func color(for code: String) -> Color {
        if code == "??" { return .secondary }
        if code.contains("D") { return .red }
        if code.contains("A") { return .green }
        if code.contains("U") { return .purple }
        return .orange
    }
}

// MARK: - Per-file diff  [T-git-workspace]

struct GitFileDiffView: View {
    let repo: GitWorkspaceRepo
    let entry: GitStatusEntry
    @State private var lines: [String] = []
    @State private var isLoading = false
    @State private var didLoad = false

    /// Keeps a huge diff from building tens of thousands of rows.
    private static let maxLines = 4000

    var body: some View {
        ScrollView {
            if isLoading {
                ProgressView()
                    .padding()
            } else if lines.isEmpty {
                Text(AppLocalized("No differences."))
                    .foregroundColor(.secondary)
                    .padding()
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { item in
                        Text(item.element.isEmpty ? " " : item.element)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(Self.color(for: item.element))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Self.background(for: item.element))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
        .navigationTitle(entry.path)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    UIPasteboard.general.string = lines.joined(separator: "\n")
                } label: {
                    Image(systemName: CompatSymbol.resolve("doc.on.doc"))
                }
                .disabled(lines.isEmpty)
            }
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            load()
        }
    }

    private func load() {
        let git = GitWorkspaceShell.git
        let path = GitWorkspaceShell.quote(entry.path)
        let cd = "cd " + GitWorkspaceShell.quote(repo.guestPath) + " && "
        let command: String
        if entry.isUntracked {
            if entry.path.hasSuffix("/") {
                // An untracked folder: list what it holds instead.
                command = cd + "ls -la " + path + " 2>&1"
            } else {
                // Exit code 1 just means "files differ".
                command = cd + git + " diff --no-index -- /dev/null " + path + " 2>&1; true"
            }
        } else {
            // Staged + unstaged against HEAD; a repo with no commits yet only
            // has the index to compare with.
            command = cd + "if " + git + " rev-parse --verify -q HEAD >/dev/null 2>&1; then "
                + git + " diff HEAD -- " + path + " 2>&1; else "
                + git + " diff --cached -- " + path + " 2>&1; fi"
        }
        isLoading = true
        let sid = repo.sessionId
        Task { @MainActor in
            let out = await GitWorkspaceShell.run(command, sessionId: sid, timeout: 120)
            var result = out.text.isEmpty ? [] : out.text.components(separatedBy: "\n")
            if result.count > Self.maxLines {
                result = Array(result.prefix(Self.maxLines))
                result.append(AppLocalized("… diff truncated"))
            }
            lines = result
            isLoading = false
        }
    }

    private static func color(for line: String) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return .primary }
        if line.hasPrefix("+") { return .green }
        if line.hasPrefix("-") { return .red }
        if line.hasPrefix("@@") { return .blue }
        return .primary
    }

    private static func background(for line: String) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return .clear }
        if line.hasPrefix("+") { return Color.green.opacity(0.10) }
        if line.hasPrefix("-") { return Color.red.opacity(0.10) }
        return .clear
    }
}

// MARK: - GitHub token editor  [T-git-workspace]

struct GitHubTokenView: View {
    var onChange: () -> Void = {}
    @State private var token = ""
    @State private var hasToken = GitHubTokenKeychain.hasToken
    @State private var showSaveError = false
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        List {
            Section(header: Text(AppLocalized("Personal Access Token")),
                    footer: Text(AppLocalized("Stored in the iOS Keychain on this device. Pull and Push hand it to git only for https://github.com remotes; it is never written to a file."))) {
                SecureField(hasToken ? AppLocalized("Replace saved token") : "ghp_…", text: $token)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .font(.system(.body, design: .monospaced))
                Button(AppLocalized("Save Token")) {
                    let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if GitHubTokenKeychain.save(trimmed) {
                        token = ""
                        hasToken = true
                        onChange()
                        presentationMode.wrappedValue.dismiss()
                    } else {
                        showSaveError = true
                    }
                }
                .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if hasToken {
                Section {
                    Button(AppLocalized("Remove Token")) {
                        GitHubTokenKeychain.delete()
                        hasToken = false
                        onChange()
                    }
                    .foregroundColor(.red)
                }
            }
        }
        .compatInsetGroupedList()
        .navigationTitle(AppLocalized("GitHub Token"))
        .navigationBarTitleDisplayMode(.inline)
        .compatAlert(AppLocalized("Could not save the token to the Keychain."),
                     isPresented: $showSaveError) {
            CompatAlertAction(AppLocalized("OK"), role: .cancel) {}
        }
    }
}
