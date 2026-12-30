import SwiftUI

/// One of a few parts of a page. SwiftUI gives every segment the same width, which cuts "Zusammenfassung" beside two others.
struct SegmentSwitch<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> LocalizedStringResource
    @Binding var selection: Item
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Segments keep their small type at any size.
        if typeSize.isAccessibilitySize {
            Picker("Show", selection: $selection) {
                ForEach(items, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.menu)
            // Its words begin where the page's do: the button keeps room for a fill it doesn't have.
            .padding(.leading, -DS.Spacing.medium)
        } else {
            Segments(titles: items.map { String(localized: title($0)) }, chosen: items.firstIndex(of: selection)) { index in
                if items.indices.contains(index) { selection = items[index] }
            }
        }
    }
}

private struct Segments: UIViewRepresentable {
    let titles: [String]
    let chosen: Int?
    let pick: (Int) -> Void

    final class Coordinator {
        var titles: [String] = []
        var pick: (Int) -> Void = { _ in }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl()
        control.apportionsSegmentWidthsByContent = true
        control.addAction(UIAction { [coordinator = context.coordinator] action in
            guard let control = action.sender as? UISegmentedControl else { return }
            coordinator.pick(control.selectedSegmentIndex)
        }, for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.pick = pick
        if titles != context.coordinator.titles {
            context.coordinator.titles = titles
            control.removeAllSegments()
            for (index, title) in titles.enumerated() { control.insertSegment(withTitle: title, at: index, animated: false) }
        }
        control.selectedSegmentIndex = chosen ?? UISegmentedControl.noSegment
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        let size = uiView.intrinsicContentSize
        return CGSize(width: proposal.replacingUnspecifiedDimensions(by: size).width, height: size.height)
    }
}
