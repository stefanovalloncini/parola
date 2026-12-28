import Foundation

/// A file made to be handed to another app: named after the recording, in a temporary folder of its own.
enum TranscriptShareFile {
    static let folderPrefix = "ParolaShare-"

    static func write(title: String, text: String) throws -> URL {
        try write(title: title, data: Data(text.utf8), fileExtension: "txt")
    }

    static func write(title: String, data: Data, fileExtension: String) throws -> URL {
        let folder = newFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(safeName(for: title) + "." + fileExtension)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func newFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(folderPrefix + UUID().uuidString, isDirectory: true)
    }

    static func fileName(for title: String) -> String {
        safeName(for: title) + ".txt"
    }

    /// A title carries the two characters the file system reads as separators, so every export name strips them.
    static func safeName(for title: String) -> String {
        let cleaned = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = capped(cleaned)
        return name.isEmpty ? "Transcript" : name
    }

    /// A file name stops at 255 bytes on many disks, and past it the write fails; the rest is room for an extension.
    private static func capped(_ name: String, maxBytes: Int = 200) -> String {
        var kept = ""
        for character in name {
            guard kept.utf8.count + character.utf8.count <= maxBytes else { break }
            kept.append(character)
        }
        return kept.trimmingCharacters(in: .whitespaces)
    }
}
