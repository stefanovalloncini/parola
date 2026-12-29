import Combine
import ParolaCore
import SwiftUI

/// Everything that opens the recording page or closes it, in one place: the app's own buttons, and what asks from outside.
struct RecordingPagePresenting: ViewModifier {
    /// Closes whatever would hide the page.
    let closeOthers: () -> Void
    let chooseModel: () -> Void
    @Environment(AppModel.self) private var model
    @State private var choosesModelNext = false

    private var page: RecordingPage { model.recordingPage }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Bindable(page).isOpen, onDismiss: dismissed) {
                RecordingSheet(onChooseModel: {
                    choosesModelNext = true
                    page.isOpen = false
                })
                .presentationDetents([.large])
                .presentationSizing(.page)
                .pageMessages(.quietSheet)
            }
            .onReceive(NotificationCenter.default.publisher(for: .parolaStartRecording)) { _ in
                show()
                model.coordinator.startRecording()
            }
            .onAppear { if model.coordinator.isRecordingSessionActive { page.isOpen = true } }
            .onChange(of: page.requests) { _, _ in if model.coordinator.takePhase.isBusy { show() } }
            .onChange(of: model.coordinator.takePhase) { _, phase in phaseChanged(to: phase) }
            .onChange(of: model.lastError) { _, error in
                if error == nil, !page.isOpen, case .failed = model.coordinator.takePhase { model.coordinator.reset() }
            }
    }

    private func show() {
        closeOthers()
        page.isOpen = true
    }

    private func dismissed() {
        guard choosesModelNext else { return }
        choosesModelNext = false
        chooseModel()
    }

    /// With its page put aside, a recording that ends by itself says so on whatever page is in front.
    private func phaseChanged(to phase: TranscriptionCoordinator.Phase) {
        switch phase {
        case .failed(let message) where !page.isOpen: model.lastError = message
        case .idle where !page.isShown: page.isOpen = false
        default: break
        }
    }
}
