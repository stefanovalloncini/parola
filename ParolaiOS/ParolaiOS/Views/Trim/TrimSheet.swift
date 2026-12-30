import SwiftUI
import AVFoundation
import ParolaCore

/// Trim Audio: where the recording starts and ends and what goes from its middle, heard before anything is cut.
struct TrimSheet: View {
    let entryID: LibraryEntry.ID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: Loaded?
    @State private var draft = TrimDraft(duration: 0, transcript: nil)
    @State private var selected = TrimDraft.Edge.start
    @State private var peaks: LoudnessPeaks?
    @State private var fine = TrimSound.none
    @State private var impact: TrimImpact?
    @State private var playhead = TrimPlayhead()
    @State private var playsAll = false
    /// Why no cut could trim this recording.
    @State private var refusal: String?
    @State private var failure: String?

    private struct Loaded {
        let transcript: Transcript
        let flags: [EntryFlag]
        let takeNotes: [TakeNote]
        let media: URL
        let frames: VideoFrames?
        let spans: [SpeakerSpan]
        let paint: TrimPaint
    }

    private var preview: TrimPreview { model.trims.preview }
    private var isRunning: Bool { model.trims.running?.entryID == entryID }

    var body: some View {
        NavigationStack {
            Group {
                if let refusal {
                    ContentUnavailableView { Label("This recording can't be trimmed", systemImage: "scissors") } description: { Text(verbatim: refusal) }
                } else if let loaded {
                    form(loaded)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Trim Audio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(refusal == nil ? "Cancel" : "Done", role: .cancel, action: close)
                }
                if refusal == nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        ConfirmButton("Trim", action: trim)
                            .disabled(loaded == nil || !draft.removesSomething || isRunning)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let running = model.trims.running, running.entryID == entryID { progress(running) }
            }
        }
        .presentationDetents([.large])
        .presentationSizing(.page)
        .interactiveDismissDisabled(isRunning || draft.removesSomething)
        .task { await load() }
        .task {
            do { try await model.library.checkTrim(entryID) } catch is CancellationError {} catch { refusal = TrimFailure.message(for: error) }
        }
        .task(id: draft.removed) { await weigh() }
        .task(id: preview.isPlaying) { await follow() }
        .onDisappear {
            preview.stop()
            model.trims.cancel(entryID)
        }
    }

    // MARK: - The page

    private func form(_ loaded: Loaded) -> some View {
        let removed = plan?.removed ?? draft.removed
        return Form {
            Section {
                VStack(alignment: .leading, spacing: DS.Spacing.medium) {
                    length
                    TrimStrip(
                        draft: $draft, selected: $selected, peaks: peaks, spans: loaded.spans, paint: loaded.paint, removed: removed,
                        chapters: loaded.transcript.chapterList.map(\.start), playhead: playhead, grabbed: { preview.stop() }
                    )
                    chosen
                    if draft.duration > TrimDial.seconds {
                        TrimDial(draft: $draft, edge: selected, sound: fine, paint: loaded.paint, removed: removed, playhead: playhead, grabbed: { preview.stop() })
                    }
                    context
                    playButtons
                }
                .padding(.vertical, DS.Spacing.small)
                .listRowInsets(EdgeInsets(top: DS.Spacing.small, leading: DS.Spacing.medium, bottom: DS.Spacing.small, trailing: DS.Spacing.medium))
            } footer: {
                VStack(alignment: .leading, spacing: DS.Spacing.small) { consequences(loaded) }
                    .padding(.top, DS.Spacing.tight)
            }
            Section { edges }
            if let failure {
                Section { Text(verbatim: failure).foregroundStyle(.red) }
            }
        }
        .formColors()
        .contentMargins(.top, DS.Spacing.small, for: .scrollContent)
        .disabled(isRunning)
    }

    private var length: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("New length").foregroundStyle(.secondary)
            Spacer(minLength: DS.Spacing.small)
            Text(verbatim: ClockTime.string(plan?.keptDuration ?? draft.duration))
                .font(.title2.weight(.semibold).monospacedDigit())
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }

    private var chosen: some View {
        HStack(spacing: DS.Spacing.small) {
            Text(verbatim: draft.name(of: selected))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DS.Color.accentInk)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            nudge(-0.1, symbol: "minus", label: "A tenth of a second earlier")
            Text(verbatim: TrimDraft.fieldText(draft.time(of: selected) ?? 0))
                .font(.body.monospacedDigit())
                .frame(minWidth: 72)
            nudge(0.1, symbol: "plus", label: "A tenth of a second later")
        }
    }

    private func nudge(_ seconds: Double, symbol: String, label: LocalizedStringKey) -> some View {
        Button { move(selected, by: seconds) } label: {
            Image(systemName: symbol).frame(width: 20, height: 20)
        }
        .buttonRepeatBehavior(.enabled)
        .quietButton(.circle)
        .accessibilityLabel(Text(label))
    }

    private var context: some View {
        let words = draft.context(at: draft.time(of: selected) ?? 0)
        return HStack(spacing: DS.Spacing.small) {
            Text(verbatim: words.before)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Capsule().fill(DS.Color.accentFill).frame(width: 3, height: 16)
            Text(verbatim: words.after)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private var playButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Spacing.small) { bothPlayButtons }
            VStack(spacing: DS.Spacing.small) { bothPlayButtons }
        }
    }

    @ViewBuilder
    private var bothPlayButtons: some View {
        playButton("Play", stops: preview.isPlaying && !playsAll) { play(all: false) }
            .accessibilityHint(Text("Plays three seconds on either side of the chosen edge, as the trim would leave it."))
        playButton("Play Result", stops: preview.isPlaying && playsAll) { play(all: true) }
    }

    private func playButton(_ title: LocalizedStringKey, stops: Bool, action: @escaping () -> Void) -> some View {
        Button {
            if stops { preview.stop() } else { action() }
        } label: {
            // Both stand in it, so the button keeps its width.
            ZStack {
                playFace(title, symbol: "play.fill").opacity(stops ? 0 : 1)
                playFace("Stop", symbol: "stop.fill").opacity(stops ? 1 : 0)
            }
            .fixedSize()
            .frame(maxWidth: .infinity)
        }
        .quietButton()
        .accessibilityLabel(stops ? Text("Stop") : Text(title))
    }

    /// A form gives a label's sign a column of its own.
    private func playFace(_ title: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: DS.Spacing.snug) {
            Image(systemName: symbol)
            Text(title)
        }
    }

    @ViewBuilder
    private var edges: some View {
        row(.start)
        row(.end)
        ForEach(draft.cuts) { cut in
            // Large text leaves no room for the name beside its times.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Spacing.small) {
                    name(of: cut)
                    Spacer(minLength: 0)
                    times(of: cut)
                    dropButton(cut)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        name(of: cut)
                        Spacer(minLength: 0)
                        dropButton(cut)
                    }
                    times(of: cut)
                }
            }
        }
        Button("Add Cut", systemImage: "plus", action: addCut)
            .disabled(draft.end - draft.start < 1)
        if !draft.words.isEmpty {
            Button("Trim to Speech", systemImage: "waveform.badge.minus") {
                preview.stop()
                draft.trimToSpeech()
            }
            .accessibilityHint(Text("Keep from half a second before the first word to half a second after the last"))
        }
    }

    private func row(_ edge: TrimDraft.Edge) -> some View {
        HStack {
            Text(verbatim: draft.name(of: edge))
            Spacer(minLength: 0)
            time(edge)
        }
    }

    private func name(of cut: TrimDraft.Cut) -> some View {
        Text("Cut \(draft.number(of: cut.id))").fixedSize()
    }

    private func times(of cut: TrimDraft.Cut) -> some View {
        HStack(spacing: DS.Spacing.small) {
            time(.cutFrom(cut.id))
            Text(verbatim: "–").foregroundStyle(.secondary)
            time(.cutTo(cut.id))
        }
    }

    private func dropButton(_ cut: TrimDraft.Cut) -> some View {
        Button { drop(cut.id) } label: {
            Image(systemName: "minus.circle").font(.title3).frame(minWidth: 32, minHeight: 44, alignment: .trailing)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("Keep this part"))
    }

    /// A tap chooses the edge; VoiceOver moves it from here, a second at a time.
    private func time(_ edge: TrimDraft.Edge) -> some View {
        let isSelected = edge == selected
        return Button { selected = edge } label: {
            Text(verbatim: TrimDraft.fieldText(draft.time(of: edge) ?? 0))
                .monospacedDigit()
                .fixedSize()
                .foregroundStyle(isSelected ? DS.Color.onAccent : DS.Color.accentInk)
                .padding(.horizontal, DS.Spacing.regular)
                .padding(.vertical, DS.Spacing.snug)
                .background(Capsule().fill(isSelected ? DS.Color.accentFill : Color(.tertiarySystemFill)))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(verbatim: draft.name(of: edge)))
        .accessibilityValue(Text(verbatim: TrimDraft.fieldText(draft.time(of: edge) ?? 0)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAdjustableAction { direction in
            selected = edge
            move(edge, by: direction == .increment ? 1 : -1)
        }
    }

    @ViewBuilder
    private func consequences(_ loaded: Loaded) -> some View {
        if let impact {
            Text(verbatim: TrimSheetCopy.impact(impact))
            if let stale = TrimSheetCopy.stale(impact.staleParts) { Text(verbatim: stale) }
        } else {
            Text("Drag an edge or add a cut to choose what goes.")
        }
        if loaded.frames != nil { Text(verbatim: TrimSheetCopy.reencoding()) }
        Text(verbatim: TrimSheetCopy.original(days: AppModel.trashRetentionDays))
    }

    private func progress(_ running: AudioTrims.Running) -> some View {
        VStack(spacing: DS.Spacing.small) {
            ProgressView(value: running.progress)
            Text(verbatim: TrimSheetCopy.progress(running.progress, elapsed: Date().timeIntervalSince(running.started)))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .tint(DS.Color.accentFill)
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.vertical, DS.Spacing.regular)
        .barBackdrop()
    }

    // MARK: - What it does

    private var plan: TrimPlan? { draft.plan(sampleRate: 48_000) }

    private var kept: [Range<Double>] { plan?.kept ?? [0..<draft.duration] }

    private func load() async {
        guard loaded == nil else { return }
        guard let opened = try? await model.library.load(entryID), let media = opened.document.audioURL else {
            refusal = model.trimBlocker(for: entryID) ?? TrimFailure.message(for: TrimRefusal.noAudio)
            return
        }
        let transcript = opened.document.transcript
        let duration = opened.entry.durationSeconds ?? transcript.durationSeconds ?? 0
        let frames = try? await VideoFrames.load(media)
        let spans = SpeakerTimeline.spans(of: transcript.segments)
        let labels = transcript.uniqueSpeakers
        let slots = DS.speakerSlots(labels: labels)
        let voices = spans.isEmpty ? [:] : Dictionary(uniqueKeysWithValues: labels.map { ($0, DS.speakerColor(for: $0, slots: slots)) })
        draft = TrimDraft(duration: duration, transcript: transcript, frames: frames)
        loaded = Loaded(
            transcript: transcript, flags: opened.entry.flags, takeNotes: opened.entry.takeNotes, media: media, frames: frames, spans: spans,
            paint: TrimPaint(single: DS.KindSound.color(of: EntrySourceKind(entry: opened.entry)), voices: voices)
        )
        guard let measured = await model.sounds.peaks(for: media, again: SoundPictures.patience) else { return }
        peaks = measured
        fine = await Task.detached(priority: .userInitiated) {
            TrimSound(heights: measured.barHeights(count: max(1, Int((duration / TrimDial.grain).rounded())), duration: duration), spans: spans, duration: duration)
        }.value
    }

    /// Counted a moment after the last move: an hour's words take too long to go through for every step of a drag.
    private func weigh() async {
        guard let loaded, let plan else {
            impact = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        let (transcript, flags, notes) = (loaded.transcript, loaded.flags, loaded.takeNotes)
        let counted = await Task.detached(priority: .userInitiated) {
            TrimImpact(plan: plan, transcript: transcript, flags: flags, takeNotes: notes)
        }.value
        if !Task.isCancelled { impact = counted }
    }

    private func move(_ edge: TrimDraft.Edge, by seconds: Double) {
        guard let time = draft.time(of: edge) else { return }
        preview.stop()
        draft.set(edge, to: time + seconds, snapping: false)
    }

    /// Around the place the transcript was played to, or in the middle of what is kept.
    private func addCut() {
        preview.stop()
        let place = model.playback.entryID == entryID ? model.playback.currentTime : 0
        selected = .cutFrom(draft.addCut(around: place > draft.start && place < draft.end ? place : nil))
    }

    private func drop(_ cut: TrimDraft.Cut.ID) {
        preview.stop()
        if selected == .cutFrom(cut) || selected == .cutTo(cut) { selected = .start }
        draft.removeCut(cut)
    }

    private func play(all: Bool) {
        guard let loaded, !RecordingAudioSession.isHeld else { return }
        playsAll = all
        PlaybackController.takeSound()
        if all { return preview.play(media: loaded.media, kept: kept, frames: loaded.frames, from: 0, to: nil) }
        let time = draft.time(of: selected) ?? 0
        let at = plan?.time(of: time) ?? time
        preview.play(media: loaded.media, kept: kept, frames: loaded.frames, from: at - TrimPreview.around, to: at + TrimPreview.around)
    }

    /// Moves the line over the sound while it plays, and lets go at the end, which the player doesn't report by itself.
    private func follow() async {
        guard preview.isPlaying else {
            playhead.time = nil
            return
        }
        let kept = kept
        while !Task.isCancelled, preview.isPlaying {
            let seconds = preview.player.currentTime().seconds
            if seconds.isFinite { playhead.time = TrimDraft.original(of: seconds, kept: kept) }
            try? await Task.sleep(for: .milliseconds(50))
            if !Task.isCancelled, preview.player.timeControlStatus == .paused { preview.stop() }
        }
    }

    private func trim() {
        guard draft.removesSomething, !isRunning else { return }
        preview.stop()
        failure = nil
        let ranges = draft.removed
        Task {
            do throws(TrimNotDone) {
                try await model.trims.trim(entryID, removing: ranges)
                dismiss()
            } catch {
                failure = error.reason
            }
        }
    }

    private func close() {
        preview.stop()
        model.trims.cancel(entryID)
        dismiss()
    }
}
