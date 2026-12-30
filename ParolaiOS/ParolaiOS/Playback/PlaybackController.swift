import Foundation
import SwiftUI
import AVFoundation
import MediaPlayer
import ParolaCore

@MainActor
@Observable
final class PlaybackController {
    private(set) var currentTime: TimeInterval = 0
    private(set) var isPlaying = false
    private(set) var duration: TimeInterval = 0
    private(set) var index: TranscriptIndex?
    private(set) var currentSegmentID: TranscriptSegment.ID?
    private(set) var currentWordID: WordTiming.ID?
    private(set) var rate: Float = 1
    /// Goes up when somebody plays or picks a place, wherever they do it: the page then shows the player's line again.
    private(set) var calls = 0
    /// Whether the player stands at a place, rather than at the start because nobody touched it yet.
    private(set) var hasPlace = false
    /// Where somebody listened before the player went elsewhere, until they have listened there too.
    private(set) var left: TimeInterval?

    /// Whose page loaded the player last: a page that is gone can still have work landing.
    @ObservationIgnored private(set) var entryID: LibraryEntry.ID?
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var durationTask: Task<Void, Never>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    /// Whether somebody has listened where the player is, for ``countsAfter`` since it last went to another place. A look elsewhere says nothing about where they are in the recording.
    @ObservationIgnored private var counts = false
    /// Where the stretch began that is heard now.
    @ObservationIgnored private var heardFrom: TimeInterval = 0
    @ObservationIgnored private var lastToldPlace: TimeInterval = 0
    @ObservationIgnored private var unindexedSegments: [TranscriptSegment] = []
    @ObservationIgnored private var seekGeneration = 0
    @ObservationIgnored private var pendingSeek: Int?
    /// The end of the one line that plays.
    @ObservationIgnored private var stopsAt: TimeInterval?
    @ObservationIgnored private var keptPlace: (url: URL, time: TimeInterval, isPlaying: Bool, counts: Bool)?
    @ObservationIgnored var seekHoldLimit: Duration = .milliseconds(750)
    @ObservationIgnored var skipsSilences: () -> Bool = { false }
    @ObservationIgnored var onRateChanged: (Float) -> Void = { _ in }
    /// Told where somebody is in a recording: when it stops, moves or closes, and every few seconds while it plays, as iOS can close the app at any time.
    @ObservationIgnored var onPlace: (_ entryID: LibraryEntry.ID, _ time: TimeInterval, _ duration: TimeInterval) -> Void = { _, _, _ in }
    /// The place `onPlace` was told last, also before a restart.
    @ObservationIgnored var placeOf: (LibraryEntry.ID) -> TimeInterval? = { _ in nil }
    @ObservationIgnored private let remote: any RemoteControlling
    /// What the Lock Screen names while this plays.
    @ObservationIgnored var title: () -> String = { "" }
    /// True while a take, a dictation or live captions have the sound: from outside, the transcript can then be paused but not started.
    @ObservationIgnored var isRecording: () -> Bool = { RecordingAudioSession.isHeld }
    /// True while a take runs: whatever played would be heard in it.
    @ObservationIgnored var takeRuns: () -> Bool = { false }
    @ObservationIgnored var onRefused: () -> Void = {}
    /// Set by the first play since the audio was loaded: a page only opened leaves the Lock Screen to whoever has it.
    @ObservationIgnored private var holdsRemote = false

    init(remote: any RemoteControlling = SystemRemote()) {
        self.remote = remote
        remote.onCommand = { [weak self] in self?.handle($0) ?? .noActionableNowPlayingItem }
    }

    var hasAudio: Bool { player != nil }

    /// Whether what plays is one line by itself, and not the recording.
    var playsOneLine: Bool { isPlaying && stopsAt != nil }

    var follow: PlaybackFollow { PlaybackFollow(segmentID: currentSegmentID, calls: calls, hasPlace: hasPlace) }

    func isActive(segment id: TranscriptSegment.ID) -> Bool { currentSegmentID == id }

    /// Reads the word only for the active segment, so a word change invalidates no other row.
    func activeWordID(inSegment id: TranscriptSegment.ID) -> WordTiming.ID? {
        currentSegmentID == id ? currentWordID : nil
    }

    isolated deinit {
        tearDown()
    }

    /// For a page about to be made again by a change of layout: the next load of the same audio goes on from here.
    func keepPlace() {
        guard hasPlace, let url = (player?.currentItem?.asset as? AVURLAsset)?.url else { return }
        keptPlace = (url, currentTime, isPlaying, counts)
    }

    func load(audioURL: URL?, transcript: Transcript, of entryID: LibraryEntry.ID? = nil) {
        let place = keptPlace
        keptPlace = nil
        if entryID != self.entryID { tellPlace() }
        tearDown()
        self.entryID = entryID
        unindexedSegments = transcript.segments
        indexTask = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) { TranscriptIndex(transcript: transcript) }.value
            guard !Task.isCancelled else { return }
            self?.installIndex(built)
        }
        guard let audioURL else { return }

        let item = AVPlayerItem(url: audioURL)
        let player = AVPlayer(playerItem: item)
        player.defaultRate = rate
        self.player = player

        durationTask?.cancel()
        durationTask = Task { [weak self] in
            let seconds = try? await item.asset.load(.duration).seconds
            guard !Task.isCancelled else { return }
            self?.duration = seconds ?? 0
            self?.showOnRemote()
        }

        let interval = CMTime(seconds: 0.1, preferredTimescale: 1000)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.observerTick(time.seconds.isFinite ? time.seconds : 0)
            }
        }
        #if DEBUG
        Self.liveTimeObserverCount += 1
        #endif
        statusObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                // The end, a call or unplugged headphones stop the player on their own; the status is read when this runs, so a Play since then stands.
                guard let self, self.player?.timeControlStatus == .paused, self.isPlaying else { return }
                self.isPlaying = false
                self.showOnRemote()
                self.tellPlace()
            }
        }
        if let place, place.url == audioURL {
            seek(to: place.time)
            if place.counts { (counts, left) = (true, nil) }
            if place.isPlaying { play() }
        }
    }

    /// The words of the loaded audio changed: the player goes on, and the lines and words it marks are the new ones.
    func reindex(_ transcript: Transcript) {
        indexTask?.cancel()
        indexTask = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) { TranscriptIndex(transcript: transcript) }.value
            guard !Task.isCancelled else { return }
            self?.installIndex(built)
        }
    }

    var isOutputActive: Bool { player.map { $0.timeControlStatus != .paused } ?? false }

    /// Goes there and plays on.
    func play(from start: TimeInterval) {
        seek(to: start)
        play()
    }

    /// Plays one line and stops at its end.
    func play(from start: TimeInterval, to end: TimeInterval) {
        guard player != nil else { return }
        seek(to: start)
        play()
        if isPlaying { stopsAt = end }
    }

    func play() {
        guard let player else { return }
        guard !takeRuns() else { return onRefused() }
        stopsAt = nil
        calls += 1
        Self.takeSound()
        if duration > 0, currentTime >= duration - 0.05 {
            seekGeneration += 1
            pendingSeek = nil
            leavePlace(for: 0)
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            tick(to: 0)
        } else {
            tick(to: currentTime)
        }
        player.play()
        isPlaying = true
        holdsRemote = true
        showOnRemote()
    }

    func cancelIndexing() {
        indexTask?.cancel()
        indexTask = nil
    }

    func pause() {
        // A line played by itself is no place, however long it is.
        if stopsAt != nil { heardFrom = currentTime }
        stopsAt = nil
        player?.pause()
        isPlaying = false
        showOnRemote()
        tellPlace()
    }

    /// Its page is gone, so the audio is nobody's: it may be stored smaller now.
    func pageClosed() {
        stepAside()
        cancelIndexing()
        entryID = nil
    }

    /// Stops and gives the Lock Screen back: the page closes, or a recording begins.
    func stepAside() {
        pause()
        leaveRemote()
    }

    func toggle() {
        guard player != nil else { return }
        isPlaying ? pause() : play()
    }

    func setRate(_ value: Float) {
        rate = value
        player?.defaultRate = value
        if isPlaying { player?.rate = value }
        showOnRemote()
        onRateChanged(value)
    }

    func skip(by seconds: TimeInterval) {
        let target = currentTime + seconds
        seek(to: duration > 0 ? min(max(target, 0), duration) : max(target, 0))
    }

    func seek(to time: TimeInterval) {
        guard player != nil else { return }
        calls += 1
        leavePlace(for: time)
        move(to: time)
    }

    /// Puts the player at a place nobody picked just now: the page stays where it is.
    func stand(at time: TimeInterval) {
        leavePlace(for: time)
        move(to: time)
    }

    /// Whoever goes elsewhere can still go on where they were.
    private func leavePlace(for time: TimeInterval) {
        tellPlace()
        counts = false
        heardFrom = time
        let place = entryID.flatMap(placeOf)
        left = place.flatMap { abs($0 - time) < 1 ? nil : $0 }
    }

    private func move(to time: TimeInterval) {
        guard let player else { return }
        stopsAt = nil
        let t = CMTime(seconds: max(0, time), preferredTimescale: 1000)
        seekGeneration += 1
        let generation = seekGeneration
        pendingSeek = generation
        tick(to: time)
        showOnRemote()
        let holdLimit = seekHoldLimit
        Task { [weak self] in
            _ = await player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
            self?.seekCompleted(generation: generation, time: time)
        }
        Task { [weak self] in
            try? await Task.sleep(for: holdLimit)
            self?.releaseHold(generation: generation)
        }
    }

    /// Heard with the ringer off and the screen locked. A recording keeps the sound it has.
    static func takeSound() {
        guard !RecordingAudioSession.isHeld else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback)
        try? session.setActive(true)
    }

    private func observerTick(_ time: TimeInterval) {
        // The player reports its place once as it loads. Until someone plays or seeks, that marks and scrolls to nothing.
        guard pendingSeek == nil, hasPlace else { return }
        // A player that is slow to get elsewhere still says where it was: what lies between was not heard.
        if !counts, abs(time - currentTime) > Self.longestStep { heardFrom = time }
        tick(to: time)
        if isPlaying, stopsAt == nil { hear(time) }
        if let stopsAt {
            if time >= stopsAt { pause() }
        } else {
            skipSilence(at: time)
        }
    }

    /// One line played alone is heard as it is.
    private func skipSilence(at time: TimeInterval) {
        guard isPlaying, skipsSilences(),
              let target = SilenceSkip.target(at: time, in: index?.segments ?? unindexedSegments, duration: duration) else { return }
        heardFrom += target - time
        move(to: target)
        // A seek to the very end leaves the player running with nothing to play.
        if target >= duration { pause() }
    }

    private static let countsAfter: TimeInterval = 10
    /// The player says where it is ten times in a second of sound.
    private static let longestStep: TimeInterval = 2
    private static let tellsPlaceEvery: TimeInterval = 10

    private func hear(_ time: TimeInterval) {
        guard counts || time - heardFrom >= Self.countsAfter else { return }
        let isNew = !counts
        counts = true
        if isNew { left = nil }
        if isNew || abs(time - lastToldPlace) >= Self.tellsPlaceEvery { tellPlace() }
    }

    private func tellPlace() {
        guard counts, let entryID, duration > 0 else { return }
        lastToldPlace = currentTime
        onPlace(entryID, currentTime, duration)
    }

    private func showOnRemote() {
        guard holdsRemote else { return }
        remote.show(RemotePlayback(title: title(), elapsed: currentTime, duration: duration, rate: isPlaying ? rate : 0))
    }

    private func leaveRemote() {
        guard holdsRemote else { return }
        holdsRemote = false
        remote.clear()
    }

    private func handle(_ command: RemoteCommand) -> MPRemoteCommandHandlerStatus {
        guard holdsRemote, player != nil else { return .noActionableNowPlayingItem }
        let pauses = command == .pause || (command == .toggle && isPlaying)
        if !pauses, isRecording() { return .commandFailed }
        switch command {
        case .play: if !isPlaying { play() }
        case .pause: pause()
        case .toggle: toggle()
        case .skip(let seconds): skip(by: seconds)
        case .seek(let time): seek(to: time)
        }
        return .success
    }

    private func seekCompleted(generation: Int, time: TimeInterval) {
        guard pendingSeek == generation else { return }
        pendingSeek = nil
        tick(to: time)
    }

    private func releaseHold(generation: Int) {
        guard pendingSeek == generation else { return }
        pendingSeek = nil
    }

    private func installIndex(_ built: TranscriptIndex) {
        index = built
        unindexedSegments = []
        if hasPlace { tick(to: currentTime) }
    }

    private func tick(to time: TimeInterval) {
        if !hasPlace { hasPlace = true }
        currentTime = time
        let segID = index?.segmentID(at: time) ?? TranscriptIndex.segmentID(at: time, scanning: unindexedSegments)
        if segID != currentSegmentID { currentSegmentID = segID }
        let wordID = index?.word(at: time)?.id
        if wordID != currentWordID { currentWordID = wordID }
    }

    #if DEBUG
    static var liveTimeObserverCount = 0

    func _indexReadyForTest() async { await indexTask?.value }

    var _indexTaskForTest: Task<Void, Never>? { indexTask }

    func _setCurrentTimeForTest(_ value: TimeInterval) {
        tick(to: value)
    }

    var _latestSeekGenerationForTest: Int { seekGeneration }

    func _completeSeekForTest(generation: Int, time: TimeInterval) {
        seekCompleted(generation: generation, time: time)
    }

    func _simulateObserverTickForTest(_ value: TimeInterval) {
        observerTick(value)
    }

    func _releaseHoldForTest(generation: Int) {
        releaseHold(generation: generation)
    }
    #endif

    private func tearDown() {
        leaveRemote()
        durationTask?.cancel()
        durationTask = nil
        indexTask?.cancel()
        indexTask = nil
        hasPlace = false
        counts = false
        heardFrom = 0
        left = nil
        lastToldPlace = 0
        index = nil
        unindexedSegments = []
        pendingSeek = nil
        stopsAt = nil
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
            #if DEBUG
            Self.liveTimeObserverCount -= 1
            #endif
        }
        timeObserver = nil
        statusObserver?.invalidate()
        statusObserver = nil
        player?.pause()
        player = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        currentSegmentID = nil
        currentWordID = nil
    }
}

struct PlaybackFollow: Equatable {
    let segmentID: TranscriptSegment.ID?
    var calls = 0
    var hasPlace = true

    /// Whether the page goes to the player's line: at each new one, and when somebody plays or picks a place.
    static func scrolls(from old: PlaybackFollow, to new: PlaybackFollow) -> Bool {
        new.calls != old.calls || (new.segmentID != nil && new.segmentID != old.segmentID)
    }
}
