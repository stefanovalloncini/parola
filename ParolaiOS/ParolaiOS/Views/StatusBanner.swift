import ParolaCore
import SwiftUI

enum StatusBannerCopy {
    /// What is being done, and how far along it is when that can be counted.
    static func text(
        for phase: TranscriptionCoordinator.Phase, stage: TranscribeStage? = nil, fraction: Double? = nil, bundle: Bundle = .main
    ) -> String? {
        switch phase {
        case .idle, .recording:
            return nil
        case .downloadingModel(let name, let progress):
            return String(localized: "Downloading \(modelLabel(name)) · \(AppFormat.percent(progress))", bundle: bundle)
        case .finishing:
            return String(localized: "Finishing the recording…", bundle: bundle)
        case .loadingModel(let name):
            return String(localized: "Loading \(modelLabel(name))…", bundle: bundle)
        case .transcribing:
            return transcribing(stage: stage, fraction: fraction, bundle: bundle)
        case .failed(let message):
            return message
        }
    }

    private static func transcribing(stage: TranscribeStage?, fraction: Double?, bundle: Bundle) -> String {
        switch stage {
        case nil: return String(localized: "Loading model…", bundle: bundle)
        case .preparingAudio: return String(localized: "Preparing…", bundle: bundle)
        case .checkingSignOffs: return String(localized: "Checking the endings…", bundle: bundle)
        case .checkingLanguages: return String(localized: "Checking for other languages…", bundle: bundle)
        case .transcribing, .detectingSpeakers, .mixingTracks:
            guard let fraction else { return String(localized: "Transcribing…", bundle: bundle) }
            return String(localized: "Transcribing · \(AppFormat.percent(fraction))", bundle: bundle)
        }
    }

    /// A run that has got to its speakers before their models have.
    @MainActor
    static func waiting(for speakers: Download, bundle: Bundle = .main) -> String {
        let step = DownloadText.speakerStep(speakers, bundle: bundle)
        return speakers.state == .running ? step + " · " + AppFormat.percent(speakers.fraction) : step
    }

    static func waiting(_ files: Int, bundle: Bundle = .main) -> String? {
        switch files {
        case ..<1: nil
        case 1: String(localized: "1 file is waiting to start.", bundle: bundle)
        default: String(localized: "\(files) files are waiting to start.", bundle: bundle)
        }
    }

    static func isError(for phase: TranscriptionCoordinator.Phase) -> Bool {
        if case .failed = phase { return true }
        return false
    }

    private static func modelLabel(_ id: String) -> String {
        ModelCatalog.variant(id: id)?.displayName ?? id
    }
}

/// What Parola is busy with, over the library: the file, how far it is, and what waits behind it.
struct StatusBanner: View {
    let phase: TranscriptionCoordinator.Phase
    let progress: FileRunProgress
    /// The file being run; a recording being saved has none.
    var name: String?
    var copying: String?
    var waiting = 0
    /// What the person should know while it runs, such as that the app has to stay open.
    var note: String?
    /// Opens what it names.
    var open: (() -> Void)?
    var stop: (() -> Void)?
    var dismiss: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if StatusBannerCopy.isError(for: phase) {
            card { failure }
        } else if phase != .recording, phase.isBusy || copying != nil || waiting > 0 {
            card { work }
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bannerCard()
    }

    private var layout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: DS.Spacing.regular))
    }

    private var failure: some View {
        layout {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(StatusBannerCopy.text(for: phase) ?? "")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opensOnTap(open)
            if let dismiss { bannerButton("Dismiss", action: dismiss) }
        }
        .accessibilityElement(children: .combine)
    }

    private var work: some View {
        layout {
            VStack(alignment: .leading, spacing: DS.Spacing.tight) {
                if let title {
                    Text(verbatim: title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                }
                if phase.isBusy {
                    RunStep(phase: phase, progress: progress)
                } else if copying != nil {
                    WaitingLine { Text("Copying the file…") }
                }
                if let waitingText = StatusBannerCopy.waiting(waiting) {
                    Text(waitingText)
                }
                if let note { Text(verbatim: note) }
            }
            .font(title == nil ? .subheadline : .footnote)
            .foregroundStyle(title == nil ? .primary : .secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opensOnTap(open)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            if phase.isBusy, let stop { bannerButton("Stop", action: stop) }
        }
    }

    private var title: String? {
        if phase == .finishing { return nil }
        return phase.isBusy ? name : copying
    }
}

private func bannerButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(title, action: action)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(DS.Color.accentInk)
        .frame(minHeight: 44)
        .padding(.vertical, -DS.Spacing.small)
}

/// The step a run is at. Alone in reading the run's percent, so nothing around it redraws.
struct RunWords: View {
    @Environment(AppModel.self) private var model
    let phase: TranscriptionCoordinator.Phase
    let progress: FileRunProgress

    var body: some View {
        if let speakers = model.speakerModels.awaited(by: progress) {
            Text(verbatim: StatusBannerCopy.waiting(for: speakers)).monospacedDigit()
            if speakers.state == .metered {
                Button("Download Anyway") { model.downloadAnyway(speakers.id) }
            }
        } else {
            step
        }
    }

    private var step: some View {
        Text(StatusBannerCopy.text(for: phase, stage: progress.stage, fraction: progress.fraction) ?? "").monospacedDigit()
    }
}

/// The step a run is at, with a bar once there is something to count.
struct RunStep: View {
    @Environment(AppModel.self) private var model
    let phase: TranscriptionCoordinator.Phase
    let progress: FileRunProgress

    var body: some View {
        let words = RunWords(phase: phase, progress: progress)
        if let fraction {
            VStack(alignment: .leading, spacing: DS.Spacing.snug) {
                words
                ProgressView(value: fraction)
                    .tint(DS.Color.accentFill)
                    .accessibilityHidden(true)
            }
        } else {
            WaitingLine { words }
        }
    }

    private var fraction: Double? {
        if let speakers = model.speakerModels.awaited(by: progress) { return speakers.fraction }
        return switch phase {
        case .downloadingModel(_, let fraction): fraction
        case .transcribing: progress.fraction
        default: nil
        }
    }
}

/// Words for something that can't be counted, after a spinner.
private struct WaitingLine<Words: View>: View {
    @ViewBuilder let words: Words

    var body: some View {
        HStack(spacing: DS.Spacing.small) {
            ProgressView().controlSize(.small)
            words
        }
    }
}

/// Something that ended while its reader was elsewhere, until they open it or send it away.
struct ReadyBanner: View {
    let text: String
    var open: (() -> Void)?
    let dismiss: () -> Void

    var body: some View {
        MessageBanner(symbol: "checkmark.circle.fill", tint: DS.Color.accentInk, text: text, title: "Open", action: open, opensOnTap: true, dismiss: dismiss)
    }
}

/// What has just gone to Recently Deleted, with the way back. It leaves on its own, but not before VoiceOver has come to it.
struct DeletedBanner: View {
    let offer: LibraryDeletions.Offer
    let undo: () -> Void
    let dismiss: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        MessageBanner(symbol: "trash", tint: .secondary, text: text, title: "Undo", action: undo, dismiss: dismiss)
            .onChange(of: offer.id, initial: true) { _, _ in AccessibilityNotification.Announcement(text).post() }
            .task(id: offer.id) {
                guard !voiceOver, (try? await Task.sleep(for: .seconds(10))) != nil else { return }
                dismiss()
            }
    }

    private var text: String {
        let count = offer.entries.count
        return count == 1 ? String(localized: "Recording deleted") : String(localized: "\(count) recordings deleted")
    }
}

private struct MessageBanner: View {
    let symbol: String
    let tint: Color
    let text: String
    let title: LocalizedStringKey
    var action: (() -> Void)?
    /// Its action opens what it names, so all of it does.
    var opensOnTap = false
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: DS.Spacing.regular) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opensOnTap(opensOnTap ? action : nil)
            if let action { bannerButton(title, action: action) }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, -DS.Spacing.small)
            .padding(.trailing, -DS.Spacing.regular)
            .accessibilityLabel(Text("Dismiss"))
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .bannerCard()
    }
}

/// A model on its way, or waiting for Wi-Fi, while nothing else is going on.
struct DownloadBanner: View {
    let download: Download
    let open: () -> Void
    let downloadAnyway: () -> Void

    var body: some View {
        HStack(spacing: DS.Spacing.regular) {
            VStack(alignment: .leading, spacing: DS.Spacing.tight) {
                Text(verbatim: download.title)
                    .font(.subheadline.weight(.semibold))
                if download.state == .running {
                    ProgressView(value: download.fraction)
                        .tint(DS.Color.accentFill)
                        .accessibilityHidden(true)
                }
                Text(verbatim: download.isHeldUp ? DownloadText.heldUp(download.state) : DownloadText.line(for: download))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opensOnTap(open)
            .accessibilityElement(children: .combine)
            if download.state == .metered { bannerButton("Download Now", action: downloadAnyway) }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .bannerCard()
    }
}

private extension View {
    @ViewBuilder
    func opensOnTap(_ open: (() -> Void)?) -> some View {
        if let open {
            contentShape(Rectangle())
                .onTapGesture(perform: open)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, open)
        } else {
            self
        }
    }

    func bannerCard() -> some View {
        padding(.horizontal, DS.Spacing.medium)
            .padding(.vertical, DS.Spacing.regular)
            .glassEffect(.regular, in: .rect(cornerRadius: DS.Radius.card))
            .padding(.horizontal, DS.Layout.screenMargin)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

extension SpeakerModelDownloads {
    /// The speaker models still on their way when a run needs them.
    func awaited(by progress: FileRunProgress) -> Download? {
        progress.stage == .detectingSpeakers ? forFiles : nil
    }
}
