import Foundation
import MediaPlayer

/// What the Lock Screen, Control Center and headphones ask of a player.
enum RemoteCommand: Equatable, Sendable {
    case play, pause, toggle
    case skip(TimeInterval)
    case seek(TimeInterval)
}

/// What they show of it. The system counts on by itself from `elapsed` at `rate`, which is 0 in a pause.
struct RemotePlayback: Equatable {
    var title: String
    var elapsed: TimeInterval
    var duration: TimeInterval
    var rate: Float
}

@MainActor
protocol RemoteControlling: AnyObject {
    var onCommand: ((RemoteCommand) -> MPRemoteCommandHandlerStatus)? { get set }
    func show(_ playback: RemotePlayback)
    func clear()
}

/// The buttons are the app's only between the first `show` and `clear`.
@MainActor
final class SystemRemote: RemoteControlling {
    var onCommand: ((RemoteCommand) -> MPRemoteCommandHandlerStatus)?
    private var targets: [(command: MPRemoteCommand, token: Any)] = []

    /// The step of the page's own buttons.
    nonisolated static let step: TimeInterval = 5

    func show(_ playback: RemotePlayback) {
        takeButtons()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = Self.info(for: playback)
    }

    func clear() {
        guard !targets.isEmpty else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        for (command, token) in targets {
            command.removeTarget(token)
            command.isEnabled = false
        }
        targets = []
    }

    static func info(for playback: RemotePlayback) -> [String: Any] {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: playback.title,
            MPMediaItemPropertyArtist: "Parola",
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: playback.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: Double(playback.rate),
            MPNowPlayingInfoPropertyExcludeFromSuggestions: true,
        ]
        if playback.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = playback.duration }
        return info
    }

    private func takeButtons() {
        guard targets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.step)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.step)]
        // Headphones send next and previous for a double and a triple press.
        let fixed: [(MPRemoteCommand, RemoteCommand)] = [
            (center.playCommand, .play), (center.pauseCommand, .pause), (center.togglePlayPauseCommand, .toggle),
            (center.skipForwardCommand, .skip(Self.step)), (center.skipBackwardCommand, .skip(-Self.step)),
            (center.nextTrackCommand, .skip(Self.step)), (center.previousTrackCommand, .skip(-Self.step)),
        ]
        let send: @MainActor @Sendable (RemoteCommand) -> MPRemoteCommandHandlerStatus = { [weak self] in
            self?.onCommand?($0) ?? .noActionableNowPlayingItem
        }
        for (command, asked) in fixed { take(command, asks: { _ in asked }, send: send) }
        take(center.changePlaybackPositionCommand, asks: { event in
            (event as? MPChangePlaybackPositionCommandEvent).map { .seek($0.positionTime) }
        }, send: send)
    }

    private func take(
        _ command: MPRemoteCommand, asks: @escaping @Sendable (MPRemoteCommandEvent) -> RemoteCommand?,
        send: @escaping @MainActor @Sendable (RemoteCommand) -> MPRemoteCommandHandlerStatus
    ) {
        command.isEnabled = true
        targets.append((command, command.addTarget(handler: Self.handler(asks: asks, send: send))))
    }

    // Made outside the main actor: the system can call it on another thread, where a closure formed on the main actor traps.
    private nonisolated static func handler(
        asks: @escaping @Sendable (MPRemoteCommandEvent) -> RemoteCommand?,
        send: @escaping @MainActor @Sendable (RemoteCommand) -> MPRemoteCommandHandlerStatus
    ) -> @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { event in
            guard let command = asks(event) else { return .commandFailed }
            if Thread.isMainThread { return MainActor.assumeIsolated { send(command) } }
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = send(command) } }
            return .success
        }
    }
}
