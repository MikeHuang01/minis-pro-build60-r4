import SwiftUI

/// Container for the two halves of the backup feature.
///
/// The Settings entry used to be called "Backup" and dropped the user straight
/// into the create-a-backup form, with restore buried as a row inside it. That
/// under-sold what the screen does — restoring is a full flow of its own, and on
/// a new device it is the ONLY one the user wants — so the entry is now
/// "Backup & Restore" and the two flows are peers behind a segmented control.
///
/// Deliberately a thin container: it owns tab selection and the navigation
/// title, nothing else. `BackupSettingsView` and `BackupRestoreView` keep all
/// of their own state and logic exactly as they were, so this reorganisation
/// cannot regress export or restore behaviour.
struct BackupAndRestoreView: View {

    enum Tab: Hashable {
        case backup
        case restore
    }

    /// Which half to show. Defaults to `.backup` so the existing path through
    /// the app is unchanged; the restore deep-link passes `.restore`.
    @State private var tab: Tab

    /// Tabs that have been selected at least once.
    ///
    /// [T-backup-restore-lazy-tab] Both halves used to be mounted
    /// unconditionally in the ZStack below and merely hidden with `.opacity(0)`.
    /// Opacity does not stop a view from being installed: SwiftUI still ran the
    /// hidden half's `onAppear` — and any `.task` / `onAppear` work it owns —
    /// the moment Backup & Restore opened. With the default `.backup` tab that
    /// meant the restore Form, its destination links and their loaders were
    /// created and appeared on every first entry, before the user ever asked
    /// for them, competing with the backup Form for the main thread (and on a
    /// cold launch possibly activating bookmarks or scanning folders for a tab
    /// nobody is looking at).
    ///
    /// A tab is now added here the first time it is selected, so a tab that has
    /// never been chosen is not in the hierarchy at all. Once activated it is
    /// never removed again: that is what keeps the OTHER tab's state alive
    /// across switches, exactly as before (a picked restore package and the
    /// multi-GB copy it downloaded, a half-filled passphrase, the selected
    /// categories, a partially scrolled backup form).
    @State private var activatedTabs: Set<Tab>

    /// A package to open immediately in the restore tab — set when the user
    /// opened a `.minisbak` from Files / AirDrop.
    private let initialPackageURL: URL?

    init(initialTab: Tab = .backup, initialPackageURL: URL? = nil) {
        _tab = State(initialValue: initialTab)
        // The tab we open on is the only one that may start work right away.
        _activatedTabs = State(initialValue: Set([initialTab]))
        self.initialPackageURL = initialPackageURL
    }

    /// Selecting a tab activates it in the SAME update as the selection change,
    /// so the chosen half is present on the first body evaluation for that tab
    /// instead of arriving one frame late (or not at all if an `onChange` were
    /// coalesced away).
    private var tabSelection: Binding<Tab> {
        Binding(
            get: { tab },
            set: { next in
                if !activatedTabs.contains(next) { activatedTabs.insert(next) }
                tab = next
            })
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker(AppLocalized(""), selection: tabSelection) {
                Text(AppLocalized("Backup")).tag(Tab.backup)
                Text(AppLocalized("Restore")).tag(Tab.restore)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 4)

            // Both children are Forms that own their own scrolling, so they sit
            // directly under the picker rather than inside another container.
            //
            // [T-restore-keep-tab-state] A tab that has been visited stays in
            // the hierarchy with the inactive one hidden — visited halves are
            // NOT switched between (which would destroy their @State).
            //
            // This used to be a `switch`, which removes the inactive branch
            // from the view tree entirely and destroys its `@State` with it.
            // The comment here claimed the opposite, but switching tabs threw
            // away a picked package (and the multi-GB copy it had downloaded),
            // a half-filled passphrase, and the category selection — so a user
            // who glanced at the Backup tab mid-restore came back to an empty
            // screen and had to download the package again.
            //
            // ZStack + opacity/disabled keeps each child alive and keeps its
            // state. `allowsHitTesting` matters as much as `opacity`: an
            // invisible view still receives touches, so without it the hidden
            // tab would swallow taps meant for the visible one.
            //
            // [T-backup-restore-lazy-tab] What changed is WHEN a child first
            // enters the hierarchy: only when its tab is (or becomes) selected,
            // through `activatedTabs`. The initially hidden half no longer
            // exists, so its `onAppear` / tasks cannot run on entry at all;
            // once both tabs have been visited, both stay mounted and state is
            // preserved exactly as this comment describes.
            ZStack {
                if activatedTabs.contains(.backup) {
                    BackupSettingsView(embedded: true)
                        .opacity(tab == .backup ? 1 : 0)
                        .allowsHitTesting(tab == .backup)
                        .accessibilityHidden(tab != .backup)
                }
                if activatedTabs.contains(.restore) {
                    BackupRestoreView(initialPackageURL: initialPackageURL, embedded: true)
                        .opacity(tab == .restore ? 1 : 0)
                        .allowsHitTesting(tab == .restore)
                        .accessibilityHidden(tab != .restore)
                }
            }
        }
        .navigationTitle(LKey("Backup & Restore"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Folder picker for choosing a backup destination.
///
/// A thin wrapper over `UIDocumentPickerViewController(forOpeningContentTypes:
/// [.folder])` — the same control Settings ▸ Mount External Folders uses, which
/// is deliberately not shared from there because that copy is `private` to its
/// file and this needed no changes to it.
///
/// This IS the "pick a network drive, browse into a directory, save here" flow
/// the feature calls for: servers connected in the Files app (SMB, WebDAV) and
/// cloud accounts all appear in this picker as browsable locations, and iOS
/// handles their protocols and credentials. Writing our own server browser
/// would mean shipping SMB/WebDAV clients to duplicate that.
struct BackupFolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            onPick(url)
        }
    }
}

/// Applies a navigation title only when a view is presented standalone.
///
/// `.navigationTitle("")` is NOT a no-op — an empty title is still a title, and
/// it overrode the container's "Backup & Restore", leaving the nav bar blank.
/// (Caught on device, not by reading the code.) Skipping the modifier entirely
/// is what actually lets the parent's title stand.
struct StandaloneTitle: ViewModifier {
    let title: String
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        } else {
            content
        }
    }
}
