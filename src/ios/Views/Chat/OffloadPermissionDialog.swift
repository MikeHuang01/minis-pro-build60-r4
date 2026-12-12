import SwiftUI

struct OffloadPermissionDialogModifier: ViewModifier {
    @ObservedObject private var manager = OffloadPermissionManager.shared

    func body(content: Content) -> some View {
        content
            .sheet(item: $manager.pendingRequest) { request in
                OffloadPermissionDialogContent(request: request)
                    // Both detents — long arg lists were getting pushed below
                    // the medium detent's bottom edge with the Allow / Deny
                    // buttons trailing them, leaving no way to respond. Allow
                    // dragging up to .large; the content is scrollable in
                    // either height.
                    .compatDetents([.medium, .large])
                    .compat14InteractiveDismissDisabled()
            }
    }
}

private struct OffloadPermissionDialogContent: View {
    let request: PermissionRequest

    var body: some View {
        VStack(spacing: 0) {
            // Scrollable content. Long argument lists previously stretched the
            // outer VStack past the sheet height and pushed the Allow / Deny
            // buttons below the bottom edge with no way to scroll to them.
            // Pinning the buttons in a separate sibling and wrapping the rest
            // in a ScrollView guarantees the action row is always visible.
            ScrollView {
                VStack(spacing: 14) {
                    header

                    // What the agent is about to do, in one line. The 1.x sheet
                    // only named the command; a `shell_execute` prompt said
                    // "apple-healthkit" and nothing about the surrounding
                    // pipeline, so users could not tell what they were approving.
                    if !request.summary.isEmpty {
                        Text(request.summary)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundColor(.primary)
                            .lineLimit(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .padding(.horizontal, 20)
                    }

                    // Why this call was escalated (dangerous pattern, writes
                    // outside the sandbox, …). Empty for ordinary approvals.
                    if !request.details.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(request.details.enumerated()), id: \.offset) { _, line in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: CompatSymbol.resolve("exclamationmark.triangle.fill"))
                                        .font(.caption2)
                                        .foregroundColor(request.risk.badgeColor)
                                        .padding(.top, 2)
                                    Text(line)
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                    }

                    // [T-change-review] The change itself for file_write / file_edit.
                    if let preview = request.changePreview {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(preview.title)
                                .font(.system(.footnote, design: .monospaced).bold())
                                .lineLimit(2)
                            ScrollView(.horizontal, showsIndicators: false) {
                                VStack(alignment: .leading, spacing: 1) {
                                    ForEach(Array(preview.lines.enumerated()), id: \.offset) { _, line in
                                        Text(line.isEmpty ? " " : line)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundColor(line.hasPrefix("+") ? .green
                                                             : line.hasPrefix("-") ? .red : .secondary)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal, 20)
                    }

                    // Arguments
                    let args = request.parsedArguments
                    if !args.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(args.enumerated()), id: \.offset) { idx, arg in
                                HStack {
                                    Text(arg.key)
                                        .font(.footnote.bold())
                                        .foregroundColor(.secondary)
                                        .frame(width: 80, alignment: .trailing)
                                    Text(arg.value)
                                        .font(.system(.footnote, design: .monospaced))
                                        .lineLimit(2)
                                    Spacer()
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 8)
                                if idx < args.count - 1 {
                                    Divider().padding(.leading, 108)
                                }
                            }
                        }
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal, 20)
                    }

                    if !request.description.isEmpty {
                        Text(request.description)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                    }
                }
                .padding(.top, 22)
                .padding(.bottom, 12)
            }

            // Buttons — pinned to the bottom of the sheet, outside the
            // ScrollView, so they stay tappable even with very long arg lists.
            // Order matches the spec: once → session → always → deny.
            VStack(spacing: 10) {
                PermissionActionButton(title: AppLocalized("Allow Once"),
                                       role: .primaryAction) {
                    OffloadPermissionManager.shared.respond(to: request.id, response: .allowOnce)
                }
                .buttonStyle(Compat14BorderedProminentButtonStyle())
                .compatTint(.blue)

                PermissionActionButton(title: AppLocalized("Allow for Session"),
                                       role: .secondaryAction) {
                    OffloadPermissionManager.shared.respond(to: request.id, response: .allowSession)
                }

                if request.allowsAlways {
                    PermissionActionButton(title: AppLocalized("Always Allow This Kind"),
                                           role: .secondaryAction) {
                        OffloadPermissionManager.shared.respond(to: request.id, response: .alwaysAllow)
                    }
                }

                PermissionActionButton(title: AppLocalized("Deny"),
                                       role: .destructiveAction) {
                    OffloadPermissionManager.shared.respond(to: request.id, response: .deny)
                }
                .buttonStyle(Compat14BorderedProminentButtonStyle())
                .compatTint(.red)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 30)
            .background(Color(.systemGroupedBackground))
        }
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: CompatSymbol.resolve("shield.lefthalf.filled"))
                .font(.system(size: 36))
                .foregroundColor(request.risk.badgeColor)

            Text(AppLocalized("Permission Request"))
                .font(.title3.bold())

            // Risk badge — grey / blue / orange / red.
            Text(request.risk.title)
                .font(.caption.bold())
                .foregroundColor(request.risk.badgeColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(request.risk.badgeColor.opacity(0.15))
                .clipShape(Capsule())

            Text(AppLocalized("The agent wants to use \(request.displayLabel)"))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
        .padding(.bottom, 2)
    }
}

// MARK: - Buttons

private struct PermissionActionButton: View {
    enum Role { case primaryAction, secondaryAction, destructiveAction }

    let title: String
    let role: Role
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundColor(foreground)
                .background(background)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var foreground: Color {
        switch role {
        case .primaryAction, .destructiveAction: return .white
        case .secondaryAction: return Color.primary
        }
    }

    private var background: Color {
        switch role {
        case .primaryAction: return .blue
        case .destructiveAction: return .red
        case .secondaryAction: return Color(.secondarySystemFill)
        }
    }
}

extension View {
    func offloadPermissionDialog() -> some View {
        modifier(OffloadPermissionDialogModifier())
    }
}
