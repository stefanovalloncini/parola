import ApplicationServices
import Foundation
import ParolaDictation

/// Asks another app one question after another. Each can block for the messaging timeout, so never on the main thread; after one that got no answer in time the rest go unasked.
final class AccessibilityQuestions {
    typealias Answer = (error: AXError, value: CFTypeRef?)

    private(set) var wentUnanswered = false
    /// Which element has focus couldn't be told, which isn't the same as none having it.
    private(set) var focusIsUnknown = false
    private let answer: (AXUIElement, String, CFTypeRef?) -> Answer

    init(answer: @escaping (AXUIElement, String, CFTypeRef?) -> Answer = { AccessibilityQuestions.asked($0, $1, for: $2) }) {
        self.answer = answer
    }

    func value(_ attribute: String, of element: AXUIElement, for parameter: CFTypeRef? = nil) -> CFTypeRef? {
        guard !wentUnanswered else { return nil }
        let (error, value) = answer(element, attribute, parameter)
        if error == .cannotComplete { wentUnanswered = true }
        return error == .success ? value : nil
    }

    private static func asked(_ element: AXUIElement, _ attribute: String, for parameter: CFTypeRef?) -> Answer {
        var value: CFTypeRef?
        let error = if let parameter {
            AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &value)
        } else {
            AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        }
        return (error, value)
    }

    func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, FocusedFieldLocator.messagingTimeout)
        let (error, value) = answer(systemWide, kAXFocusedUIElementAttribute, nil)
        focusIsUnknown = !FocusedFieldLocator.saysSomething(error)
        guard error == .success, let focused = Self.element(value) else { return nil }
        AXUIElementSetMessagingTimeout(focused, FocusedFieldLocator.messagingTimeout)
        return focused
    }

    /// What kind of field an element is, as far as passwords go.
    func secrecy(of element: AXUIElement) -> DictationFieldSecrecy {
        let (error, value) = answer(element, kAXSubroleAttribute, nil)
        return FocusedFieldLocator.secrecy(error, subrole: value as? String)
    }

    func element(_ attribute: String, of element: AXUIElement) -> AXUIElement? { Self.element(value(attribute, of: element)) }

    func role(of element: AXUIElement) -> String? { value(kAXRoleAttribute, of: element) as? String }

    func frame(of element: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero, size = CGSize.zero
        guard let position = Self.wrapped(value(kAXPositionAttribute, of: element)), AXValueGetValue(position, .cgPoint, &origin),
              let extent = Self.wrapped(value(kAXSizeAttribute, of: element)), AXValueGetValue(extent, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func selection(of element: AXUIElement) -> CFRange? {
        var range = CFRange()
        guard let value = Self.wrapped(value(kAXSelectedTextRangeAttribute, of: element)), AXValueGetValue(value, .cfRange, &range) else { return nil }
        return range
    }

    func bounds(of range: CFRange, in element: AXUIElement) -> CGRect? {
        var range = range
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        return Self.rect(value(kAXBoundsForRangeParameterizedAttribute, of: element, for: parameter))
    }

    /// The one question for text and not for a place, so a password field, which has no line breaks, isn't asked it.
    func isLineBreak(at location: Int, in element: AXUIElement) -> Bool {
        guard value(kAXSubroleAttribute, of: element) as? String != kAXSecureTextFieldSubrole as String else { return false }
        var range = CFRange(location: location, length: 1)
        guard let parameter = AXValueCreate(.cfRange, &range),
              let character = (value(kAXStringForRangeParameterizedAttribute, of: element, for: parameter) as? String)?.first else { return false }
        return character.isNewline
    }

    func selectedMarkers(of element: AXUIElement) -> AXTextMarkerRange? { Self.markers(value("AXSelectedTextMarkerRange", of: element)) }

    func bounds(of markers: AXTextMarkerRange, in element: AXUIElement) -> CGRect? {
        Self.rect(value("AXBoundsForTextMarkerRange", of: element, for: markers))
    }

    /// The piece of text a marker stands in, with how far in it is.
    func paragraph(at marker: AXTextMarker, in element: AXUIElement) -> (frame: CGRect, offset: Int, length: Int)? {
        guard let leaf = Self.element(value("AXUIElementForTextMarker", of: element, for: marker)), !CFEqual(leaf, element),
              role(of: leaf) == kAXStaticTextRole, let frame = frame(of: leaf),
              let all = Self.markers(value("AXTextMarkerRangeForUIElement", of: element, for: leaf)) else { return nil }
        let before = AXTextMarkerRangeCreate(nil, AXTextMarkerRangeCopyStartMarker(all), marker)
        guard let length = value("AXLengthForTextMarkerRange", of: element, for: all) as? Int,
              let offset = value("AXLengthForTextMarkerRange", of: element, for: before) as? Int else { return nil }
        return (frame, offset, length)
    }

    private static func wrapped(_ value: CFTypeRef?) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    private static func rect(_ value: CFTypeRef?) -> CGRect? {
        var rect = CGRect.zero
        guard let value = wrapped(value), AXValueGetValue(value, .cgRect, &rect) else { return nil }
        return rect
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func markers(_ value: CFTypeRef?) -> AXTextMarkerRange? {
        guard let value, CFGetTypeID(value) == AXTextMarkerRangeGetTypeID() else { return nil }
        return (value as! AXTextMarkerRange)
    }
}

/// A caret in the top-left coordinates Accessibility uses.
struct FoundCaret: Equatable {
    var rect: CGRect
    /// The line is the right one, the place in it a guess.
    var isGuess = false
}

/// Every app says in its own way where its caret is; this tries them from the most exact on.
enum CaretFinder {
    static func caret(in element: AXUIElement, within bounds: CGRect?, asking ask: AccessibilityQuestions) -> FoundCaret? {
        let selection = ask.selection(of: element)
        let markers = ask.selectedMarkers(of: element)
        let isEmpty = (selection?.length ?? 0) == 0
        // First, because Safari answers the plain range with the wrong end of an empty line.
        if let markers, let answer = ask.bounds(of: markers, in: element),
           let rect = isEmpty ? caret(answer, within: bounds) : selected(answer, within: bounds) {
            return FoundCaret(rect: rect)
        }
        if let selection {
            let rect = isEmpty
                ? insertionPoint(at: selection.location, in: element, within: bounds, asking: ask)
                : ask.bounds(of: selection, in: element).flatMap { selected($0, within: bounds) }
            if let rect { return FoundCaret(rect: rect) }
        }
        // Chrome and Electron know where a paragraph is, but not its letters, unless a screen reader runs.
        guard let markers, let text = ask.paragraph(at: AXTextMarkerRangeCopyEndMarker(markers), in: element) else { return nil }
        return caret(inParagraph: text.frame, offset: text.offset, length: text.length)
            .flatMap { caret($0, within: bounds) }
            .map { FoundCaret(rect: $0, isGuess: true) }
    }

    /// By the characters beside it: Terminal has no place for an empty selection, and AppKit's text views on macOS 27 give one a line too high.
    private static func insertionPoint(
        at location: Int, in element: AXUIElement, within bounds: CGRect?, asking ask: AccessibilityQuestions
    ) -> CGRect? {
        if let next = ask.bounds(of: CFRange(location: location, length: 1), in: element), let rect = caret(next, within: bounds) {
            return rect
        }
        if location > 0, !ask.isLineBreak(at: location - 1, in: element),
           let last = ask.bounds(of: CFRange(location: location - 1, length: 1), in: element),
           let rect = caret(last.offsetBy(dx: last.width, dy: 0), within: bounds) {
            return rect
        }
        return ask.bounds(of: CFRange(location: location, length: 0), in: element).flatMap { unconfirmed($0, within: bounds) }
    }

    // MARK: - What counts as a caret

    /// Higher than this it is a field or a page.
    static let tallestLine: CGFloat = 100
    private static let shortestLine: CGFloat = 4
    private static let slack: CGFloat = 4

    /// The left edge of an answer to an empty selection, when it is as high as a line and lies in the field it belongs to.
    static func caret(_ rect: CGRect, within bounds: CGRect?) -> CGRect? {
        guard isFinite(rect), (shortestLine...tallestLine).contains(rect.height) else { return nil }
        if let bounds, !bounds.insetBy(dx: -slack, dy: -slack).contains(CGPoint(x: rect.minX, y: rect.midY)) { return nil }
        return CGRect(x: rect.minX, y: rect.minY, width: min(rect.width, 2), height: rect.height)
    }

    /// An empty selection's answer with no character beside it to check it by. One of no width can be a line too high, so it counts for both lines and nothing is put over either.
    static func unconfirmed(_ rect: CGRect, within bounds: CGRect?) -> CGRect? {
        guard rect.width == 0 else { return caret(rect, within: bounds) }
        return caret(CGRect(x: rect.minX, y: rect.minY, width: 0, height: rect.height * 2), within: bounds)
    }

    /// The part of a selection that shows.
    static func selected(_ rect: CGRect, within bounds: CGRect?) -> CGRect? {
        guard isFinite(rect), rect.height >= shortestLine else { return nil }
        guard let bounds else { return rect }
        let shown = rect.intersection(bounds)
        return shown.isNull || shown.height < shortestLine ? nil : shown
    }

    /// A caret placed by counting letters: in a line by its share of the width, in a longer paragraph at the start of the last line, so nothing put under it covers the text.
    static func caret(inParagraph frame: CGRect, offset: Int, length: Int) -> CGRect? {
        guard isFinite(frame), frame.width > 0, length > 0 else { return nil }
        let letter = frame.width / CGFloat(length)
        // A letter is about half as wide as its line is high, so a frame much higher than that has several lines.
        guard length >= 10, frame.height > letter * 3.6 else {
            return CGRect(x: frame.minX + letter * CGFloat(min(max(offset, 0), length)), y: frame.minY, width: 0, height: frame.height)
        }
        let line = min(frame.height, 20)
        return CGRect(x: frame.minX, y: frame.maxY - line, width: 0, height: line)
    }

    /// A web page's terminal or editor types into a hidden field the size of a letter, which it moves along with its own caret.
    static func caret(heldBy field: CGRect) -> FoundCaret? {
        guard field.width <= field.height, field.height <= 40, let rect = caret(field, within: nil) else { return nil }
        return FoundCaret(rect: rect)
    }

    static func isFinite(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite
    }
}
