import SwiftUI

/// [T-config-readable] Logs → Config Changes → one record.
///
/// Shows what the change meant in words (the readable description stored with
/// the row when it was requested), then the raw setting path and full old /
/// new JSON. Rows written before readable descriptions existed have no
/// description; they say so and show the raw change only — names are NOT
/// re-derived from today's data, which could have changed since.
struct ConfigAuditDetailView: View {
    let entry: ConfigAuditEntry
    @State private var status: ConfigAuditStatus
    @State private var confirmRevert = false
    @State private var reverting = false
    @State private var resultTitle: String?
    @State private var resultBody = ""

    init(entry: ConfigAuditEntry) {
        self.entry = entry
        _status = State(initialValue: entry.status)
    }

    var body: some View {
        List {
            Section {
                CompatLabeledContent("Status") { ConfigAuditStatusBadge(status: status) }
                CompatLabeledContent("Changed by") { Text(Self.actorLabel(entry.actor)) }
                CompatLabeledContent("Requested") {
                    Text(entry.at.compat14Formatted(date: .abbreviated, time: .standard))
                }
                if let confirmed = entry.confirmedAt {
                    CompatLabeledContent("Resolved") {
                        Text(confirmed.compat14Formatted(date: .abbreviated, time: .standard))
                    }
                }
            }

            if let caption = entry.caption, !caption.isEmpty {
                Section(header: Text("Note from the assistant")) {
                    Text(verbatim: caption)
                        .compatTextSelection(.enabled)
                }
            }

            Section(header: Text("What changed")) {
                if let readable = entry.readable {
                    Text(verbatim: readable.displayText)
                        .fixedSize(horizontal: false, vertical: true)
                        .compatTextSelection(.enabled)
                } else {
                    Label("This record predates readable descriptions, so only the raw change is shown.",
                          systemImage: CompatSymbol.resolve("clock.arrow.circlepath"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }

            Section(header: Text("Raw change")) {
                rawBlock("Setting", entry.key)
                rawBlock("Before", Self.prettyJSON(entry.oldValueJSON))
                rawBlock("After", Self.prettyJSON(entry.newValueJSON))
            }

            if status == .applied {
                Section {
                    CompatRoleButton(.destructive) {
                        confirmRevert = true
                    } label: {
                        Label("Revert This Change", systemImage: CompatSymbol.resolve("arrow.uturn.backward"))
                    }
                    .disabled(reverting)
                }
            } else if status == .reverted {
                Section {
                    Label("Reverted", systemImage: CompatSymbol.resolve("arrow.uturn.backward.circle.fill"))
                        .foregroundColor(.purple)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Change Details")
        .navigationBarTitleDisplayMode(.inline)
        .compatConfirmationDialog("Revert this change?", isPresented: $confirmRevert, titleVisibility: .visible,
            message: ConfigAuditRevert.dialogMessage(for: entry)) {

            CompatAlertAction("Revert", role: .destructive) {
                performRevert() 
            }
            CompatAlertAction("Cancel", role: .cancel) {

            }
        }
        .compatAlert(resultTitle ?? "", isPresented: Binding(
            get: { resultTitle != nil },
            set: { if !$0 { resultTitle = nil } }
        ),
            message: resultBody) {

            CompatAlertAction("OK", role: .cancel) {

            }
        }
    }

    @ViewBuilder
    private func rawBlock(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(verbatim: value)
                .font(.system(.footnote, design: .monospaced))
                .compatTextSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func performRevert() {
        reverting = true
        Task {
            let outcome = await ConfigAuditRevert.perform(entry)
            reverting = false
            if outcome.ok {
                status = .reverted
                resultTitle = AppLocalized("Reverted")
                resultBody = AppLocalized("Setting restored.")
            } else {
                resultTitle = AppLocalized("Revert Failed")
                resultBody = outcome.reason
            }
        }
    }

    static func actorLabel(_ actor: ConfigAuditActor) -> String {
        switch actor {
        case .agent: return AppLocalized("Assistant")
        case .user: return AppLocalized("You")
        case .agentRevert: return AppLocalized("Assistant (revert)")
        case .userRevert: return AppLocalized("You (revert)")
        }
    }

    /// Audit JSON → readable raw text: pretty-printed objects / arrays, bare
    /// strings unquoted, "—" for an empty side (add / remove).
    static func prettyJSON(_ json: String) -> String {
        if json.isEmpty { return "—" }
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else {
            return json
        }
        if let s = obj as? String { return s }
        guard obj is [Any] || obj is [String: Any],
              let out = try? JSONSerialization.data(withJSONObject: obj,
                                                    options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: out, encoding: .utf8) else {
            return json
        }
        return text
    }
}

/// Status capsule shared by the audit list and the detail page.
struct ConfigAuditStatusBadge: View {
    let status: ConfigAuditStatus

    var body: some View {
        Text(status.rawValue.uppercased())
            .font(.system(.caption2, design: .monospaced))
            .foregroundColor(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .compatBackground(color, in: Capsule())
    }

    private var color: Color {
        switch status {
        case .applied: return .green
        case .rejected: return .gray
        case .timeout: return .orange
        case .reverted: return .purple
        }
    }
}

/// User-initiated revert from Logs, shared by the list row and the detail page.
enum ConfigAuditRevert {
    /// The Logs sheet cannot stack ConfigConfirmSheet, so the local dialog is
    /// the confirmation and the bridge runs with `skipConfirmation: true`.
    static func perform(_ entry: ConfigAuditEntry) async -> (ok: Bool, reason: String) {
        let id = entry.id
        let (ok, reason) = await Task.detached { () -> (Bool, String?) in
            let result = ConfigOffloadBridge.auditRevert(
                id: id,
                actorRaw: "user-revert",
                sessionId: nil,
                skipConfirmation: true
            )
            return ((result["ok"] as? Bool) == true, result["reason"] as? String)
        }.value
        if ok { return (true, "") }
        return (false, reason ?? AppLocalized("Unknown error"))
    }

    /// Dialog text: what will be undone, in words when the row has them.
    @MainActor static func dialogMessage(for entry: ConfigAuditEntry) -> String {
        if let readable = entry.readable {
            return AppLocalized("This undoes:") + "\n" + readable.displayText
        }
        return "\(entry.key)\n\(ConfigAuditDetailView.prettyJSON(entry.newValueJSON)) → \(ConfigAuditDetailView.prettyJSON(entry.oldValueJSON))"
    }
}
