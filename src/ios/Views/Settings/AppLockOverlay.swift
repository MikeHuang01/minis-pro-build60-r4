import SwiftUI

struct AppLockOverlay: View {
    @ObservedObject private var store = SessionLockStore.shared
    @State private var isAuthenticating = false

    var body: some View {
        if store.appIsLocked {
            ZStack {
                Color(.systemBackground)
                    .ignoresSafeArea()

                VStack(spacing: 24) {
                    Image(systemName: CompatSymbol.resolve(BiometricAuth.biometryIconName))
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)

                    Text(AppLocalized("Minis is Locked"))
                        .font(.title2.bold())

                    Text("Tap to unlock with \(BiometricAuth.biometryDisplayName)")
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                    Button {
                        authenticate()
                    } label: {
                        Label(LKey("Unlock"), systemImage: CompatSymbol.resolve(BiometricAuth.biometryIconName))
                            .font(.headline)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 12)
                            .compatBackground(.blue, in: RoundedRectangle(cornerRadius: 12))
                            .foregroundColor(.white)
                    }
                    .disabled(isAuthenticating)
                }
            }
            .transition(.opacity)
            .onAppear {
                authenticate()
            }
        } else if store.showPrivacyScreen {
            Color(.systemBackground)
                .ignoresSafeArea()
        }
    }

    private func authenticate() {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        Task { @MainActor in
            let reason = AppLocalized("Unlock Minis")
            let ok = await BiometricAuth.authenticate(reason: reason)
            if ok {
                withAnimation(.easeOut(duration: 0.25)) {
                    store.noteAppUnlock()
                }
            }
            isAuthenticating = false
        }
    }
}
