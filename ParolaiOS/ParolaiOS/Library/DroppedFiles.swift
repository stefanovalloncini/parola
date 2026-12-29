import ParolaCore
import SwiftUI
import UniformTypeIdentifiers

/// Sound and films that another app drops on the window.
@MainActor
enum DroppedFiles {
    static let types: [UTType] = [.audio, .movie]
    /// On what comes from this window itself: a recording let go over it is in the library already.
    static let ownMark = "app.parola.recording"

    static func arriving(in drop: [NSItemProvider]) -> [TranscriptionCoordinator.ArrivingFile] {
        drop.compactMap { provider in
            guard !provider.hasItemConformingToTypeIdentifier(ownMark), let type = provider.registeredContentTypes.first(where: { type in types.contains { type.conforms(to: $0) } }) else { return nil }
            var name = provider.suggestedName ?? type.localizedDescription ?? type.identifier
            if URL(filePath: name).pathExtension.isEmpty, let ending = type.preferredFilenameExtension { name += "." + ending }
            let arrival = ask(provider, for: type)
            return .init(name: name) { _ in
                for try await copy in arrival { return copy }
                throw CancellationError()
            }
        }
    }

    /// The other app brings the file, down from iCloud if it has to. Asked before the drop is answered: afterwards it hands nothing over any more.
    private static func ask(_ provider: NSItemProvider, for type: UTType) -> AsyncThrowingStream<URL, any Error> {
        let (arrival, hand) = AsyncThrowingStream.makeStream(of: URL.self)
        _ = provider.loadFileRepresentation(for: type) { file, _, error in
            do {
                guard let file else { throw error ?? CocoaError(.fileReadUnknown) }
                let copy = TranscriptionCoordinator.importCopyURL(for: file)
                try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                // The file is gone once this returns.
                do { try FileManager.default.moveItem(at: file, to: copy) } catch {
                    TranscriptionCoordinator.removeImportCopy(copy)
                    throw error
                }
                hand.yield(copy)
                hand.finish()
            } catch {
                hand.finish(throwing: error)
            }
        }
        return arrival
    }
}

/// Takes sound and films dropped anywhere on it, and shows that it would.
private struct FileDropTarget: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: DroppedFiles.types, isTargeted: $isTargeted) { drop in
                let files = DroppedFiles.arriving(in: drop)
                model.coordinator.startFileTranscriptions(files)
                return !files.isEmpty
            }
            .overlay {
                if isTargeted {
                    ConcentricRectangle(corners: .concentric(minimum: .fixed(DS.Radius.card)), isUniform: true)
                        // Half of it lies outside the window.
                        .stroke(DS.Color.accentFill, lineWidth: 8)
                        .overlay {
                            Label("Drop to Transcribe", systemImage: "plus")
                                .font(.headline)
                                .padding(.horizontal, DS.Spacing.large)
                                .frame(minHeight: 52)
                                .floatingGround(in: .capsule)
                        }
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(DS.Motion.crossfade, value: isTargeted)
    }
}

/// Can be dragged into another app, where the window has room for one beside it.
private struct DraggedOut: ViewModifier {
    let provider: () -> NSItemProvider

    func body(content: Content) -> some View {
        if PadLayout.isPad { content.onDrag(provider) } else { content }
    }
}

extension View {
    func takesDroppedFiles() -> some View { modifier(FileDropTarget()) }

    func draggedOut(as provider: @escaping () -> NSItemProvider) -> some View { modifier(DraggedOut(provider: provider)) }
}

extension TranscriptSharing {
    /// A recording as another app takes it: a Word document or its text, and its sound while it has none.
    static func dragged(_ entry: LibraryEntry, named title: String, from library: LibraryStore) -> NSItemProvider {
        let provider = NSItemProvider(), id = entry.id
        provider.registerDataRepresentation(forTypeIdentifier: DroppedFiles.ownMark, visibility: .ownProcess) { done in
            done(Data(), nil)
            return nil
        }
        provider.suggestedName = TranscriptShareFile.safeName(for: Openings.whole(title))
        let formats = ShareFormat.offered(for: entry, hasWords: !AppModel.hasNoWords(entry))
        if formats.contains(.word) {
            provider.register(.init(filenameExtension: "docx") ?? .data) { try await file(.word, of: id, from: library) }
            provider.registerDataRepresentation(for: .utf8PlainText, visibility: .all) { done in
                // Called once, from whatever thread: the system asks for no other.
                nonisolated(unsafe) let hand = done
                Task {
                    do {
                        let transcript = try await library.load(id).document.transcript
                        hand(Data(TranscriptParagraphRule.plainText(of: transcript, speakerWords: .app).utf8), nil)
                    } catch {
                        hand(nil, error)
                    }
                }
                return nil
            }
        } else if let media = formats.first, let name = entry.manifest.audioFilename, let type = UTType(filenameExtension: URL(filePath: name).pathExtension) {
            provider.register(type) { try await file(media, of: id, from: library) }
        }
        return provider
    }

    static func file(_ format: ShareFormat, of id: LibraryEntry.ID, from library: LibraryStore) async throws -> URL {
        guard case .file(let url) = try await item(format, of: id, from: library, clearsEarlier: false) else { throw CocoaError(.fileNoSuchFile) }
        return url
    }
}

private extension NSItemProvider {
    /// Made only once somebody takes it.
    func register(_ type: UTType, make: @escaping @Sendable () async throws -> URL) {
        registerFileRepresentation(for: type, visibility: .all) { done in
            // Called once, from whatever thread: the system asks for no other.
            nonisolated(unsafe) let hand = done
            let work = Task {
                do { hand(try await make(), false, nil) } catch { hand(nil, false, error) }
            }
            let progress = Progress(totalUnitCount: 1)
            progress.cancellationHandler = { work.cancel() }
            return progress
        }
    }
}
