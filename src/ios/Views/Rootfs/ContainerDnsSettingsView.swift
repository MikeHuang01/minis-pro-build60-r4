import SwiftUI

// MARK: - Container Network [T-r12-container-dns-page]

/// Settings › Network › Shell Container DNS. Edits the same
/// `ContainerDnsSettings` values as the Rootfs Management page, using the
/// fork's existing, iOS 14 compatible `ContainerNetworkSection` (defined in
/// RootfsManagementView.swift). Do not duplicate that view here.
struct ContainerDnsSettingsView: View {
    var body: some View {
        List {
            ContainerNetworkSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(LKey("Shell Container DNS"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
