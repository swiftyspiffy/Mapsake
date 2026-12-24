//
//  ImportHelpView.swift
//  Mapsake
//
//  Each importer provides numbered instructions and opens the saved file.
//

import SwiftUI
import OSLog

struct ImportHelpView: View {
    let appName: String
    let intro: String
    let steps: [String]
    var requestURL: URL? = nil
    var onChooseFile: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text(intro)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        stepView(index + 1, step)
                    }

                    if let requestURL {
                        Link(destination: requestURL) {
                            Label("Draft email to TripIt", systemImage: "envelope")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("import.tripit.request")
                    }

                    Button {
                        Log.imports.info("Import help: user chose to pick \(appName, privacy: .public) file")
                        onChooseFile()
                    } label: {
                        Label("I've saved it. Choose the file", systemImage: "folder.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.controlTint)
                    .foregroundStyle(Theme.controlForeground)
                    .padding(.top, 4)
                }
                .padding()
            }
            .background(Theme.background)
            .navigationTitle("Import from \(appName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func stepView(_ number: Int, _ step: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.bold())
                .frame(width: 26, height: 26)
                .background(Circle().fill(.orange))
                .foregroundStyle(.black)
            Text(step)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
