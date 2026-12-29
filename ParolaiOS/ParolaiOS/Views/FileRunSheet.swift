import SwiftUI

/// A file on its way to its text. Until it has one there is no recording to open, so this stands for it.
struct FileRunSheet: View {
    let name: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                RunningText(phase: model.coordinator.filePhase, progress: model.coordinator.progress, showsStep: true) {
                    model.coordinator.cancelFileTranscription()
                    dismiss()
                }
                .padding(.horizontal, DS.Layout.screenMargin)
                .padding(.vertical, DS.Spacing.medium)
            }
            .navigationTitle(Text(verbatim: name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } }
            }
        }
        .halfHeightSheet()
        .pageMessages()
    }
}
