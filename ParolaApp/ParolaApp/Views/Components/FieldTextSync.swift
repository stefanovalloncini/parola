import AppKit
import SwiftUI

extension View {
    /// SwiftUI's field shows words that Accessibility sets while the cursor is elsewhere, and doesn't tell its binding: Send stayed grey under a full field.
    /// This hands the binding what the field shows.
    func takesTextSetFromOutside(_ text: Binding<String>) -> some View {
        background { FieldTextSync(text: text).accessibilityHidden(true) }
    }
}

private struct FieldTextSync: NSViewRepresentable {
    let text: Binding<String>

    func makeNSView(context: Context) -> FieldTextSyncView {
        FieldTextSyncView()
    }

    func updateNSView(_ view: FieldTextSyncView, context: Context) {
        view.text = text
    }
}

private final class FieldTextSyncView: NSView {
    var text: Binding<String>? {
        didSet { if field == nil { needsLayout = true } }
    }
    private weak var field: NSTextField?
    private var watching: NSKeyValueObservation?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The field may join the window after this view does.
        DispatchQueue.main.async { [weak self] in self?.watchField() }
    }

    private func watchField() {
        guard let window, field?.window !== window else { return }
        let place = convert(bounds, to: nil)
        // Text that is only shown can be an NSTextField too, and a long answer runs on behind the question.
        field = Self.fields(in: window.contentView).first { $0.isEditable && $0.convert($0.bounds, to: nil).intersects(place) }
        watching = field?.cell?.observe(\.stringValue) { [weak self] _, _ in
            // A turn later, as SwiftUI sets the field too, and by then the binding has the same words.
            DispatchQueue.main.async { self?.handOver() }
        }
    }

    private func handOver() {
        guard let field, field.currentEditor() == nil, let text, text.wrappedValue != field.stringValue else { return }
        text.wrappedValue = field.stringValue
    }

    private static func fields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        return ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields)
    }
}
