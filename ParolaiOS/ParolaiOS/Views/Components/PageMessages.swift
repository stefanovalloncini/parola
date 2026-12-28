import Foundation
import SwiftUI

enum MessagePage {
    /// The library, under every sheet, or the introduction in its place.
    case root
    case sheet
    /// Closes as it fails or has an alert of its own: a failure waits for the page under it, a question doesn't.
    case quietSheet
}

/// Shows a failure and the question about a model on the page in front: neither comes up from a page with a sheet over it.
private struct PageMessages: ViewModifier {
    let page: MessagePage
    @Environment(AppModel.self) private var model
    @State private var id = UUID()

    private var isInFront: Bool { model.messagePages.last == id }

    func body(content: Content) -> some View {
        let failure = model.lastError.map(FailureWords.init)
        content
            .alert(
                failure?.title ?? "",
                isPresented: Binding(
                    get: { isInFront && page != .quietSheet && model.lastError != nil },
                    set: { if !$0, isInFront { model.lastError = nil } }
                ),
                presenting: failure
            ) { _ in
                Button("OK", role: .cancel) { model.lastError = nil }
            } message: { failure in
                if let advice = failure.advice { Text(verbatim: advice) }
            }
            .sheet(item: Binding(
                get: { isInFront && model.crashReportOffer == nil ? model.downloadGate.pending : nil },
                set: { if $0 == nil, isInFront { model.downloadGate.reply(.no) } }
            )) { request in
                ModelQuestionSheet(request: request) { model.downloadGate.reply($0) }
            }
            .onAppear(perform: open)
            .onDisappear { model.messagePages.removeAll { $0 == id } }
    }

    private func open() {
        guard !model.messagePages.contains(id) else { return }
        if page == .root { model.messagePages = [] }
        model.messagePages.append(id)
    }
}

/// A failure's text in two parts: its first sentence says what happened, the rest what to do.
struct FailureWords: Equatable {
    let title: String
    var advice: String?

    /// Longer than this, a title is hard to take in at a glance.
    static let longestTitle = 90

    init(_ message: String) {
        var first = message.startIndex..<message.endIndex
        message.enumerateSubstrings(in: first, options: .bySentences) { _, range, _, stop in
            first = range
            stop = true
        }
        let opening = message[first].trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = message[first.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard opening.count <= Self.longestTitle else {
            title = String(localized: "Something went wrong")
            advice = message
            return
        }
        title = opening.hasSuffix(".") ? String(opening.dropLast()) : opening
        advice = rest.isEmpty ? nil : rest
    }
}

extension View {
    func pageMessages(_ page: MessagePage = .sheet) -> some View {
        modifier(PageMessages(page: page))
    }
}
