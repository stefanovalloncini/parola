import Foundation
import ParolaCore

enum TranscriptMail {
    static let bodyLimit = 20_000

    static func fitsInBody(_ text: String) -> Bool {
        text.count <= bodyLimit
    }

    static func body(of transcript: Transcript) async -> String {
        guard transcript.segments.count > TranscriptDerive.synchronousCap else {
            return TranscriptTimestampedText.render(transcript, speakerWords: .app)
        }
        return await Task.detached(priority: .userInitiated) { TranscriptTimestampedText.render(transcript, speakerWords: .app) }.value
    }

    static func mailtoURL(title: String, transcript: Transcript) -> URL? {
        mailtoURL(title: title, body: TranscriptTimestampedText.render(transcript, speakerWords: .app))
    }

    static func mailtoURL(title: String, body: String) -> URL? {
        var components = URLComponents(string: "mailto:")
        components?.queryItems = [
            URLQueryItem(name: "subject", value: title),
            URLQueryItem(name: "body", value: body),
        ]
        return components?.url
    }
}
