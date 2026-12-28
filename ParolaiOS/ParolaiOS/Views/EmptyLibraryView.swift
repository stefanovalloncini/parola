import SwiftUI

/// A library with nothing in it yet: the recording page at rest, with the one button that starts it.
struct EmptyLibraryView: View {
    /// Beside the iPad's start page, which has the buttons.
    let isSidebar: Bool
    /// Off while the last recording is being saved, as the library's own button is.
    let canRecord: Bool
    let actions: LibraryListView.Actions

    @State private var height: CGFloat = 0

    var body: some View {
        if isSidebar {
            Text("Your recordings will be listed here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DS.Spacing.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                page
                    .frame(maxWidth: 440)
                    .padding(.horizontal, DS.Spacing.large)
                    .padding(.vertical, DS.Spacing.medium)
                    .frame(maxWidth: .infinity, minHeight: height)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var page: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            SoundAtRest()
                .padding(.bottom, DS.Spacing.xlarge)
            Button(action: actions.record) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(DS.Color.onAccent)
                    .frame(width: 88, height: 88)
                    .background(Circle().fill(DS.Color.recordingFill))
                    .contentShape(.circle)
            }
            .buttonStyle(RecordHeroStyle())
            .disabled(!canRecord)
            .opacity(canRecord ? 1 : DS.Opacity.disabled)
            .accessibilityLabel(Text("Record"))
            VStack(spacing: DS.Spacing.tight) {
                Text("Record")
                    .font(.title3.weight(.semibold))
                    .accessibilityHidden(true)
                Text("The sound is saved as it comes in, the text follows when you stop.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, DS.Spacing.medium)
            Spacer(minLength: DS.Spacing.large)
            Button(action: actions.importFile) {
                Text("Import a File…")
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .quietButton()
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
    }
}

/// The recording page's waveform before a sound has come in.
private struct SoundAtRest: View {
    nonisolated private static let barWidth: CGFloat = 3
    nonisolated private static let gap: CGFloat = 2
    @State private var bars = 0

    var body: some View {
        SoundBars(heights: Array(repeating: 0, count: bars), colors: Array(repeating: .secondary, count: bars), width: Self.barWidth)
            .frame(height: 24)
            .opacity(0.5)
            .onGeometryChange(for: Int.self) { Int(($0.size.width + Self.gap) / (Self.barWidth + Self.gap)) } action: { bars = $0 }
    }
}

private struct RecordHeroStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
    }
}
