import SwiftUI

/// A recording drawn by its own sound: a bar for each stretch of it, a dot where it is quiet.
struct SoundBars: View {
    let heights: [Double]
    let colors: [Color]
    let width: CGFloat

    var body: some View {
        Canvas { [heights, colors, width] context, size in
            guard !heights.isEmpty, heights.count == colors.count else { return }
            let step = size.width / CGFloat(heights.count)
            for (index, share) in heights.enumerated() {
                let height = share <= 0 ? width : max(width, CGFloat(share) * size.height)
                let rect = CGRect(x: step * (CGFloat(index) + 0.5) - width / 2, y: (size.height - height) / 2, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(colors[index]))
            }
        }
        .accessibilityHidden(true)
    }
}
