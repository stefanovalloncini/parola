import Foundation
import SwiftUI
import ParolaCore

/// What is happening to the text of a recording, without anyone doing more for it.
enum TextStage {
    case writing, waiting
}

extension AppModel {
    func refreshModelList(scan: @escaping @Sendable () -> ModelScan = { ModelStore.shared.scan() }) {
        speakerModels.refresh()
        modelListTask?.cancel()
        modelListTask = Task { [weak self] in
            let found = await Task.detached(priority: .utility, operation: scan).value
            guard !Task.isCancelled else { return }
            self?.incompleteModels = found.incomplete
            self?.downloadLane.letThrough(Set(found.installed.map(\.name)))
            self?.installModelList(found.listedCatalog)
            self?.coordinator.transcribeWaitingTakes()
            self?.prepareChosenModel()
        }
    }

    /// The model that writes the recordings and the one that reads them again, mostly the same.
    func prepareChosenModel() {
        guard !LibraryStore.isTestProcess else { return }
        modelPreparation.prepare(settings.recordsWithModel ? [settings.takeModel(), settings.modelName] : [settings.modelName])
    }

    /// The chosen model is neither on this device nor on its way. A damaged or an outdated one is here, and its page says what it needs.
    var lacksChosenModel: Bool {
        let id = settings.modelName
        guard downloadLane.download(id) == nil, availableModels.contains(where: { $0.name == id && !$0.isInstalled }) else { return false }
        return incompleteModels[id].map { $0.reason == .interrupted && !$0.isComing } ?? true
    }

    private func installModelList(_ listed: [ModelInfo]) {
        availableModels = Self.inOrder(listed, languages: settings.spokenLanguages)
        if !availableModels.contains(where: { $0.name == settings.modelName }) {
            settings.modelName = UserSettings.defaultModelID()
        }
        refreshModelStorage(for: listed.filter(\.isInstalled).map(\.name))
    }

    /// The recommended model, then the others from the most to the least accurate, with the English-only ones last.
    static func inOrder(_ models: [ModelInfo], languages: [String] = OnboardingModelChoices.phoneLanguages) -> [ModelInfo] {
        let recommended = OnboardingModelChoices.recommended(in: ModelCatalog.all, languages: languages)?.id
        func rank(_ model: ModelInfo) -> (Int, Int, Int) {
            let quality = ModelCatalog.variant(id: model.name)?.qualityTier ?? .good
            return (model.name == recommended ? 0 : model.isMultilingual ? 1 : 2, -quality.rawValue, -(model.approximateSizeBytes ?? 0))
        }
        return models.map { ($0, rank($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private func refreshModelStorage(for installed: [String]) {
        storageTask?.cancel()
        storageTask = Task { [weak self] in
            let (sizes, free) = await Task.detached(priority: .utility) { () -> ([String: Int], Int64?) in
                var sizes: [String: Int] = [:]
                for name in installed where ModelCatalog.variant(id: name)?.engineID != .appleSpeech {
                    if let bytes = ModelStore.shared.sizeOnDisk(name) { sizes[name] = bytes }
                }
                return (sizes, ModelStore.shared.diskSpace()?.freeBytes)
            }.value
            guard !Task.isCancelled else { return }
            self?.modelDiskBytes = sizes
            self?.freeDiskBytes = free
        }
    }

    /// Models can be downloaded again, so iCloud Backup leaves their folder out.
    func keepModelsOutOfBackup() {
        var folder = ModelStore.shared.directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    /// `asks` off, a download that may cost the person waits in line for Wi-Fi instead of asking.
    func downloadModel(_ name: String, asks: Bool = true) {
        guard modelDownloadTasks[name] == nil, !ModelStore.shared.isInstalled(name) else { return }
        modelFailures[name] = nil
        modelDownloadTasks[name] = Task { [weak self] in
            guard let self else { return }
            let answer = asks ? await downloadGate.answer(of: name, for: .model) : .onWiFi
            if answer != .no {
                do {
                    try await fetchModel(name)
                    // Shared files that were told to wait for it are still in the Inbox.
                    if name == settings.modelName { Task { await importShareInbox() } }
                } catch is CancellationError {
                    try? await ModelStore.shared.discardUnfinishedDownload(variant: name)
                } catch {
                    modelFailures[name] = FailureText.message(for: error)
                }
            }
            modelDownloadTasks[name] = nil
            refreshModelList()
        }
    }

    /// Brings a model down in the lane, so the Models page shows it whoever asked. iOS suspends the app soon after the screen locks,
    /// so the screen stays on while bytes come in, and not while the download is paused or waits.
    func fetchModel(_ name: String, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let fetch: DownloadLane.Work = { report in
            _ = try await ScreenAwake.during {
                try await ModelStore.shared.download(variant: name) { fraction in
                    report(fraction)
                    progress(fraction)
                }
            }
        }
        let agreed = downloadGate.hasAgreed(to: name)
        guard downloadLane.download(name) == nil else {
            if agreed { downloadLane.useAnyLine(name) }
            return try await MeteredLines.$allowed.withValue(agreed) { try await fetch { _ in } }
        }
        defer { downloadGate.forgetAnswer(for: name) }
        let bytes = ModelCatalog.variant(id: name)?.sizeBytes ?? 0
        let held = incompleteModels[name].map { $0.reason == .interrupted ? $0.heldBytes : 0 } ?? 0
        try await downloadLane.run(
            name, title: AppModel.modelLabel(name), bytes: bytes, from: bytes > 0 ? min(0.99, Double(held) / Double(bytes)) : 0,
            onAnyLine: agreed, work: fetch
        )
    }

    /// The speech model being fetched, or held up, as the library shows it.
    var speechModelOnItsWay: Download? {
        guard let current = downloadLane.current, ModelCatalog.variant(id: current.id) != nil else { return nil }
        return current
    }

    /// The recording whose text is being written. While somebody is still asked about its model, none is.
    var writingEntryID: LibraryEntry.ID? { asksAboutRun ? nil : coordinator.transcribingEntryID }

    /// A run stands still until the question about its model has an answer.
    var asksAboutRun: Bool {
        switch downloadGate.pending?.purpose {
        case .savedRecording, .transcribingAgain, .file: true
        default: false
        }
    }

    func textWork(on id: LibraryEntry.ID) -> TextStage? {
        if writingEntryID == id {
            if case .downloadingModel = coordinator.filePhase { return .waiting }
            return .writing
        }
        return settings.takesWaitingForText[id] == nil ? nil : .waiting
    }

    /// Whether a recording gets its text without anyone doing something: a model is here, or on its way.
    func textIsComing(for id: LibraryEntry.ID) -> Bool {
        settings.takesWaitingForText[id] != nil && (coordinator.isModelInstalled(settings.modelName) || speechModelOnItsWay != nil)
    }

    /// The person's yes to the connection there is, for a download that waits for Wi-Fi.
    func downloadAnyway(_ name: String) {
        downloadGate.agree(to: name)
        downloadLane.useAnyLine(name)
    }

    /// Goes on with what was coming down when the app was closed. Without Wi-Fi it waits in line: a question would come out of nowhere.
    func resumeUnfinishedDownloads() {
        guard settings.onboardingComplete else { return }
        for id in downloadLane.unfinishedAtQuit where ModelCatalog.shippedVariant(id: id) != nil && ModelCatalog.isListed(id, installed: false) {
            downloadModel(id, asks: false)
        }
        Task { if await !downloadLane.isMetered() { speakerModels.resumeUnfinished() } }
    }

    /// The downloads that ended without their model, or that an earlier launch left unfinished.
    var stoppedModels: [ModelInfo] {
        availableModels.filter { entry in
            guard downloadLane.download(entry.name) == nil, !entry.isInstalled, incompleteModels[entry.name]?.isComing != true else { return false }
            return modelFailures[entry.name] != nil || incompleteModels[entry.name]?.reason == .interrupted
        }
    }

    func giveUpModelDownload(_ name: String) {
        modelFailures[name] = nil
        Task {
            try? await ModelStore.shared.discardUnfinishedDownload(variant: name)
            refreshModelList()
        }
    }

    @discardableResult
    func deleteModel(_ name: String, in store: ModelStore = .shared) -> Task<Void, Never>? {
        guard modelsBeingDeleted.insert(name).inserted else { return nil }
        return Task { [weak self] in
            await self?.coordinator.modelResidency.free(name)
            try? store.deleteLeftovers(variant: name)
            try? store.delete(variant: name)
            self?.modelsBeingDeleted.remove(name)
            self?.refreshModelList()
        }
    }
}
