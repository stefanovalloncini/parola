import CoreTransferable
import Foundation
import ParolaCore
import UniformTypeIdentifiers

/// A library row's transcript as a text file, read from its bundle only once a share target asks for it.
struct LibraryEntryShareFile: Transferable {
    let title: String
    let bundleURL: URL
    /// Set while personal data is hidden in what leaves the app.
    var finder: PersonalDataFinder?
    /// Told how much was hidden, once a target has asked for the file.
    var hidden: (@MainActor @Sendable (PersonalDataCount) -> Void)?

    /// What the share sheet calls it: the title may hold someone's name.
    var previewTitle: String { finder == nil ? title : String(localized: "Transcript") }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { file in
            SentTransferredFile(try await file.write(), allowAccessingOriginalFile: false)
        }
    }

    func write() async throws -> URL {
        let outgoing = try await Self.text(title: title, bundleURL: bundleURL, finder: finder)
        let url = try TranscriptShareFile.write(title: outgoing.title, text: outgoing.text)
        if let count = outgoing.count { await hidden?(count) }
        return url
    }

    /// The text a row hands out, its title and how much is hidden in them.
    static func text(title: String, bundleURL: URL, finder: PersonalDataFinder?) async throws -> (title: String, text: String, count: PersonalDataCount?) {
        guard let finder else { return (title, try ParolaDocument.readPlainText(at: bundleURL, speakerWords: .app), nil) }
        let content = PersonalDataContent(transcript: try ParolaDocument.readSpokenTranscript(at: bundleURL), title: title)
        let search = await finder.search(content)
        let hidden = search.mask().hiding(content)
        return (hidden.title ?? "", TranscriptParagraphRule.plainText(of: hidden.transcript, speakerWords: .app), search.count())
    }
}
