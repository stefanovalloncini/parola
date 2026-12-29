import SwiftUI
import ParolaCore

/// The formats a recording can be shared in; with only one to choose, the button shares at once.
struct ShareMenu<Label: View>: View {
    let formats: [ShareFormat]
    let share: (ShareFormat) -> Void
    /// Opens the page on which a part is chosen; nil where there is no part to choose.
    var sharePart: (() -> Void)?
    @ViewBuilder let label: Label

    var body: some View {
        if formats.count == 1, let only = formats.first {
            Button { share(only) } label: { label }
        } else {
            Menu {
                ForEach(ShareFormat.groups, id: \.self) { group in
                    Section {
                        ForEach(group.filter(formats.contains)) { format in
                            Button { share(format) } label: {
                                SwiftUI.Label { Text(format.title) } icon: { Image(systemName: format.symbol) }
                            }
                        }
                    }
                }
                if let sharePart {
                    Section { Button("Part of It…", systemImage: "text.viewfinder", action: sharePart) }
                }
            } label: {
                label
            }
            // Text stays first where the menu opens upwards.
            .menuOrder(.fixed)
        }
    }
}

/// The share button's face: it turns when a file takes longer than a moment.
struct ShareSymbol: View {
    let isSlow: Bool

    var body: some View {
        if isSlow {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: "square.and.arrow.up")
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension View {
    /// The system's share sheet, once there is something to hand to it.
    func shareSheet(_ sharing: TranscriptSharing) -> some View {
        sheet(item: Bindable(sharing).payload) { payload in
            ActivityView(items: [payload.activityItem])
                .presentationDetents([.medium, .large])
        }
    }
}
