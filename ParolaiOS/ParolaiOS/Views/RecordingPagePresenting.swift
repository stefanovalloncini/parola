import Combine
import ParolaCore
import SwiftUI

/// Everything that opens the recording page or closes it, in one place: the app's own buttons, and what asks from outside.
struct RecordingPagePresenting: ViewModifier {
    /// Closes whatever would hide the page.
    let closeOthers: () -> Void
    let chooseModel: () -> Void
    let showStorage: () -> Void
    let openRecording: (LibraryEntry.ID) -> Void
    @Environment(AppModel.self) private var model
    /// What is opened once the page has gone.
    @State private var next: (() -> Void)?

    private var page: RecordingPage { model.recordingPage }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Bindable(page).isOpen, onDismiss: dismissed) {
                RecordingSheet(onChooseModel: { goOn(to: chooseModel) }, onShowStorage: { goOn(to: showStorage) }, onEnded: openLanded)
                .presentationDetents([.large])
                .presentationSizing(.page)
                .pageMessages(.quietSheet)
            }
            .onReceive(NotificationCenter.default.publisher(for: .parolaStartRecording)) { _ in
                show()
                model.coordinator.startRecording()
            }
            .onAppear { if model.coordinator.isRecordingSessionActive { page.isOpen = true } }
            .onChange(of: page.requests) { _, _ in
                if model.coordinator.takePhase.isBusy { show() } else if let id = model.coordinator.landed { model.pendingOpenEntryID = id }
            }
            .onChange(of: model.coordinator.takePhase) { _, phase in phaseChanged(to: phase) }
            .onChange(of: model.lastError) { _, error in
                if error == nil, !page.isOpen, case .failed = model.coordinator.takePhase { model.coordinator.reset() }
            }
    }

    private func show() {
        closeOthers()
        page.isOpen = true
    }

    /// Its page is there before this one is gone, so that one turns into the other.
    private func openLanded() {
        guard let id = model.coordinator.landed else { return }
        closeOthers()
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { openRecording(id) }
    }

    private func dismissed() {
        next?()
        next = nil
    }

    private func goOn(to other: @escaping () -> Void) {
        next = other
        page.isOpen = false
    }

    private var isAnythingPresented: Bool {
        UIApplication.shared.connectedScenes.contains { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController != nil }
    }

    /// An iPad has fields on the page itself, where a phone has sheets.
    private var isWritingOnPage: Bool { PadLayout.isPad && (model.menu.isTyping || model.menu.page?.isCorrecting == true) }

    /// With its page put aside, a recording that ends by itself says so on whatever page is in front.
    private func phaseChanged(to phase: TranscriptionCoordinator.Phase) {
        switch phase {
        case .failed(let message) where !page.isOpen:
            let ended = model.coordinator.takeSeconds() > 0 ? String(localized: "The recording stopped") : String(localized: "Recording couldn’t start")
            model.lastError = ended + ". " + message
        case .idle where !page.isShown:
            page.isOpen = false
            // Something opened over the page since, like a line being corrected, isn't closed for it.
            if page.opensWhenSaved, !isAnythingPresented, !isWritingOnPage, let id = model.coordinator.landed {
                closeOthers()
                openRecording(id)
            }
        case .recording: page.opensWhenSaved = false
        default: break
        }
    }
}
