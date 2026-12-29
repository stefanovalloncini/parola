import SwiftUI

/// Keeps the line at the top of a page of text where it is while a window is made wider or narrower: every line takes another height then, and the page would slide away under it.
private struct PlaceAcrossWidths<Line: Hashable & Sendable>: ViewModifier {
    /// Nil while the page stands at its very top.
    let firstSeen: () -> Line?
    let proxy: ScrollViewProxy
    @State private var place = Place()

    @MainActor
    private final class Place {
        var line: Line?
        var noting: Task<Void, Never>?
        var returning: Task<Void, Never>?
    }

    func body(content: Content) -> some View {
        content
            .onScrollTargetVisibilityChange(idType: Line.self, threshold: 0.2) { _ in note() }
            .onScrollPhaseChange { _, _ in note() }
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { before, _ in if before > 0 { widthChanged() } }
    }

    /// Only once the page stands still: lines laid out anew are seen anew before the new width is told.
    private func note() {
        guard place.returning == nil else { return }
        place.noting?.cancel()
        place.noting = Task {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            place.line = firstSeen()
        }
    }

    private func widthChanged() {
        place.noting?.cancel()
        place.returning?.cancel()
        guard UIDevice.current.userInterfaceIdiom == .pad, let line = place.line else { return }
        place.returning = Task {
            // Twice: a list guesses the height of lines it hasn't drawn, and can miss.
            for wait in [30, 250] {
                guard (try? await Task.sleep(for: .milliseconds(wait))) != nil else { return }
                proxy.scrollTo(line, anchor: .top)
            }
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            place.returning = nil
        }
    }
}

extension View {
    func keepsPlaceAcrossWidths<Line: Hashable & Sendable>(firstSeen: @escaping () -> Line?, proxy: ScrollViewProxy) -> some View {
        modifier(PlaceAcrossWidths(firstSeen: firstSeen, proxy: proxy))
    }
}
