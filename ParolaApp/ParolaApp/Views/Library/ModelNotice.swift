import SwiftUI
import ParolaCore

/// The model Parola suggests, then whatever is coming down, then word that it is here or why it isn't.
struct ModelNotice: View {
    let offers: Bool

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let arrivalSeconds: Double = 5

    private enum Face: Equatable {
        case coming(String, following: Int)
        case stopped(String)
        case repair(String)
        case away
        case arrived(String)
        case offer(String)
    }

    private var downloads: ModelDownload { model.modelDownload }

    /// Nil until the scan has said which models are here.
    private var face: Face? {
        if let current = downloads.lane.current ?? downloads.lane.downloads.first {
            return .coming(current.id, following: downloads.lane.downloads.count - 1)
        }
        if let failed = downloads.stoppedIDs.first(where: { downloads.failures[$0] != nil }) { return .stopped(failed) }
        if let arrived = downloads.arrivedID { return .arrived(arrived) }
        guard !model.availableModels.isEmpty else { return nil }
        if downloads.folderIsAway { return .away }
        let selected = model.settings.selectedModel
        if downloads.needsRepair(selected) { return .repair(selected) }
        guard offers else { return nil }
        let downloaded = model.availableModels.filter { $0.isInstalled && ModelCatalog.variant(id: $0.name)?.engineID != .appleSpeech }
        return downloads.offer(selected: selected, downloaded: downloaded.map(\.name)).map(Face.offer)
    }

    var body: some View {
        let face = face
        Group {
            switch face {
            case .coming(let id, let following): coming(id, following: following)
            case .stopped(let id): stopped(id)
            case .repair(let id): repair(id)
            case .away: away
            case .arrived(let id): arrival(id)
            case .offer(let id): offer(id)
            case nil: EmptyView()
            }
        }
        .animation(reduceMotion ? nil : DS.Motion.listRows, value: face)
    }

    @ViewBuilder
    private func coming(_ id: String, following: Int) -> some View {
        if let download = downloads.lane.download(id) {
            strip("arrow.down.circle") {
                Text("Downloading \(download.title)")
                    .pageStripTitle()
                DownloadProgress(download: download, lane: downloads.lane, leaf: "ModelCard")
                if downloads.takesOver(id) {
                    Text("\(IntakeSummary.compactModelLabel(AppModel.modelLabel(model.settings.selectedModel))) does the writing until it's here.")
                        .pageStripLine()
                }
                if following > 0 {
                    Text("\(following) more after this")
                        .pageStripLine()
                }
            } action: { EmptyView() }
        }
    }

    private func stopped(_ id: String) -> some View {
        strip("exclamationmark.triangle") {
            Text("\(AppModel.modelLabel(id)) isn't here yet")
                .pageStripTitle()
            Text(verbatim: downloads.failures[id] ?? "")
                .pageStripLine()
        } action: {
            buttons(
                "Not Now", leaf: "Dismiss", dismiss: { downloads.forgetFailure(of: id) },
                "Try Again", leaf: "TryAgain", action: { model.downloadModel(id) }
            )
        }
    }

    private func repair(_ id: String) -> some View {
        strip("exclamationmark.triangle") {
            Text("\(AppModel.modelLabel(id)) needs a few files again")
                .pageStripTitle()
            Text(verbatim: DownloadText.repairNote(downloads.incomplete[id]?.reason ?? .damaged))
                .pageStripLine()
        } action: {
            Button(downloads.incomplete[id]?.reason == .outdated ? "Update" : "Repair") { model.downloadModel(id) }
                .buttonStyle(DSPillButtonStyle(kind: .primary, size: .compact))
                .axLeaf("ModelCard.Button.Repair")
        }
    }

    private var away: some View {
        strip("externaldrive.badge.xmark") {
            Text("Your models aren't here right now")
                .pageStripTitle()
            Text("Your models folder is on a disk that isn't connected. Connect it, or choose another folder. Your default model stays chosen.")
                .pageStripLine()
        } action: {
            Button("Open Settings") { model.openSettings(route: .localModels) }
                .buttonStyle(DSPillButtonStyle(kind: .secondary, size: .compact))
                .axLeaf("ModelCard.Button.OpenSettings")
        }
    }

    private func offer(_ id: String) -> some View {
        let bytes = ModelCatalog.variant(id: id)?.sizeBytes ?? 0
        return strip("arrow.down.circle", inset: DS.Spacing.snug) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.small) { offerWords(id, bytes: bytes) }
                VStack(alignment: .leading, spacing: DS.Spacing.hair) { offerWords(id, bytes: bytes) }
            }
            .help("\(AppModel.modelLabel(id)) downloads \(AppFormat.byteSize(bytes)) once. Until it's here, Apple Speech does the writing.")
            if let room = DownloadText.roomNote(bytes: bytes, free: model.modelsDiskSpace?.freeBytes) {
                Text(verbatim: room)
                    .pageStripLine()
            }
        } action: {
            buttons(
                "Not Now", leaf: "NotNow", dismiss: { downloads.declineOffer() },
                "Download", leaf: "Download", action: { model.downloadModel(id, replacing: model.settings.selectedModel) }
            )
        }
    }

    @ViewBuilder
    private func offerWords(_ id: String, bytes: Int64) -> some View {
        Text("A model that makes fewer mistakes")
            .pageStripTitle()
        Text(verbatim: "\(AppModel.modelLabel(id)) · \(AppFormat.byteSize(bytes))")
            .pageStripLine()
    }

    private func arrival(_ id: String) -> some View {
        strip("checkmark.circle") {
            Text("\(AppModel.modelLabel(id)) is ready.")
                .pageStripTitle()
            if model.settings.selectedModel == id {
                Text("Parola uses it from now on.")
                    .pageStripLine()
            }
        } action: { EmptyView() }
        .task {
            try? await Task.sleep(for: .seconds(Self.arrivalSeconds))
            if !Task.isCancelled { downloads.forgetArrival() }
        }
    }

    private func strip(
        _ symbol: String, inset: CGFloat = DS.Spacing.regular, @ViewBuilder text: () -> some View, @ViewBuilder action: () -> some View
    ) -> some View {
        PageStrip(inset: inset) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(DS.Color.accent)
                .accessibilityHidden(true)
        } text: { text() } action: { action() }
            .padding(.top, DS.Spacing.regular)
            .transition(.opacity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Model")
            .axBranch("ModelCard")
    }

    private func buttons(
        _ refuse: LocalizedStringKey, leaf refuseLeaf: String, dismiss: @escaping () -> Void,
        _ go: LocalizedStringKey, leaf goLeaf: String, action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: DS.Spacing.small) {
            Button(refuse, action: dismiss)
                .buttonStyle(DSPillButtonStyle(kind: .secondary, size: .compact))
                .axLeaf("ModelCard.Button.\(refuseLeaf)")
            Button(go, action: action)
                .buttonStyle(DSPillButtonStyle(kind: .primary, size: .compact))
                .axLeaf("ModelCard.Button.\(goLeaf)")
        }
        .fixedSize()
    }
}
