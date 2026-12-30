import ParolaCore
import SwiftUI

/// What the page of a recording shows while its speakers are looked for.
enum SpeakerStep {
    case detecting
    case downloading(Download)
}

extension AppModel {
    /// Nil while there is nothing to say: what the setting asked for waits for its turn, and for Wi-Fi, without a word.
    func speakerStep(for id: LibraryEntry.ID) -> SpeakerStep? {
        let speakers = coordinator.speakers
        if speakers.runningID == id { return .detecting }
        guard speakers.isWaiting(id) else { return nil }
        let isAsked = speakers.isAsked(for: id)
        if let download = speakerModels.forFiles, isAsked || download.state == .running { return .downloading(download) }
        return isAsked ? .detecting : nil
    }
}

struct SpeakerStepWords: View {
    let step: SpeakerStep
    @Environment(AppModel.self) private var model

    var body: some View {
        switch step {
        case .detecting:
            Text("Detecting speakers…")
        case .downloading(let download):
            Text(verbatim: StatusBannerCopy.waiting(for: download))
            if download.state == .metered {
                Button("Download Anyway") { model.downloadAnyway(download.id) }.quietButton()
            }
        }
    }
}

/// How many people somebody said there are, before the names that no longer fit go.
struct SpeakerQuestion: Equatable {
    var people: Int?
}

/// The Mac's choice of how many people speak, as a menu in a recording's own.
struct DetectSpeakersMenu: View {
    let isAgain: Bool
    let detect: (Int?) -> Void

    var body: some View {
        Menu {
            Section("Number of speakers") {
                Button("Auto") { detect(nil) }
                ForEach(2...8, id: \.self) { people in
                    Button { detect(people) } label: { Text(verbatim: "\(people)") }
                }
            }
        } label: {
            Label(isAgain ? "Detect Speakers Again" : "Detect Speakers", systemImage: "person.wave.2")
        }
    }
}

/// Why a recording that should have speakers has none, or none yet, and what came of looking for them while its page was closed.
struct SpeakersNote: View {
    let entry: LibraryEntry
    let transcript: Transcript
    @Environment(AppModel.self) private var model

    var body: some View {
        if let text {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: text)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let heldUp, heldUp.state == .metered {
                    Button { model.downloadAnyway(heldUp.id) } label: {
                        Text("Download Anyway")
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
            .font(.footnote)
            .padding(.top, DS.Spacing.tight)
        } else if isOffered {
            HStack(spacing: DS.Spacing.small) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DS.Spacing.small) { offer }
                    VStack(alignment: .leading, spacing: 0) { offer }
                }
                Button { model.settings.knowsOfSpeakers = true } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Dismiss"))
            }
            .font(.footnote)
            // A finger's height to tap, a line's height to look at.
            .padding(.vertical, -DS.Spacing.regular)
            .padding(.top, DS.Spacing.tight)
        }
    }

    @ViewBuilder
    private var offer: some View {
        Text("More than one voice?").foregroundStyle(.secondary)
        Button { model.coordinator.speakers.ask(for: entry.id, people: nil) } label: {
            Text("Detect speakers")
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    /// Below this a recording is a note to oneself.
    private static let longEnough = 120.0

    private var isOffered: Bool {
        let settings = model.settings, speakers = model.coordinator.speakers
        let seconds = entry.durationSeconds ?? transcript.durationSeconds ?? 0
        return !settings.knowsOfSpeakers && !settings.detectsSpeakers && seconds > Self.longEnough && !speakers.isTooLong(seconds)
            && !transcript.segments.isEmpty && transcript.uniqueSpeakers.isEmpty && AppModel.hasStoredAudio(entry)
            && entry.category != .dictation && !speakers.isWaiting(entry.id) && model.coordinator.transcribingEntryID != entry.id
    }

    /// The models it waits for, while they wait themselves.
    private var heldUp: Download? { model.coordinator.speakers.isWaiting(entry.id) ? model.speakerModels.forFiles : nil }

    private var text: String? {
        let speakers = model.coordinator.speakers
        if let message = speakers.message(about: entry.id) { return message }
        guard !transcript.segments.isEmpty, transcript.uniqueSpeakers.isEmpty, AppModel.hasStoredAudio(entry), model.speakerStep(for: entry.id) == nil else { return nil }
        if let heldUp { return StatusBannerCopy.waiting(for: heldUp) }
        if speakers.isTooLong(entry.durationSeconds ?? transcript.durationSeconds) {
            return model.settings.detectsSpeakers ? SpeakerRuns.tooLong(speakers.longestSeconds) : nil
        }
        guard transcript.speakersSkipped != nil else { return nil }
        return String(localized: "Parola couldn't detect the speakers. To try again, choose Detect Speakers in the ⋯ menu.")
    }
}

/// Keeps an open transcript in step with its speakers.
private struct SpeakerDetection: ViewModifier {
    let entryID: LibraryEntry.ID
    let isEditing: Bool
    @Binding var question: SpeakerQuestion?
    let reload: () async -> Void
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .alert("Detect the speakers again?", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { asked in
                Button("Detect Speakers Again") { model.coordinator.speakers.ask(for: entryID, people: asked.people) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The names you gave stay with the voices they fit. A name that fits none is lost.")
            }
            .onChange(of: model.coordinator.speakers.landing) { _, landing in
                if landing?.entryID == entryID { Task { await reload() } }
            }
            .onChange(of: isEditing) { _, isEditing in model.coordinator.speakers.openLine = isEditing ? entryID : nil }
            .onDisappear {
                if model.coordinator.speakers.openLine == entryID { model.coordinator.speakers.openLine = nil }
                model.coordinator.speakers.messageWasSeen(about: entryID)
            }
    }
}

extension View {
    func speakerDetection(
        of entryID: LibraryEntry.ID, isEditing: Bool, question: Binding<SpeakerQuestion?>, reload: @escaping () async -> Void
    ) -> some View {
        modifier(SpeakerDetection(entryID: entryID, isEditing: isEditing, question: question, reload: reload))
    }
}

/// The first labels put a name over every line, which would push the ones being read off the screen.
private struct ReadingPlace<Lines: Sequence<TranscriptSegment.ID>>: ViewModifier {
    let showsNames: Bool
    let lines: Lines
    let proxy: ScrollViewProxy
    @State private var seen = Seen()

    /// Not observed: it changes with every scroll, and nothing is drawn from it.
    private final class Seen {
        /// Apart with names and without: the lines are laid out anew, and seen anew, before the change is told.
        var lines: [Bool: Set<TranscriptSegment.ID>] = [:]
    }

    func body(content: Content) -> some View {
        content
            .onScrollTargetVisibilityChange(idType: TranscriptSegment.ID.self, threshold: 0.2) { seen.lines[showsNames] = Set($0) }
            .onChange(of: showsNames) { before, _ in
                let read = lines.filter { seen.lines[before]?.contains($0) == true }
                guard let top = read.first, top != lines.first(where: { _ in true }) else { return }
                Task {
                    // A list can't scroll to where a line will be before it is drawn there.
                    try? await Task.sleep(for: .milliseconds(50))
                    proxy.scrollTo(read[read.count / 2], anchor: .center)
                }
            }
    }
}

extension View {
    func keepsPlace(as showsNames: Bool, in lines: some Sequence<TranscriptSegment.ID>, proxy: ScrollViewProxy) -> some View {
        modifier(ReadingPlace(showsNames: showsNames, lines: lines, proxy: proxy))
    }
}
