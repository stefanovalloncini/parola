import AppKit
import Observation
import ParolaCore
import SwiftUI

/// The line about to be corrected. From Paragraphs its card stands in front of the page until the edit ends, and the page is then where it was.
@MainActor
@Observable
final class LineEditing {
    enum Caret: Equatable {
        case end
        /// Behind these first words of the line: where the click was.
        case after(String)
        /// Everything is selected, for a line whose text is only there to be replaced.
        case all
    }

    /// The line whose card opens its field when it shows, then clears this.
    var pendingID: TranscriptSegment.ID? {
        // Let go before its card opened: the page has nothing to wait for.
        didSet { if !isUnderWay { leave() } }
    }
    private(set) var caret = Caret.end
    /// Set while a line of Paragraphs is corrected.
    private(set) var lineOverParagraphs: TranscriptSegment.ID?
    /// The line whose field is open.
    @ObservationIgnored private var openID: TranscriptSegment.ID?
    @ObservationIgnored private var followedBefore = false
    @ObservationIgnored private let playback: TranscriptPlayback
    @ObservationIgnored var layoutWillSwap: @MainActor () -> Void = {}

    init(playback: TranscriptPlayback) {
        self.playback = playback
    }

    /// A line is being corrected, or its field is about to open.
    var isUnderWay: Bool { openID != nil || pendingID != nil }

    func ask(for id: TranscriptSegment.ID, caret: Caret, overParagraphs: Bool) {
        self.caret = caret
        // The cards would scroll away from the field with the next line that is spoken.
        if !isUnderWay { followedBefore = playback.following }
        playback.suspendFollowing()
        if overParagraphs, lineOverParagraphs == nil { layoutWillSwap() }
        lineOverParagraphs = overParagraphs ? id : nil
        pendingID = id
    }

    func opened(_ id: TranscriptSegment.ID) {
        openID = id
        playback.suspendFollowing()
        pendingID = nil
    }

    /// A field that closes because another line's opened, or is about to, leaves the cards to that one.
    func ended(_ id: TranscriptSegment.ID) {
        guard openID == id else { return }
        openID = nil
        guard pendingID == nil else { return }
        caret = .end
        leave()
    }

    private func leave() {
        guard lineOverParagraphs != nil else { return }
        layoutWillSwap()
        lineOverParagraphs = nil
        if followedBefore { playback.resumeFollowing() }
    }

    /// The place in `text` that `caret` names; nil selects everything.
    static func place(of caret: Caret, in text: String) -> String.Index? {
        switch caret {
        case .all: return nil
        case .end: return text.endIndex
        case .after(let before):
            let start = text.firstIndex { !$0.isWhitespace } ?? text.startIndex
            return text.index(start, offsetBy: before.drop(while: \.isWhitespace).count, limitedBy: text.endIndex) ?? text.endIndex
        }
    }
}

/// Behind a text field: puts its caret at `place` once the field has the keys. A field selects everything as it takes them, and says so to nobody.
struct FieldCaret: NSViewRepresentable {
    /// In UTF-16 units; nil leaves everything selected.
    let place: Int?

    final class CaretView: NSView {
        var place: Int?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, place != nil else { return }
            Task { [weak self] in
                for _ in 0..<60 {
                    guard let self, let place = self.place else { return }
                    if self.set(place) { return }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }

        private func set(_ place: Int) -> Bool {
            guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor, editor.isEditable, isBehind(editor) else { return false }
            let caret = NSRange(location: min(place, editor.string.utf16.count), length: 0)
            editor.setSelectedRange(caret)
            editor.scrollRangeToVisible(caret)
            self.place = nil
            return true
        }

        /// Find's field, or another line's, can still have the keys while this one opens.
        private func isBehind(_ editor: NSTextView) -> Bool {
            convert(bounds, to: nil).insetBy(dx: -6, dy: -6).contains(editor.convert(editor.visibleRect, to: nil))
        }
    }

    func makeNSView(context: Context) -> CaretView {
        let view = CaretView()
        view.place = place
        return view
    }

    func updateNSView(_ view: CaretView, context: Context) {}
}
