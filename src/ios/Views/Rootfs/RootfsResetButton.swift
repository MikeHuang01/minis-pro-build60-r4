//
//  RootfsResetButton.swift
//  MinisApp
//
//  Quick reset button component for easy integration
//

import SwiftUI

/// Quick reset button that can be embedded anywhere in the UI
struct RootfsResetButton: View {
    enum Style {
        case compact  // Small icon button
        case normal   // Regular button
        case prominent // Large styled button
    }

    let style: Style
    let showBackupOption: Bool
    @State private var showResetAlert = false
    @State private var showBackupAlert = false
    @State private var isProcessing = false
    @State private var statusMessage: String?

    init(style: Style = .normal, showBackupOption: Bool = true) {
        self.style = style
        self.showBackupOption = showBackupOption
    }

    var body: some View {
        Group {
            switch style {
            case .compact:
                compactButton
            case .normal:
                normalButton
            case .prominent:
                prominentButton
            }
        }
        .disabled(isProcessing || ISHKernel.shared.isBooted || RootfsManager.shared.didResetWhileBooted)
        .compatAlert(AppLocalized("Reset Rootfs?"), isPresented: $showResetAlert,
            message: AppLocalized("This deletes the entire RootFS and all data. If iSH has been opened in this app process, quit and relaunch Minis, then reset before opening a chat or terminal. Restart again after reset to reinstall.")) {

            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {

            }
            CompatAlertAction(AppLocalized("Reset"), role: .destructive) {
                performReset(keepBackup: false)

            }
        }
        .compatAlert(AppLocalized("Reset with Backup?"), isPresented: $showBackupAlert,
            message: AppLocalized("This copies /root to app storage before resetting. If iSH has been opened, relaunch Minis and reset before opening a chat or terminal.")) {

            CompatAlertAction(AppLocalized("Cancel"), role: .cancel) {

            }
            CompatAlertAction(AppLocalized("Reset & Backup"), role: .destructive) {
                performReset(keepBackup: true)

            }
        }
    }

    private var compactButton: some View {
        Menu {
            Button(action: { showResetAlert = true }) {
                Label(LKey("Reset All"), systemImage: CompatSymbol.resolve("trash"))
            }

            if showBackupOption {
                Button(action: { showBackupAlert = true }) {
                    Label(LKey("Reset & Backup"), systemImage: CompatSymbol.resolve("archivebox"))
                }
            }
        } label: {
            Image(systemName: CompatSymbol.resolve("arrow.clockwise.circle"))
                .imageScale(.large)
                .foregroundColor(.red)
        }
    }

    private var normalButton: some View {
        Menu {
            Button(action: { showResetAlert = true }) {
                Label(LKey("Reset All"), systemImage: CompatSymbol.resolve("trash"))
            }

            if showBackupOption {
                Button(action: { showBackupAlert = true }) {
                    Label(LKey("Reset & Backup"), systemImage: CompatSymbol.resolve("archivebox"))
                }
            }
        } label: {
            Label(LKey("Reset Rootfs"), systemImage: CompatSymbol.resolve("arrow.clockwise"))
                .foregroundColor(.red)
        }
    }

    private var prominentButton: some View {
        VStack(spacing: 12) {
            Button(action: { showResetAlert = true }) {
                Label(LKey("Reset Rootfs"), systemImage: CompatSymbol.resolve("arrow.clockwise"))
                    .font(.headline)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.red)
                    .foregroundColor(.white)
                    .cornerRadius(12)
            }

            if showBackupOption {
                Button(action: { showBackupAlert = true }) {
                    Label(LKey("Reset & Backup"), systemImage: CompatSymbol.resolve("archivebox"))
                        .font(.headline)
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(Color.orange)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
            }

            if isProcessing {
                HStack {
                    ProgressView()
                        Text(statusMessage ?? AppLocalized("Processing..."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func performReset(keepBackup: Bool) {
        isProcessing = true
        statusMessage = keepBackup ? AppLocalized("Backing up and resetting...") : AppLocalized("Resetting rootfs...")

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let backup = try RootfsManager.shared.reset(keepUserData: keepBackup)

                DispatchQueue.main.async {
                    self.isProcessing = false

                    if keepBackup, backup != nil {
                        self.statusMessage = "✅ " + AppLocalized("Rootfs reset with backup created")
                    } else {
                        self.statusMessage = "✅ " + AppLocalized("Rootfs reset complete. Restart app to reinstall.")
                    }

                    // Clear message after 5 seconds
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                        self.statusMessage = nil
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.statusMessage = "❌ " + String(format: AppLocalized("Reset failed: %@"), error.localizedDescription)
                }
            }
        }
    }
}

/// Quick access reset toolbar item
struct RootfsResetToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            RootfsResetButton(style: .compact)
        }
    }
}

// MARK: - Usage Examples

/*

 // Example 1: Add to toolbar
 .toolbar {
     RootfsResetToolbarItem()
 }

 // Example 2: Compact icon button
 RootfsResetButton(style: .compact)

 // Example 3: Normal button
 RootfsResetButton(style: .normal)

 // Example 4: Prominent styled buttons
 RootfsResetButton(style: .prominent)

 // Example 5: Reset only (no backup option)
 RootfsResetButton(style: .normal, showBackupOption: false)

 // Example 6: In a Form/List
  Section(header: Text(AppLocalized("Danger Zone"))) {
     RootfsResetButton(style: .normal)
 }

 // Example 7: Custom layout
 VStack {
     Text(AppLocalized("System Management"))
         .font(.headline)
     RootfsResetButton(style: .prominent)
 }

 */

#Preview("Compact") {
    CompatNavigationStack {
        VStack {
            RootfsResetButton(style: .compact)
        }
        .navigationTitle(LKey("Compact Style"))
    }
}

#Preview("Normal") {
    CompatNavigationStack {
        List {
            Section(header: Text(LKey("Actions"))) {
                RootfsResetButton(style: .normal)
            }
        }
        .navigationTitle(LKey("Normal Style"))
    }
}

#Preview("Prominent") {
    CompatNavigationStack {
        VStack(spacing: 20) {
            Text(AppLocalized("Rootfs Management"))
                .font(.title)
                .bold()

            RootfsResetButton(style: .prominent)
        }
        .padding()
        .navigationTitle(LKey("Prominent Style"))
    }
}
