import AVFoundation
import SwiftUI
import ParolaCore

struct RecordingDiscardGate {
    private(set) var isConfirming = false
    /// How long the recording was when it was asked about.
    private(set) var seconds = 0.0

    mutating func requestDiscard(after seconds: Double = 0) {
        self.seconds = seconds
        isConfirming = true
    }

    mutating func keep() { isConfirming = false }

    mutating func confirm(discard: () -> Void) {
        guard isConfirming else { return }
        isConfirming = false
        discard()
    }
}

struct RecordingSheet: View {
    var onChooseModel: () -> Void = {}
    /// The recording is over, and this page about to close.
    var onEnded: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var gate = RecordingDiscardGate()
    @State private var showingPocketMode = false
    @State private var showingNotes = false
    @State private var showingCatchUp = false
    /// The take ended under someone who was writing: the sheet stays until they tap Done.
    @State private var waitsForWriter = false
    @State private var finishingTakesLong = false
    /// Over and saved, and on its way out: it must not look like recording again.
    @State private var hasEnded = false
    /// Said when the phone is nearly full.
    @State private var room: String?
    @State private var height: CGFloat = 0
    @State private var width: CGFloat = 0
    @FocusState private var focusedNote: TakeNote.ID?
    @ScaledMetric(relativeTo: .largeTitle) private var timerSize: CGFloat = 56
    /// The least height that holds the clock, the controls and a line or two of notes.
    @ScaledMetric(relativeTo: .largeTitle) private var notepadHeight: CGFloat = 320

    private var coordinator: TranscriptionCoordinator { model.coordinator }

    var body: some View {
        NavigationStack {
            Group {
                switch coordinator.takePhase {
                case .failed(let message) where focusedNote == nil && !waitsForWriter:
                    failure(message)
                default:
                    recording
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if runs {
                        Button { dismiss() } label: { Image(systemName: "chevron.down") }
                            .accessibilityLabel(Text("Close This Page and Keep Recording"))
                    } else {
                        Button(action: close) { Image(systemName: "xmark") }
                            .accessibilityLabel(Text("Close"))
                    }
                }
                if model.intelligence.isOffered, !coordinator.savesAudioOnly, !coordinator.writesAfterStop {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Catch Me Up", systemImage: "sparkles") { showingCatchUp = true }
                            .disabled(coordinator.liveSegments.isEmpty || isFinishing || waitsForWriter)
                    }
                }
                if runs {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { gate.requestDiscard(after: coordinator.takeSeconds()) } label: { Image(systemName: "trash") }
                            .accessibilityLabel(Text("Discard recording"))
                    }
                }
            }
            .onAppear {
                model.recordingPage.isShown = true
                // Told already, on a page of its own, while this one was closed.
                model.dictation.takeRefusal = nil
            }
            .onDisappear { model.recordingPage.isShown = false }
            .alert(discardQuestion, isPresented: Binding(get: { gate.isConfirming }, set: { if !$0 { gate.keep() } })) {
                Button("Discard", role: .destructive) { gate.confirm(discard: discard) }
                Button("Keep Recording", role: .cancel) { gate.keep() }
                    .keyboardShortcut(.defaultAction)
            } message: {
                coordinator.notes.isEmpty ? Text("It can’t be brought back.") : Text("It can’t be brought back, and neither can your notes.")
            }
            .alert(
                "Can’t dictate now",
                isPresented: Binding(get: { model.dictation.takeRefusal != nil }, set: { if !$0 { model.dictation.takeRefusal = nil } }),
                presenting: model.dictation.takeRefusal
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
            .onChange(of: coordinator.takePhase) { _, phase in
                switch phase {
                case .idle, .failed: waitsForWriter = focusedNote != nil
                default: waitsForWriter = false
                }
                // Stopped from the Lock Screen under the question, it is being saved: a late tap must not throw it away.
                if !isRunning(phase) { gate.keep() }
                if phase == .idle, !waitsForWriter { end() }
                if !isRunning(phase) { showingPocketMode = false }
            }
            .sheet(isPresented: $showingCatchUp) {
                CatchUpSheet { coordinator.liveSegments }
                    .halfHeightSheet()
            }
            .fullScreenCover(isPresented: $showingPocketMode) {
                PocketModeView(
                    elapsed: { coordinator.elapsedSeconds() ?? 0 },
                    isPaused: coordinator.isPaused,
                    stop: {
                        showingPocketMode = false
                        coordinator.stopRecording()
                    },
                    leave: { showingPocketMode = false }
                )
            }
        }
        .interactiveDismissDisabled(focusedNote != nil)
        .presentationDragIndicator(.visible)
        .task(id: runs) {
            while runs, !Task.isCancelled {
                room = RecordingRoom.note(free: await RecordingRoom.freeBytes())
                try? await Task.sleep(for: .seconds(20))
            }
            room = nil
        }
        .task(id: isFinishing) {
            finishingTakesLong = false
            guard isFinishing, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            finishingTakesLong = true
        }
    }

    private var runs: Bool { isRunning(coordinator.takePhase) }

    private func isRunning(_ phase: TranscriptionCoordinator.Phase) -> Bool {
        switch phase {
        case .recording, .downloadingModel: true
        default: false
        }
    }

    private var discardQuestion: Text {
        LibraryRowFormat.spokenDuration(gate.seconds).map { Text("Discard \($0) of recording?") } ?? Text("Discard this recording?")
    }

    private func close() {
        if isFinishing {
            dismiss()
        } else if waitsForWriter {
            finishWriting()
        } else {
            discard()
        }
    }

    /// Back to what the end of the take would have shown: its own page, or why it failed.
    private func finishWriting() {
        focusedNote = nil
        waitsForWriter = false
        if coordinator.takePhase == .idle { end() }
    }

    private func end() {
        hasEnded = true
        onEnded()
        dismiss()
    }

    private func discard() {
        coordinator.cancelRecording()
        coordinator.reset()
        dismiss()
    }

    private var isFinishing: Bool { coordinator.takePhase == .finishing || hasEnded }

    private var isPreparing: Bool {
        switch coordinator.takePhase {
        case .recording, .downloadingModel: coordinator.levelMeter?.firstReadingAt == nil && coordinator.liveSegments.isEmpty && coordinator.livePartialText.isEmpty
        default: false
        }
    }

    /// Room for the notes to stay open beside the recording. A phone on its side is as wide, and too low for both.
    private var isWide: Bool { width >= 640 && UIDevice.current.userInterfaceIdiom == .pad }

    private var notesTakeThePage: Bool { showingNotes && !isWide }

    private var recording: some View {
        HStack(spacing: 0) {
            recordingColumn
            if isWide {
                Divider()
                notesColumn
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var notesColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Notes")
                .font(.headline)
                .padding(.horizontal, DS.Spacing.large)
                .padding(.top, DS.Spacing.large)
            notepad(takesKeyboard: false)
                .padding(.top, DS.Spacing.small)
        }
        .frame(width: max(280, width * 0.42), alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var recordingColumn: some View {
        VStack(spacing: 0) {
            if !isCramped {
                timer
                    .padding(.top, DS.Spacing.large)
                statusLine
                    .padding(.top, DS.Spacing.snug)
            }
            if showsSoundAlone {
                soundAlone
            } else if notesTakeThePage {
                notepad(takesKeyboard: true)
                    .padding(.top, DS.Spacing.regular)
            } else {
                if saysItCanBeLeft, !isCramped {
                    leaveNote
                        .frame(minHeight: Self.waveformHeight)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, DS.Spacing.large)
                } else if hasRoomForWaveform {
                    waveform(height: Self.waveformHeight)
                        .padding(.top, DS.Spacing.large)
                }
                liveText
                    .padding(.top, DS.Spacing.large)
            }
            if isCramped {
                // Over a keyboard there is one line of room, and it belongs to the note being typed.
                if waitsForWriter || coordinator.isPaused || (coordinator.modelIsMissing && !notesTakeThePage) {
                    statusLine
                        .lineLimit(2)
                        .padding(.top, DS.Spacing.snug)
                }
                compactControls
            } else if waitsForWriter {
                doneButton
                    .controlSize(.large)
                    .padding(.vertical, DS.Spacing.large)
            } else {
                controls
                    .padding(.top, DS.Spacing.large)
                if hasPocketMode || !isWide {
                    modeButtons
                } else {
                    Color.clear.frame(height: DS.Spacing.large)
                }
            }
        }
        .frame(minHeight: 0, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .sensoryFeedback(.impact(weight: .light), trigger: coordinator.captureIsUp) { _, up in up }
        .sensoryFeedback(.selection, trigger: coordinator.takeMarkers.count) { _, count in count > 0 }
    }

    @ViewBuilder
    private var timer: some View {
        if isPreparing {
            VStack(spacing: DS.Spacing.regular) {
                Text("Getting ready…")
                    .font(.system(size: 28, weight: .light, design: .rounded))
                    .foregroundStyle(.secondary)
                downloadProgress
            }
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                clock
                    .font(.system(size: timerSize, weight: .light, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, DS.Layout.screenMargin)
            }
        }
    }

    @ViewBuilder
    private var downloadProgress: some View {
        if case .downloadingModel(let name, let progress) = coordinator.takePhase {
            ProgressView(value: progress)
                .tint(DS.Color.accentFill)
                .frame(width: 220)
            Text("Downloading \(AppModel.modelLabel(name)) · \(progress.formatted(.percent.precision(.fractionLength(0))))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DS.Spacing.large)
        } else if !coordinator.savesAudioOnly, !coordinator.writesAfterStop, let download = model.downloadLane.download(model.settings.takeModel()), coordinator.liveSegments.isEmpty {
            // Asked for by the introduction or in Settings: the take waits for it and hears nothing of how far it is.
            Text("Downloading \(AppModel.modelLabel(download.id)) · \(download.fraction.formatted(.percent.precision(.fractionLength(0))))")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DS.Spacing.large)
        }
    }

    private var clock: some View {
        Text(ClockTime.string(coordinator.takeSeconds()))
            .monospacedDigit()
            .contentTransition(.numericText())
            .foregroundStyle(coordinator.isPaused ? Color.secondary : Color.primary)
            .accessibilityLabel(Text("Recording time"))
            .accessibilityValue(Text(verbatim: ClockTime.string(coordinator.takeSeconds())))
    }

    @ViewBuilder
    private var statusLine: some View {
        if waitsForWriter {
            Group {
                if case .failed(let message) = coordinator.takePhase {
                    Text(message)
                } else {
                    Text("The recording is saved. Tap Done when you finish writing.")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, DS.Spacing.large)
        } else if !isPreparing {
            VStack(spacing: DS.Spacing.snug) {
                HStack(spacing: DS.Spacing.small) {
                    StatusDot(isPulsing: !coordinator.isPaused && !isFinishing && !reduceMotion)
                        .opacity(coordinator.isPaused ? 0 : 1)
                    if isFinishing {
                        Text("Finishing…").foregroundStyle(.secondary)
                    } else if coordinator.isPaused {
                        Text("PAUSED").fontWeight(.bold).foregroundStyle(.secondary)
                    } else {
                        Text("REC").fontWeight(.bold).foregroundStyle(DS.Color.recordingFill)
                        Text("· \(Self.inputName)").foregroundStyle(.secondary)
                    }
                }
                .font(.footnote)
                if let note = coordinator.interruptionNote, coordinator.isPaused {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, DS.Spacing.large)
                }
                if let room, runs { Text(verbatim: room).font(.footnote.weight(.medium)).padding(.horizontal, DS.Spacing.large) }
                if saysItCanBeLeft, notesTakeThePage { leaveNote.fixedSize(horizontal: false, vertical: true) }
                if coordinator.modelIsMissing, !isFinishing {
                    Text(coordinator.savesAudioOnly
                        ? "Recording audio only. You can transcribe it after you stop."
                        : coordinator.writesAfterStop
                        ? "Parola writes the text after you stop."
                        : coordinator.downloadIsPutOff
                        ? "Recording without words, because the model isn’t downloaded. You can transcribe it later."
                        : "Parola couldn’t get the model ready. The recording goes on, and you can transcribe it later.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, DS.Spacing.large)
                }
                downloadProgress
            }
        }
    }

    private var saysItCanBeLeft: Bool { isFinishing && finishingTakesLong && coordinator.keepsAudio }

    /// Stands where the waveform was, which has nothing left to draw, so that the page doesn't move.
    private var leaveNote: some View {
        Text("The audio is kept. You can leave this page while the last words are written.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, DS.Spacing.large)
    }

    private static let waveformHeight: CGFloat = 64
    private static let tallWaveformHeight: CGFloat = 176
    private static let lowWaveformHeight: CGFloat = 32

    /// Without words to show, the page shows that the sound is heard and what has been marked in it.
    private var showsSoundAlone: Bool { hasOnlySound && (!isCramped || !notesTakeThePage) }

    private var hasOnlySound: Bool { coordinator.modelIsMissing && !hasWords && !saysItCanBeLeft }

    /// One sound picture for the page and for the notes over it, which would otherwise start again each time.
    private var soundAlone: some View {
        VStack(spacing: notesTakeThePage ? DS.Spacing.regular : DS.Spacing.large) {
            if !notesTakeThePage { Spacer(minLength: 0) }
            waveform(height: soundHeight)
                .opacity(soundHeight > 0 ? 1 : 0)
                .padding(.top, notesTakeThePage && soundHeight > 0 ? DS.Spacing.regular : 0)
            if notesTakeThePage {
                notepad(takesKeyboard: true)
            } else {
                if !isCramped {
                    TakeMoments(marks: coordinator.takeMarkers, notes: isWide ? [] : coordinator.notes.pad.lines)
                        .padding(.horizontal, DS.Spacing.large)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxHeight: .infinity)
        .animation(reduceMotion ? nil : DS.Motion.controlsMorph, value: notesTakeThePage)
    }

    private var soundHeight: CGFloat {
        guard notesTakeThePage else { return min(Self.tallWaveformHeight, max(Self.waveformHeight, height * 0.24)) }
        return height >= notepadHeight * 1.5 ? Self.lowWaveformHeight : 0
    }

    private static var inputName: String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? String(localized: "Microphone")
    }

    private func waveform(height: CGFloat) -> some View {
        GeometryReader { proxy in
            let barWidth: CGFloat = 3
            let spacing: CGFloat = 2
            let capacity = max(8, Int((proxy.size.width + spacing) / (barWidth + spacing)))
            ZStack(alignment: .trailing) {
                TakeSoundBars(
                    sound: model.recordingPage.sound, meter: coordinator.levelMeter, isPaused: coordinator.isPaused,
                    count: capacity, barWidth: barWidth, spacing: spacing, height: height
                )
                Capsule().fill(DS.Color.recordingFill).frame(width: 2, height: height)
                    .opacity(isPreparing ? 0 : 1)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: height)
        .padding(.horizontal, DS.Spacing.large)
    }

    private var hasWords: Bool { !coordinator.liveSegments.isEmpty || !coordinator.livePartialText.isEmpty }

    /// Before the first words the page says that it listens.
    private var moreWordsCome: Bool {
        guard !coordinator.modelIsMissing, !coordinator.isPaused else { return false }
        return switch coordinator.takePhase {
        case .recording: hasWords
        case .finishing: true
        default: false
        }
    }

    private var liveText: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.regular) {
                if !isPreparing, !isFinishing, !coordinator.modelIsMissing, !hasWords {
                    Text("Listening…")
                        .foregroundStyle(DS.Color.liveTail)
                }
                ForEach(coordinator.liveSegments) { segment in
                    Text(segment.text.trimmingCharacters(in: .whitespacesAndNewlines))
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
                if !coordinator.livePartialText.isEmpty {
                    Text(coordinator.livePartialText)
                        .foregroundStyle(DS.Color.liveTail)
                }
                if moreWordsCome { RunTail(lines: typeSize.isAccessibilitySize ? 1 : 2) }
            }
            .font(.title3)
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DS.Spacing.large)
            .animation(reduceMotion ? DS.Motion.crossfade : .easeOut(duration: 0.3), value: coordinator.liveSegments.count)
        }
        .defaultScrollAnchor(.bottom)
        .mask(alignment: .top) {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 32)
                Rectangle()
            }
        }
    }

    // MARK: - Notes

    private func notepad(takesKeyboard: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                NoteLines(draft: coordinator.notes, focused: $focusedNote, writeRequest: takesKeyboard ? 1 : 0)
                    .id(ObjectIdentifier(coordinator.notes))
                    .padding(.horizontal, DS.Spacing.large)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: focusedNote) { _, line in
                if let line { proxy.scrollTo(line) }
            }
        }
    }

    /// With the keyboard up on a small screen, or on its side at the largest text sizes, the clock joins the controls in one row.
    private var isCramped: Bool { height > 0 && height < leastHeight }

    private var leastHeight: CGFloat {
        if notesTakeThePage { return notepadHeight }
        return hasOnlySound ? notepadHeight + Self.waveformHeight : notepadHeight * 0.9
    }

    private var hasRoomForWaveform: Bool { height == 0 || height >= notepadHeight + Self.waveformHeight + DS.Spacing.large }

    private var compactControls: some View {
        HStack(spacing: DS.Spacing.regular) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                clock
                    .font(.title3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
            }
            Spacer(minLength: 0)
            if waitsForWriter {
                doneButton
            } else {
                takeButtons(side: 44, stopSide: 44)
                if !isWide {
                    notesButton
                        .labelStyle(.iconOnly)
                        .font(.system(size: 18))
                        .frame(width: 44)
                }
            }
        }
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.vertical, DS.Spacing.snug)
    }

    private var notesButton: some View {
        Button { showingNotes.toggle() } label: {
            Label("Notes", systemImage: "note.text")
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(showingNotes ? DS.Color.accentInk : Color.secondary)
        .disabled(isPreparing && !showingNotes)
        .accessibilityAddTraits(showingNotes ? .isSelected : [])
    }

    private var doneButton: some View {
        Button { finishWriting() } label: { Text("Done").font(.headline).padding(.horizontal, DS.Spacing.regular) }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 32) {
            takeButtons(side: 60, stopSide: 76)
        }
    }

    private func takeButtons(side: CGFloat, stopSide: CGFloat) -> some View {
        Group {
            Button { coordinator.setPaused(!coordinator.isPaused) } label: {
                Image(systemName: coordinator.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: side * 0.37))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: side, height: side)
                    .contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(coordinator.isPaused ? Text("Resume recording") : Text("Pause recording"))

            Button {
                focusedNote = nil
                coordinator.stopRecording()
            } label: {
                ZStack {
                    if isFinishing {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "stop.fill").font(.system(size: stopSide * 0.34)).foregroundStyle(.white)
                    }
                }
                .frame(width: stopSide, height: stopSide)
                .background(Circle().fill(DS.Color.recordingFill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Stop and transcribe"))

            Button { coordinator.markMoment() } label: {
                Image(systemName: "flag.fill")
                    .font(.system(size: side * 0.37))
                    .frame(width: side, height: side)
                    .contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Mark this moment"))
        }
        .disabled(isFinishing || isPreparing)
        .opacity(isFinishing ? DS.Opacity.disabled : 1)
    }

    private var modeButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Spacing.xlarge) {
                if hasPocketMode { pocketModeButton }
                notesButton
            }
            VStack(spacing: 0) {
                if hasPocketMode { pocketModeButton }
                notesButton
            }
        }
        .font(.subheadline)
        // The words being said need the room more.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var hasPocketMode: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private var pocketModeButton: some View {
        Button { showingPocketMode = true } label: {
            Label("Pocket mode", systemImage: "iphone.gen3")
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(isFinishing || isPreparing)
        .opacity(isFinishing ? DS.Opacity.disabled : 1)
    }

    private var failureTitle: Text {
        coordinator.takeSeconds() > 0 ? Text("The recording stopped") : Text("Recording couldn’t start")
    }

    private func failure(_ message: String) -> some View {
        ViewThatFits(in: .vertical) {
            failurePage(message)
            ScrollView { failurePage(message) }
        }
    }

    private func failurePage(_ message: String) -> some View {
        let microphoneIsOff = message == TranscriptionCoordinator.microphoneIsOff
        return VStack(spacing: 0) {
            Spacer()
            Image(systemName: microphoneIsOff ? "mic.slash" : "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            failureTitle
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.top, DS.Spacing.regular)
                .padding(.horizontal, DS.Spacing.large)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, DS.Spacing.snug)
                .padding(.horizontal, DS.Spacing.large)
            VStack(spacing: DS.Spacing.regular) {
                if microphoneIsOff {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        Text("Open Settings").font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        coordinator.reset()
                        coordinator.startRecording()
                    } label: {
                        Text("Try Again").font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        coordinator.reset()
                        onChooseModel()
                    } label: {
                        Text("Choose Another Model").frame(maxWidth: .infinity)
                    }
                    .quietButton()
                }
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(.top, DS.Spacing.large)
            .padding(.horizontal, DS.Spacing.xlarge)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

struct StatusDot: View {
    let isPulsing: Bool
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(DS.Color.recordingFill)
            .frame(width: 8, height: 8)
            .opacity(isPulsing && dim ? 0.35 : 1)
            .animation(isPulsing ? .easeInOut(duration: 1.2).repeatForever(autoreverses: true) : .default, value: dim)
            .onAppear { dim = true }
    }
}

/// The marks and notes made so far, each with its time, so it shows that they were caught. The last few, as a page of them is under Notes.
private struct TakeMoments: View {
    let marks: [TimeInterval]
    let notes: [TakeNote]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Moment: Identifiable, Equatable {
        let id: String
        let time: TimeInterval
        var text: String?
    }

    private static let most = 6

    private var moments: [Moment] {
        let marked = marks.map { Moment(id: "mark-\($0)", time: $0) }
        let noted = notes.compactMap { note -> Moment? in
            let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : Moment(id: note.id.uuidString, time: note.time, text: text)
        }
        return Array((marked + noted).sorted { $0.time < $1.time }.suffix(Self.most))
    }

    var body: some View {
        let moments = moments
        FlowLayout(spacing: DS.Spacing.small, isCentred: true) {
            ForEach(moments) { moment in
                HStack(spacing: DS.Spacing.snug) {
                    Image(systemName: moment.text == nil ? "flag.fill" : "note.text")
                        .foregroundStyle(DS.Color.accentInk)
                    Text(ClockTime.string(moment.time)).monospacedDigit()
                    if let text = moment.text { Text(verbatim: text).foregroundStyle(.secondary).lineLimit(1) }
                }
                .font(.subheadline)
                .padding(.horizontal, DS.Spacing.regular)
                .frame(minHeight: DS.Layout.chipHeight)
                .background(Capsule().fill(Color(.secondarySystemBackground)))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(moment.text.map { Text("Note at \(ClockTime.string(moment.time)): \($0)") } ?? Text("Marked at \(ClockTime.string(moment.time))"))
                .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(DS.Motion.takeEntry, value: moments)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
