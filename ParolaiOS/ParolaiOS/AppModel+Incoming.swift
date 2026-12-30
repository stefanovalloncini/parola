import Foundation
import SwiftUI
import ParolaCore

extension AppModel {
    func handleIncoming(url: URL) async {
        if let scheme = url.scheme?.lowercased(), ["parola", AppIdentity.urlScheme].contains(scheme) {
            openParolaLink(url)
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        do {
            if url.pathExtension.lowercased() == "parola" {
                let entry = try await library.adopt(parolaBundle: url)
                Self.removeDelivered(url)
                refreshLibrary()
                pendingOpenEntryID = entry.id
            } else {
                let copy = try await coordinator.copyIn(url)
                // One that becomes no recording is only there.
                if await !FileSound.isMissing(in: copy) { Self.removeDelivered(url) }
                coordinator.startFileTranscriptionFromTrustedCopy(at: copy)
            }
        } catch {
            lastError = FailureText.message(for: error)
        }
    }

    /// Of several files each is named, also while the message about the one before is still up.
    func tellOfFile(_ message: String) {
        guard let shown = lastError, shown != message else { return lastError = message }
        lastError = shown + "\n\n" + message
    }

    /// iOS leaves what AirDrop or another app hands over in Documents/Inbox, where Files shows it even after its recording is deleted.
    /// Only a file right in that folder goes: anything else is the person's own, opened in place.
    static func removeDelivered(_ file: URL, inbox: URL = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)) {
        guard file.deletingLastPathComponent().resolvingSymlinksInPath().path == inbox.resolvingSymlinksInPath().path else { return }
        try? FileManager.default.removeItem(at: file)
    }

    private func openParolaLink(_ url: URL) {
        #if PAROLA_KEYBOARD
        if url.host?.lowercased() == "dictate" {
            Task { await dictation.open() }
            return
        }
        #endif
        if url.host?.lowercased() == "recording" {
            recordingPage.ask()
            return
        }
        guard url.host?.lowercased() == "open",
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "entry" })?.value
        else { return }
        pendingOpenEntryID = id
    }
}
