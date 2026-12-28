import Foundation

/// What Stop does with a recording started from the app.
enum RecordingStopAction: String, CaseIterable {
    case transcribe
    case saveAudioOnly
}
