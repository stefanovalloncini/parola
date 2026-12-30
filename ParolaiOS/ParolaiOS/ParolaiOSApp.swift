import CoreSpotlight
import SwiftUI
import AppIntents
import ParolaCore

@main
struct ParolaiOSApp: App {
    @UIApplicationDelegateAdaptor(SystemMenus.self) private var systemMenus
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        let model = UITestHarness.isActive ? UITestHarness.makeModel() : AppModel()
        #else
        let model = AppModel()
        #endif
        model.registerIntentPerformers()
        SystemMenus.model = model
        if !LibraryStore.isTestProcess {
            model.keepModelsOutOfBackup()
            model.resumeUnfinishedDownloads()
            model.recoverInflightTakes()
            model.requeueInterruptedImports()
            model.startWidgetPublishing()
            model.startBackgroundRuns()
            Task { await model.iCloud?.startIfOn() }
        }
        model.endStaleRecordingActivities()
        Task.detached(priority: .utility) { TranscriptShareFile.clearFolders() }
        _model = State(initialValue: model)
    }

    var body: some Scene {
        WindowGroup {
            AppRoot()
                .environment(model)
                .environment(model.playback)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { model.coordinator.leftScreen() }
                    if phase == .active {
                        model.coordinator.cameBack()
                        model.intelligence.refresh()
                        model.refreshLibraryIfChangedElsewhere()
                        model.dictation.resetStaleState()
                        model.endStaleRecordingActivities()
                        model.takeCompression.run()
                        if let sync = model.iCloud { Task { await sync.look() } }
                        model.coordinator.transcribeWaitingTakes()
                        Task { await model.retryMissingCardMetadata() }
                        Task { await model.importShareInbox() }
                    }
                    if phase == .background, !model.dictation.isActive {
                        Task { await model.coordinator.releaseModelsInBackground() }
                    }
                }
        }
        .commands { AppMenus(model: model) }
    }
}

struct ParolaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartRecordingIntent(),
            phrases: ["Start recording in \(.applicationName)"],
            shortTitle: "Start Recording",
            systemImageName: "record.circle"
        )
        AppShortcut(
            intent: OpenLastTranscriptIntent(),
            phrases: [
                "Open my last \(.applicationName) transcript",
                "Show last transcript in \(.applicationName)"
            ],
            shortTitle: "Open Last Transcript",
            systemImageName: "doc.text"
        )
        AppShortcut(
            intent: SearchTranscriptsIntent(),
            phrases: ["Search \(.applicationName) transcripts"],
            shortTitle: "Search Transcripts",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: AddToNoteIntent(),
            phrases: ["Add to a note in \(.applicationName)"],
            shortTitle: "Add to Note",
            systemImageName: "note.text.badge.plus"
        )
        AppShortcut(
            intent: GetTranscriptSummaryIntent(),
            phrases: ["Get a \(.applicationName) summary"],
            shortTitle: "Get Summary",
            systemImageName: "text.quote"
        )
        AppShortcut(
            intent: AskLibraryIntent(),
            phrases: ["Ask \(.applicationName) about my recordings", "Ask my \(.applicationName) library"],
            shortTitle: "Ask Library",
            systemImageName: "sparkles"
        )
    }
}

private struct AppRoot: View {
    @Environment(AppModel.self) private var model
    @State private var deferOnboarding = false

    var body: some View {
        Group {
            if shouldShowOnboarding {
                OnboardingFlow(onFinish: {})
                    .transition(.opacity)
            } else {
                RootView()
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.35), value: shouldShowOnboarding)
        .preferredColorScheme(model.settings.appearance.colorScheme)
        .task { model.startCrashReporting() }
        .sheet(item: Bindable(model).crashReportOffer) { report in
            CrashReportSheet(
                report: report,
                file: model.crashReportOfferFile,
                dismiss: { model.crashReportOffer = nil }
            )
            .halfHeightSheet()
        }
        #if PAROLA_KEYBOARD
        .fullScreenCover(isPresented: Binding(
            get: { model.dictation.showsScreen },
            set: { model.dictation.showsScreen = $0 }
        )) {
            DictationScreen().environment(model)
        }
        #endif
        .onOpenURL { url in
            if !model.settings.onboardingComplete {
                deferOnboarding = true
            }
            Task { await model.handleIncoming(url: url) }
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            guard let id = SpotlightOpenURL.entryID(from: activity) else { return }
            if !model.settings.onboardingComplete {
                deferOnboarding = true
            }
            model.pendingOpenEntryID = id
        }
        .onChange(of: model.settings.onboardingComplete) { _, completed in
            if completed {
                Task { await model.importShareInbox() }
            } else {
                deferOnboarding = false
            }
        }
    }

    private var shouldShowOnboarding: Bool {
        !model.settings.onboardingComplete && !deferOnboarding
    }
}
