import Foundation
import ParolaCore
import os

/// Why a recording was not trimmed, in words for the person who asked.
enum TrimFailure {
    static func message(for error: any Error, bundle: Bundle = .main) -> String {
        switch error as? TrimRefusal {
        case .noAudio:
            String(localized: "This transcript came in without its audio.", bundle: bundle)
        case .notAFile:
            String(localized: "This recording's audio isn't a plain file, so it can't be trimmed.", bundle: bundle)
        case .severalTracks:
            String(localized: "Parola trims recordings with one audio track, and this one has more.", bundle: bundle)
        case .videoCodec:
            String(localized: "Parola trims video in H.264 or HEVC, and this recording's video is in another format.", bundle: bundle)
        case .videoContainer:
            String(localized: "Parola trims videos in .mov, .mp4 and .m4v files, and this recording is in another kind of file.", bundle: bundle)
        case .protectedMedia:
            String(localized: "This recording is protected against copying, so it can't be trimmed.", bundle: bundle)
        case .severalVideoTracks:
            String(localized: "This recording has more than one picture track, so it can't be trimmed.", bundle: bundle)
        case .transparency:
            String(localized: "This recording's picture has transparency, so it can't be trimmed.", bundle: bundle)
        case .textTracks:
            String(localized: "This recording has subtitles or chapters stored in the file, so it can't be trimmed.", bundle: bundle)
        case .otherTracks:
            String(localized: "This recording has other tracks besides its picture and sound, so it can't be trimmed.", bundle: bundle)
        case .soundAndPictureApart:
            String(localized: "The sound and the picture in this recording don't run together from start to end, so it can't be trimmed.", bundle: bundle)
        case .volumeCannotClone:
            String(localized: "The disk the library is on can't make quick copies, so videos on it can't be trimmed.", bundle: bundle)
        case .unreadablePicture:
            String(localized: "Part of this recording's picture couldn't be read, so it was left as it was.", bundle: bundle)
        case .handPickedTrack:
            String(localized: "This transcript was made from an audio track picked by hand, so it can't be trimmed.", bundle: bundle)
        case .skippedAudio:
            String(localized: "Parts of this recording couldn't be read, so it can't be trimmed.", bundle: bundle)
        case .unreadable:
            String(localized: "Parola can't read this recording's audio to the end, so it can't be trimmed.", bundle: bundle)
        case .tooManyChannels:
            String(localized: "Parola trims compressed audio with one or two channels, and this recording has more.", bundle: bundle)
        case .readsShort:
            String(localized: "The audio file isn't as long as this transcript says, so it can't be trimmed.", bundle: bundle)
        case .wrongLength:
            String(localized: "The trimmed audio came out the wrong length, so the recording was left as it was.", bundle: bundle)
        case .nothingToRemove:
            String(localized: "Nothing would be cut, or less than a second would be left.", bundle: bundle)
        case .inRecentlyDeleted:
            String(localized: "This transcript is in Recently Deleted.", bundle: bundle)
        case .audioChanged:
            String(localized: "The recording changed while it was being trimmed, so it was left as it was.", bundle: bundle)
        case .notEnoughRoom:
            notEnoughRoom(bundle: bundle)
        case .volumeCannotSwap:
            String(localized: "The disk the library is on can't swap folders in one step, so its recordings can't be trimmed.", bundle: bundle)
        case .originalGone:
            String(localized: "The original recording is no longer in Recently Deleted.", bundle: bundle)
        case nil:
            error is CancellationError
                ? String(localized: "The trim was canceled. The recording is as it was.", bundle: bundle)
                : String(localized: "The recording wasn't trimmed. \(FailureText.message(for: error))", bundle: bundle)
        }
    }

    private static func notEnoughRoom(bundle: Bundle) -> String {
        #if os(macOS)
        String(localized: "There isn't enough free space on this Mac to trim this recording.", bundle: bundle)
        #else
        String(localized: "There isn't enough free space on this device to trim this recording.", bundle: bundle)
        #endif
    }
}

/// Lets a trim's progress through once it moved at least a percent since the last one let through, and the end once.
final class TrimProgressGate: Sendable {
    private let last = OSAllocatedUnfairLock(initialState: 0.0)

    func passes(_ fraction: Double) -> Bool {
        last.withLock { last in
            guard fraction - last >= 0.01 || (fraction >= 1 && last < 1) else { return false }
            last = fraction
            return true
        }
    }
}

/// Why a trim or a restore did not happen, in words for the person who asked.
struct TrimNotDone: LocalizedError, Equatable {
    let reason: String

    var errorDescription: String? { reason }
}
