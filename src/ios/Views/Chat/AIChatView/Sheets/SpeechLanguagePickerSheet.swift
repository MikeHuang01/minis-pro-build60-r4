//
//  SpeechLanguagePickerSheet.swift
//  Minis - chat page (AIChatView)
//
//  Picker for the speech recognition language, opened from the composer's
//  language badge.
//
//  Map of the AIChatView files: AIChatView/AIChatView.swift.
//

import AVFoundation
import AVKit
import Combine
import GameController
import PhotosUI
import QuickLook
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

// MARK: - Speech Language Picker Sheet

private struct SpeechLanguagePickerSheet: View {
    @ObservedObject var speechManager: SpeechRecognitionManager
    @Environment(\.presentationMode) private var presentationMode
    @State private var searchText = ""

    private var filteredLocales: [Locale] {
        if searchText.isEmpty { return speechManager.availableLocales }
        let query = searchText.lowercased()
        return speechManager.availableLocales.filter { loc in
            let name = speechManager.displayName(for: loc).lowercased()
            let id = loc.identifier.lowercased()
            return name.contains(query) || id.contains(query)
        }
    }

    /// Indices where the preferred/non-preferred boundary lies for section headers.
    private var preferredCodes: Set<String> {
        Set(Locale.preferredLanguages.map { Locale(identifier: $0).languageCode ?? "" })
    }

    var body: some View {
        CompatNavigationStack {
            List {
                let preferred = filteredLocales.filter { preferredCodes.contains($0.languageCode ?? "") }
                let others = filteredLocales.filter { !preferredCodes.contains($0.languageCode ?? "") }

                if !preferred.isEmpty {
                    Section(header: Text(LKey("Preferred", comment: "Section header for preferred speech languages"))) {
                        ForEach(preferred, id: \.identifier) { loc in
                            languageRow(loc)
                        }
                    }
                }

                if !others.isEmpty {
                    Section(header: Text(LKey("All Languages", comment: "Section header for all speech languages"))) {
                        ForEach(others, id: \.identifier) { loc in
                            languageRow(loc)
                        }
                    }
                }
            }
            .compatSearchable(text: $searchText, prompt: AppLocalized("Search Languages"))
            .navigationTitle(Text(LKey("Voice Language"), comment: "Navigation title for speech language picker"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalized("Done", comment: "Dismiss speech language picker")) {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
        }
        .compatDetents([.medium, .large])
    }

    private func languageRow(_ loc: Locale) -> some View {
        Button {
            speechManager.setLanguage(loc)
            presentationMode.wrappedValue.dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(speechManager.displayName(for: loc))
                        .foregroundColor(.primary)
                    Text(loc.identifier)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if loc.identifier == speechManager.locale.identifier {
                    Image(systemName: CompatSymbol.resolve("checkmark"))
                        .foregroundColor(Color.accentColor)
                }
            }
        }
    }
}
