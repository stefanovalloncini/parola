import SwiftUI

/// The bundled `Acknowledgements.txt`: the licences of the projects the iPhone and iPad app is built on.
struct AcknowledgementsView: View {
    private static let page: Acknowledgements? = {
        guard let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt") else { return nil }
        return (try? String(contentsOf: url, encoding: .utf8)).map(Acknowledgements.init)
    }()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DS.Spacing.xlarge) {
                if let page = Self.page {
                    Text(verbatim: page.opening).foregroundStyle(.secondary)
                    ForEach(page.projects.indices, id: \.self) { index in project(page.projects[index]) }
                } else {
                    Text("The acknowledgements file is missing from this build.")
                }
            }
            .font(.footnote)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DS.Layout.screenMargin)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func project(_ project: Acknowledgements.Project) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.regular) {
            VStack(alignment: .leading, spacing: DS.Spacing.tight) {
                Text(verbatim: project.name).font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(project.facts.indices, id: \.self) { Text(verbatim: project.facts[$0]) }
            }
            ForEach(project.licence.indices, id: \.self) { index in
                Text(verbatim: project.licence[index]).foregroundStyle(.secondary)
            }
        }
    }
}

/// The file is laid out for a window 72 letters wide, with rules around each project's name. A phone breaks the lines itself.
struct Acknowledgements {
    struct Project {
        let name: String
        let facts: [String]
        let licence: [String]
    }

    let opening: String
    let projects: [Project]

    init(_ text: String) {
        let parts = text.split(separator: #/(?m)^-{10,}$/#, omittingEmptySubsequences: false).map { Self.lines(of: $0) }
        opening = parts.first.map { Self.paragraphs($0.dropFirst()).joined(separator: "\n") } ?? ""
        projects = stride(from: 1, to: parts.count, by: 2).compactMap { index in
            let head = parts[index].filter { !$0.isEmpty }
            guard let name = head.first else { return nil }
            return Project(name: name, facts: Array(head.dropFirst()), licence: index + 1 < parts.count ? Self.paragraphs(parts[index + 1][...]) : [])
        }
    }

    private static func lines(of part: Substring) -> [String] {
        part.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func paragraphs(_ lines: ArraySlice<String>) -> [String] {
        lines.split(separator: "").map { paragraph in
            paragraph.dropFirst().reduce((text: paragraph.first ?? "", last: paragraph.first ?? "")) { joined, line in
                // A short line ends where it was meant to, a long one where the window did.
                let isOwn = joined.last.count < 50 || ["*", "Copyright", "All rights"].contains(where: line.hasPrefix)
                return (joined.text + (isOwn ? "\n" : " ") + line, line)
            }.text
        }
    }
}
