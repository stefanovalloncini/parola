import ParolaCore
import SwiftUI

/// The menu bar of an iPad, and the keys of any keyboard: the Mac's names and keys.
struct AppMenus: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) { FileItems(model: model) }
        CommandGroup(replacing: .appSettings) { SettingsItem(model: model) }
        CommandGroup(replacing: .undoRedo) { UndoItems(model: model) }
        SidebarCommands()
        CommandGroup(after: .sidebar) { ViewItems(model: model) }
        CommandMenu("Recording") { RecordingItems(model: model) }
        CommandMenu("Playback") { PlaybackItems(model: model) }
        CommandMenu("Transcript") { TranscriptItems(model: model) }
    }
}

// One view per menu: what a menu reads in `Commands` itself draws every menu anew.

extension AppModel {
    /// Whether the library and an open recording are what one looks at.
    var isPageInFront: Bool { messagePages.count <= 1 && lastError == nil && !recordingPage.isOpen && settings.onboardingComplete }

    /// The keys of the menus that count from the first press on, for whatever holds the focus of a page.
    var appKeys: [KeyFocus.Key] {
        [
            .init(input: "n", modifiers: .command) { self.startRecordingByKey() },
            .init(input: "o", modifiers: .command) { self.menu.send(.importFiles) },
            .init(input: ",", modifiers: .command) { self.menu.send(.settings) },
            .init(input: "f", modifiers: [.command, .alternate]) { self.menu.send(.searchLibrary) },
        ]
    }

    var pageKeys: [KeyFocus.Key] {
        [
            .init(input: " ") { self.playByKey() },
            .init(input: "z", modifiers: .command) { self.menu.send(.undo) },
            .init(input: "z", modifiers: [.command, .shift]) { self.menu.send(.redo) },
            .init(input: "f", modifiers: .command) { self.menu.send(.find) },
            .init(input: UIKeyCommand.inputDownArrow, modifiers: [.command, .alternate]) { self.menu.send(.nextLine) },
            .init(input: UIKeyCommand.inputUpArrow, modifiers: [.command, .alternate]) { self.menu.send(.previousLine) },
            .init(input: "4", modifiers: [.command, .alternate]) { self.menu.send(.show(.notes)) },
        ]
    }

    fileprivate func startRecordingByKey() {
        guard UIApplication.shared.sheetsOpen == 0, isPageInFront, !coordinator.takePhase.isBusy else { return }
        NotificationCenter.default.post(name: .parolaStartRecording, object: nil)
    }

    fileprivate func playByKey() {
        guard UIApplication.shared.sheetsOpen == 0, menuPage?.hasSound == true, !coordinator.takePhase.isBusy else { return }
        playback.toggle()
    }

    var menuPage: MenuTargets.Page? { isPageInFront && menu.page?.isCovered == false ? menu.page : nil }
}

private struct FileItems: View {
    let model: AppModel

    var body: some View {
        Button("New Recording") { model.startRecordingByKey() }
            .keyboardShortcut("n")
            .disabled(!model.isPageInFront || model.coordinator.takePhase.isBusy)
        Divider()
        Button("Recently Deleted") { model.menu.send(.recentlyDeleted) }
            .keyboardShortcut("6")
            .disabled(!model.isPageInFront)
        Button("Move to Recently Deleted") { model.menu.send(.delete) }
            .keyboardShortcut(.delete)
            .disabled(model.menuPage == nil || model.menu.isTyping)
    }
}

private struct SettingsItem: View {
    let model: AppModel

    var body: some View {
        Button("Settings…") { model.menu.send(.settings) }
            .keyboardShortcut(",")
            .disabled(!model.isPageInFront)
    }
}

/// The last correction, or what is typed in a field. The system would ask whatever has the keyboard, and a page of text doesn't.
private struct UndoItems: View {
    let model: AppModel

    var body: some View {
        let page = model.menu.isTyping ? nil : model.menuPage
        Button(page?.undoTitle ?? String(localized: "Undo")) { run(.undo) { $0.undo() } }
            .keyboardShortcut("z")
            .disabled(!model.menu.isTyping && page?.undoTitle == nil)
        Button(page?.redoTitle ?? String(localized: "Redo")) { run(.redo) { $0.redo() } }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!model.menu.isTyping && page?.redoTitle == nil)
    }

    private func run(_ action: MenuTargets.Action, typed: (UndoManager) -> Void) {
        if let field = UIResponder.inUse, field is any UITextInput {
            field.undoManager.map(typed)
        } else {
            model.menu.send(action)
        }
    }
}

private struct ViewItems: View {
    let model: AppModel

    var body: some View {
        let page = model.menuPage
        Button("Show Transcript") { model.menu.send(.show(.transcript)) }
            .keyboardShortcut("1", modifiers: [.command, .option])
            .disabled(page == nil)
        Button("Show Summary") { model.menu.send(.show(.summary)) }
            .keyboardShortcut("2", modifiers: [.command, .option])
            .disabled(page?.offersSummary != true)
        Button("Show Chat") { model.menu.send(.chat) }
            .keyboardShortcut("3", modifiers: [.command, .option])
            .disabled(page?.offersChat != true)
        Button("Show Notes") { model.menu.send(.show(.notes)) }
            .keyboardShortcut("4", modifiers: [.command, .option])
            .disabled(page == nil)
        Divider()
        Button(page?.showsPanel == true ? "Hide Inspector" : "Show Inspector") { model.menu.send(.panel) }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(page?.showsPanel == nil)
    }
}

private struct RecordingItems: View {
    let model: AppModel

    private var coordinator: TranscriptionCoordinator { model.coordinator }

    /// Its own page, or the bar while that is put aside, with nothing over it.
    private var isInFront: Bool { model.messagePages.count <= (model.recordingPage.isOpen ? 2 : 1) && model.menu.page?.isCovered != true }
    private var runs: Bool { coordinator.takePhase == .recording && isInFront }

    var body: some View {
        Button(coordinator.isPaused ? "Resume" : "Pause") { act { coordinator.setPaused(!coordinator.isPaused) } }
            .keyboardShortcut(model.recordingPage.isOpen && !model.menu.isTyping ? KeyboardShortcut(.space, modifiers: []) : nil)
            .disabled(!runs)
        Button("Add Marker") { act { coordinator.markMoment() } }
            .keyboardShortcut("b")
            .disabled(!runs)
        // Under someone who writes a note, the recording goes on.
        Button("Stop Recording") {
            act {
                if !model.recordingPage.isOpen { model.recordingPage.opensWhenSaved = true }
                coordinator.stopRecording()
            }
        }
        .keyboardShortcut(model.menu.isTyping ? nil : KeyboardShortcut(.return, modifiers: .command))
        .disabled(!runs)
        Divider()
        Button("Show Recording") { act { model.recordingPage.isOpen = true } }
            .disabled(!coordinator.takePhase.isBusy || model.recordingPage.isOpen || !isInFront)
    }

    private func act(_ action: () -> Void) {
        guard UIApplication.shared.sheetsOpen <= (model.recordingPage.isOpen ? 1 : 0) else { return }
        action()
    }
}

private struct PlaybackItems: View {
    let model: AppModel

    private var playback: PlaybackController { model.playback }
    private var hasSound: Bool { model.menuPage?.hasSound == true && !model.coordinator.takePhase.isBusy }

    var body: some View {
        let isReady = hasSound && !model.menu.isTyping
        Button(playback.isPlaying ? "Pause" : "Play") { model.playByKey() }
            .keyboardShortcut(isReady ? KeyboardShortcut(.space, modifiers: []) : nil)
            .disabled(!hasSound)
        Button("Skip Back 5 Seconds") { act { playback.skip(by: -5) } }
            .keyboardShortcut(isReady ? KeyboardShortcut(.leftArrow) : nil)
            .disabled(!hasSound)
        Button("Skip Forward 5 Seconds") { act { playback.skip(by: 5) } }
            .keyboardShortcut(isReady ? KeyboardShortcut(.rightArrow) : nil)
            .disabled(!hasSound)
        Divider()
        Button("Faster") { act { change(by: 1) } }
            .keyboardShortcut(isReady ? KeyboardShortcut(">", modifiers: []) : nil)
            .disabled(!hasSound || rate(by: 1) == nil)
        Button("Slower") { act { change(by: -1) } }
            .keyboardShortcut(isReady ? KeyboardShortcut("<", modifiers: []) : nil)
            .disabled(!hasSound || rate(by: -1) == nil)
        Toggle("Skip Silences", isOn: Bindable(model.settings).skipSilences)
            .disabled(!hasSound)
    }

    private func act(_ action: () -> Void) {
        guard UIApplication.shared.sheetsOpen == 0 else { return }
        action()
    }

    private func rate(by step: Int) -> Float? {
        let rates = TranscriptDetailView.playbackRates
        return step > 0 ? rates.first { $0 > playback.rate } : rates.last { $0 < playback.rate }
    }

    private func change(by step: Int) { if let rate = rate(by: step) { playback.setRate(rate) } }
}

private struct TranscriptItems: View {
    let model: AppModel

    var body: some View {
        let page = model.menuPage
        let hasLine = page?.hasLine == true
        let isTyping = model.menu.isTyping, stays = isTyping && page?.isCorrecting != true
        Button("Next Line") { model.menu.send(.nextLine) }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(page?.hasSound != true || page?.hasWords != true || stays)
        Button("Previous Line") { model.menu.send(.previousLine) }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(page?.hasSound != true || page?.hasWords != true || stays)
        Button("Edit Text…") { model.menu.send(.editLine) }
            .keyboardShortcut("t", modifiers: [.command, .option])
            .disabled(!hasLine || page?.canEdit != true || isTyping)
        Button("Favorite") { model.menu.send(.favorite) }
            .keyboardShortcut("d")
            .disabled(!hasLine)
        Divider()
        Button("Rename…") { model.menu.send(.rename) }
            .disabled(page == nil)
        Button("Labels…") { model.menu.send(.labels) }
            .disabled(page == nil)
        Button("Speakers…") { model.menu.send(.speakers) }
            .disabled(page?.hasSpeakers != true)
        Button("Trim Audio…") { model.menu.send(.trim) }
            .disabled(page?.hasSound != true)
        Divider()
        Button("Copy Transcript") { model.menu.send(.copy) }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(page?.hasWords != true)
        Button("Copy with Timestamps") { model.menu.send(.copyStamped) }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(page?.hasWords != true)
    }
}
