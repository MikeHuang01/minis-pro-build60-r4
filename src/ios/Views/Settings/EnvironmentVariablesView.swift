import SwiftUI
import UIKit

struct EnvironmentVariablesView: View {
    @StateObject private var store = EnvVarStore.shared
    @StateObject private var privacy = EnvVarPrivacyStore.shared
    /// [T-envvar-disable] Which variables are switched off (kept, not injected).
    @StateObject private var disabledVars = EnvVarDisabledStore.shared
    @ObservedObject private var deepLink = DeepLinkCoordinator.shared
    @State private var searchText = ""
    @State private var showingAddSheet = false
    @State private var editingEntry: EnvVarEntry?
    @State private var revealedKeys: Set<String> = []
    @State private var copiedId: String?
    @State private var prefillKey = ""
    @State private var prefillValue = ""
    @State private var prefillNote = ""
    /// [T-envvar-disable] A `create_key` deep link for a name that already
    /// exists opens that variable's editor; these carry the link's value (if
    /// any) and whether to call out its "Enabled" switch (it is off).
    @State private var deepLinkValue: String?
    @State private var highlightEnabledFor: String?

    private var filteredEntries: [EnvVarEntry] {
        if searchText.isEmpty {
            return store.entries
        }
        return store.entries.filter { $0.key.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        // [T-envvar-search-inline] The search field is a plain row pinned above
        // the list — deliberately NOT the compat searchable modifier, whose
        // iOS 15+ native `navigationBarDrawer` slides a translucent material
        // bar down over the first row ("Privacy Mode") for a frame while the
        // page is pushed. An in-page `UISearchBar` is already at its final
        // position on the first frame, so the transition never shows a
        // shadow/veil over the toggle.
        VStack(spacing: 0) {
            Compat14SearchBar(text: $searchText, prompt: "Filter by name")
                .frame(height: 44)
                .padding(.horizontal, 8)
                .background(Color(UIColor.systemGroupedBackground))

            List {
                Section {
                    Toggle(AppLocalized("Privacy Mode"), isOn: $privacy.enabled)
                } footer: {
                    Text(AppLocalized("When enabled, any environment variable value that appears in shell-execute output is replaced with a masked form (e.g. `sk-1********ajhks`) before reaching the model. Values shorter than 8 characters become all `*`. The user-visible output in chat is unchanged."))
                }

                if store.entries.isEmpty {
                    Section {
                        VStack(spacing: 8) {
                            Image(systemName: CompatSymbol.resolve("terminal"))
                                .font(.largeTitle)
                                .foregroundColor(.secondary)
                            Text(AppLocalized("No Environment Variables"))
                                .font(.headline)
                            Text(AppLocalized("Add variables like API keys or tokens that will be available in the shell environment."))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    }
                } else {
                    Section {
                        ForEach(filteredEntries) { entry in
                            envVarRow(entry)
                        }
                        .onDelete(perform: deleteEntries)
                    } footer: {
                        Text(AppLocalized("Turn a variable off to keep its value but stop injecting it into the shell. Nothing is deleted."))
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
        .navigationTitle(LKey("Environment Variables"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .compatTopBarTrailing) {
                Button {
                    showingAddSheet = true
                } label: {
                    Image(systemName: CompatSymbol.resolve("plus"))
                }
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            EnvVarFormSheet(mode: .add, initialKey: prefillKey, initialValue: prefillValue, initialNote: prefillNote) { key, value, note, _ in
                store.add(key: key, value: value, note: note)
            }
            .onDisappear {
                prefillKey = ""
                prefillValue = ""
                prefillNote = ""
            }
        }
        .onAppear {
            if let pending = deepLink.pendingEnvVarCreate {
                let normalizedKey = pending.key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                deepLink.pendingEnvVarCreate = nil
                if let existing = store.entries.first(where: { $0.key == normalizedKey }) {
                    // [T-envvar-disable] Open the existing variable's editor
                    // instead of writing to it: the user sees (and decides
                    // about) its current value and its Enabled switch. Saving
                    // never turns a disabled variable back on by itself.
                    deepLinkValue = pending.value.isEmpty ? nil : pending.value
                    highlightEnabledFor = store.isEnabled(id: existing.id) ? nil : existing.id
                    editingEntry = existing
                } else {
                    prefillKey = pending.key
                    prefillValue = pending.value
                    prefillNote = pending.note
                    showingAddSheet = true
                }
            }
        }
        .sheet(item: $editingEntry) { entry in
            EnvVarFormSheet(
                mode: .edit,
                initialKey: entry.key,
                initialValue: deepLinkValue ?? store.value(forKey: entry.key) ?? "",
                initialNote: entry.note,
                initialEnabled: store.isEnabled(id: entry.id),
                highlightEnabled: highlightEnabledFor == entry.id,
                onSave: { key, value, note, enabled in
                    store.update(id: entry.id, key: key, value: value, note: note)
                    if let enabled { store.setEnabled(id: entry.id, enabled) }
                },
                onDelete: {
                    store.delete(id: entry.id)
                }
            )
            .onDisappear {
                deepLinkValue = nil
                highlightEnabledFor = nil
            }
        }
    }

    @ViewBuilder
    private func envVarRow(_ entry: EnvVarEntry) -> some View {
        let isRevealed = revealedKeys.contains(entry.id)
        let currentValue = store.value(forKey: entry.key) ?? ""
        // [T-envvar-disable]
        let isEnabled = store.isEnabled(id: entry.id)
        let isDuplicate = store.duplicateKeys.contains(entry.key)

        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.key)
                        .font(.system(.body, design: .monospaced))
                        .bold()
                        .foregroundColor(isEnabled ? .primary : .secondary)
                    if !isEnabled {
                        // Own key, not the shared "Disabled": zh-Hans reads 已禁用
                        // here (matching Android), while other screens keep 已停用.
                        EnvVarBadge(text: AppLocalized("Disabled (environment variable)"), color: .secondary)
                    }
                    if isDuplicate {
                        EnvVarBadge(text: AppLocalized("Duplicate name"), color: .orange)
                    }
                }
                Text(isRevealed ? currentValue : String(repeating: "\u{2022}", count: min(currentValue.count, 20)))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.secondary)
                    // [T-shortcut-envvar] Shortcut-stored values can be long,
                    // multi-line text; keep the row compact when revealed.
                    .lineLimit(6)
                if !entry.note.isEmpty {
                    Text(entry.note)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer()

            HStack(spacing: 10) {
                // [T-envvar-disable] Value stays in the keychain; the switch only
                // stops it being exported into the shell environment.
                Toggle(AppLocalized(""), isOn: Binding(
                    get: { !disabledVars.isDisabled(entry.key) },
                    set: { disabledVars.setDisabled(!$0, for: entry.key) }
                ))
                .labelsHidden()
                .accessibilityLabel(LKey("Enable this variable"))

                Button {
                    if isRevealed {
                        revealedKeys.remove(entry.id)
                    } else {
                        revealedKeys.insert(entry.id)
                    }
                } label: {
                    Image(systemName: CompatSymbol.resolve(isRevealed ? "eye.slash" : "eye"))
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)

                Button {
                    UIPasteboard.general.string = "\(entry.key)=\(currentValue)"
                    withAnimation { copiedId = entry.id }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        withAnimation { if copiedId == entry.id { copiedId = nil } }
                    }
                } label: {
                    Image(systemName: CompatSymbol.resolve(copiedId == entry.id ? "checkmark" : "doc.on.clipboard"))
                        .font(.system(size: 13))
                        .foregroundColor(copiedId == entry.id ? .green : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .opacity(isEnabled ? 1 : 0.6)
        .contentShape(Rectangle())
        .onTapGesture {
            editingEntry = entry
        }
        // [T-envvar-disable] Swiping left shows Delete and, beside it,
        // Disable / Enable. Declaring swipeActions replaces the implicit
        // onDelete swipe, so Delete is listed here (first = full swipe, as
        // before).
        .compatSwipeActions(edge: .trailing, allowsFullSwipe: true) {

            CompatSwipeAction(AppLocalized("Delete"), systemImage: CompatSymbol.resolve("trash"), role: .destructive) {
                store.delete(id: entry.id)
            }
            CompatSwipeAction(isEnabled ? AppLocalized("Disable") : AppLocalized("Enable"), systemImage: CompatSymbol.resolve(isEnabled ? "pause.circle" : "play.circle"), tint: isEnabled ? .gray : .green) {
                store.setEnabled(id: entry.id, !isEnabled)
            }
        }
    }

    private func deleteEntries(at offsets: IndexSet) {
        let entriesToDelete = offsets.map { filteredEntries[$0] }
        for entry in entriesToDelete {
            store.delete(id: entry.id)
        }
    }
}

// MARK: - Form Sheet

private struct EnvVarFormSheet: View {
    enum Mode { case add, edit }

    let mode: Mode
    var initialKey: String = ""
    var initialValue: String = ""
    var initialNote: String = ""
    /// [T-envvar-disable] nil in add mode (a new variable starts enabled).
    var initialEnabled: Bool? = nil
    /// Call out the switch (a deep link landed on a disabled variable).
    var highlightEnabled: Bool = false
    /// key, value, note, enabled (nil in add mode).
    let onSave: (String, String, String, Bool?) -> Void
    var onDelete: (() -> Void)? = nil

    @Environment(\.presentationMode) private var presentationMode
    @State private var key = ""
    @State private var value = ""
    @State private var note = ""
    @State private var enabled = true
    @State private var showingDeleteConfirm = false
    @State private var focusedField: Field?

    private enum Field: Hashable { case key, value, note }

    private var isValid: Bool {
        EnvVarStore.isValidKey(key)
    }

    var body: some View {
        CompatNavigationStack {
            Form {
                Section {
                    TextField(AppLocalized("NAME"), text: Binding(
                        get: { key },
                        set: { key = $0.uppercased() }
                    ))
                    .font(.system(.body, design: .monospaced))
                    .compat14TextInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .compat14Focused(Compat14FocusBinding.isFocused($focusedField, equals: .key))
                    .compat14SubmitLabel(.next)
                    .compat14OnSubmit { focusedField = .value }
                } header: {
                    Text(AppLocalized("Name"))
                } footer: {
                    if !key.isEmpty && !isValid {
                        Text(AppLocalized("Must start with a letter and contain only letters, digits, and underscores."))
                            .foregroundColor(.red)
                    }
                }

                Section(header: Text("Value")) {
                    if EnvVarStore.isShortcutKey(key) {
                        // [T-shortcut-envvar] Shortcut-stored text (an SMS, a
                        // note) can span lines; a single-line field would
                        // flatten it on save.
                        TextField("Value", text: $value)
                            .lineLimit(8)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled()
                            .compat14Focused(Compat14FocusBinding.isFocused($focusedField, equals: .value))
                    } else {
                        TextField("Value", text: $value)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled()
                            .compat14Focused(Compat14FocusBinding.isFocused($focusedField, equals: .value))
                            .compat14SubmitLabel(.next)
                            .compat14OnSubmit { focusedField = .note }
                    }
                }

                Section(header: Text(LKey("Note"))) {
                    ZStack(alignment: .topLeading) {
                        if note.isEmpty {
                            Text(AppLocalized("Describe what this variable is for (optional)"))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $note)
                            .frame(minHeight: 80)
                            .compat14Focused(Compat14FocusBinding.isFocused($focusedField, equals: .note))
                            .compat14ScrollContentBackground(.hidden)
                    }
                }

                if mode == .edit, initialEnabled != nil {
                    Section {
                        Toggle(AppLocalized("Enabled"), isOn: $enabled)
                            .listRowBackground(highlightEnabled && !enabled
                                               ? Color.orange.opacity(0.18) : nil)
                    }
                }

                if mode == .edit, onDelete != nil {
                    Section {
                        CompatRoleButton(.destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label {
                                Text(AppLocalized("Delete Variable"))
                            } icon: {
                                Image(systemName: CompatSymbol.resolve("trash.fill"))
                                    .font(.system(size: 16))
                                    .foregroundColor(.primary)
                                    .frame(width: 25, height: 25)
                            }
                        }
                    }
                }
            }
            .navigationTitle(mode == .add ? "Add Variable" : "Edit Variable")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalized("Cancel")) { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .add ? "Add" : "Save") {
                        onSave(key, value, note.trimmingCharacters(in: .whitespacesAndNewlines),
                               initialEnabled == nil ? nil : enabled)
                        presentationMode.wrappedValue.dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        .compatDetents([.medium, .large])
        .compatAlert(
            AppLocalized("Delete this variable?"),
            isPresented: $showingDeleteConfirm) {

            CompatAlertAction(AppLocalized("Delete"), role: .destructive) {
                onDelete?()
                presentationMode.wrappedValue.dismiss()

            }
            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {

            }
        }
        .onAppear {
            key = initialKey
            value = initialValue
            note = initialNote
            enabled = initialEnabled ?? true
        }
        // Use .task instead of onAppear+DispatchQueue: the wait is cancellable
        // (sheet dismissed mid-animation cancels cleanly) and we can resign any
        // existing first responder in the parent view tree first — otherwise
        // the chat input / iSH terminal can keep firstResponder and iOS
        // suppresses the sheet's keyboard intermittently.
        .compatTask {
            // Resign any first responder owned by the presenting view tree so
            // UIKit doesn't hand the keyboard back to it when the sheet's
            // TextField asks for focus.
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder),
                to: nil, from: nil, for: nil
            )
            // Wait for the sheet's present/detent animation to settle before
            // requesting focus. 0.45s covers both .medium and .large detents
            // on slower devices; if the sheet is dismissed sooner, .task is
            // cancelled and focus is never set.
            try? await Task.sleep(nanoseconds: 450_000_000)
            if mode == .add {
                focusedField = .key
            }
        }
    }
}

/// [T-envvar-disable] Small capsule tag on a variable row.
private struct EnvVarBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundColor(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .compatBackground(color.opacity(0.15), in: Capsule())
            .lineLimit(1)
            .fixedSize()
    }
}
