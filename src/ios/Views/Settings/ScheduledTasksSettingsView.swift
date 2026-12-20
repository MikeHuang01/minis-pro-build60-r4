import SwiftUI

/// Central manager for the process-local scheduled task registry. This does
/// not mirror or persist job objects; it observes the same registry used by
/// `minis-scheduled` and scheduled chat cards.
struct ScheduledTasksSettingsView: View {
    @ObservedObject private var registry = AgentJobRegistry.shared
    @Environment(\.presentationMode) private var presentationMode
    @State private var pendingDelete: AgentJob?
    @State private var message: String?
    @State private var refreshToken = 0
    private var scheduledJobs: [AgentJob] {
        registry.list().filter { $0.origin == .cli && $0.trigger != .immediate }
    }

    var body: some View {
        List {
            if scheduledJobs.isEmpty {
                Section {
                    Text(AppLocalized("No scheduled tasks. Ask Minis to schedule one, or use minis-scheduled in the shell."))
                        .foregroundColor(.secondary)
                }
            } else {
                ForEach(scheduledJobs, id: \.id) { job in
                    taskRow(job)
                }
            }
            if let message {
                Section { Text(message).font(.footnote).foregroundColor(.secondary) }
            }
        }
        .compatInsetGroupedList()
        .navigationTitle(AppLocalized("All Scheduled Tasks"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .compatTopBarTrailing) {
                Button(AppLocalized("Done")) { presentationMode.wrappedValue.dismiss() }
            }
        }
        // AgentJob is intentionally a mutable registry reference, so refresh
        // displayed timer fields while the management page is open.
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            refreshToken &+= 1
        }
        .compatAlert(AppLocalized("Delete this scheduled task?"), isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            CompatAlertAction(AppLocalized("Delete"), role: .destructive) {
                guard let job = pendingDelete else { return }
                pendingDelete = nil
                registry.cancel(jobId: job.id, reason: "deleted in Scheduled Tasks settings", silent: true)
                registry.remove(jobId: job.id)
            }
            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) { pendingDelete = nil }
        }
    }

    private func taskRow(_ job: AgentJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.label ?? job.title).font(.headline).lineLimit(2)
                    Text(job.trigger.logLabel).font(.system(.caption, design: .monospaced)).foregroundColor(.secondary)
                }
                Spacer(minLength: 8)
                Text(status(job)).font(.caption.weight(.semibold))
                    .foregroundColor(job.isEnabled ? .green : .secondary)
            }
            if let prompt = job.prompt, !prompt.isEmpty {
                Text(prompt).font(.subheadline).foregroundColor(.secondary).lineLimit(3)
            }
            if let next = job.nextFireAt {
                Text(AppLocalized("Next: %@", comment: "Next scheduled task time").replacingOccurrences(of: "%@", with: DateFormatter.localizedString(from: next, dateStyle: .short, timeStyle: .short)))
                    .font(.caption).foregroundColor(.secondary)
            } else if let delay = job.pausedFireDelay {
                Text(AppLocalized("Paused; next run in %@", comment: "Paused task next time").replacingOccurrences(of: "%@", with: Self.duration(delay)))
                    .font(.caption).foregroundColor(.secondary)
            }
            HStack(spacing: 14) {
                Button {
                    registry.setEnabled(jobId: job.id, enabled: !job.isEnabled)
                } label: {
                    Label(job.isEnabled ? AppLocalized("Pause") : AppLocalized("Enable"), systemImage: CompatSymbol.resolve(job.isEnabled ? "pause.fill" : "play.fill"))
                }
                .disabled(!AgentToolSwitch.scheduled.isEnabled && !job.isEnabled)

                Button {
                    Task { @MainActor in
                        let result = await ScheduledJobRunner.fireNow(job)
                        message = (result["fired"] as? Bool == true)
                            ? AppLocalized("Task started.")
                            : AppLocalized("Task could not be started.")
                    }
                } label: {
                    Label(AppLocalized("Run Now"), systemImage: CompatSymbol.resolve("bolt.fill"))
                }
                .disabled(!AgentToolSwitch.scheduled.isEnabled || !job.isEnabled || job.state != .pending || job.fireInFlight)

                Button { pendingDelete = job } label: {
                    Image(systemName: CompatSymbol.resolve("trash")).foregroundColor(.red)
                }
                .accessibilityLabel(Text(AppLocalized("Delete scheduled task")))
            }
            if job.state == .running {
                Button {
                    registry.cancel(jobId: job.id, reason: "cancelled in Scheduled Tasks settings", silent: false)
                } label: {
                    Text(AppLocalized("Cancel running task")).foregroundColor(.red)
                }
            }
        }
        .padding(.vertical, 4)
        .id("\(job.id)-\(refreshToken)")
    }

    private func status(_ job: AgentJob) -> String {
        if job.state == .running { return AppLocalized("Running") }
        if job.state != .pending { return job.state.rawValue.capitalized }
        if !AgentToolSwitch.scheduled.isEnabled { return AppLocalized("Paused: Scheduled Tasks is off") }
        return job.isEnabled ? AppLocalized("Enabled") : AppLocalized("Paused")
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds / 60))
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}
