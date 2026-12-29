import ParolaCore
import SwiftUI

/// Asks before a model comes down over a connection that may cost the person: what it is for, how large it is, and what happens meanwhile.
struct ModelQuestionSheet: View {
    let request: CellularDownloadGate.Request
    let reply: (DownloadAnswer) -> Void
    @State private var height: CGFloat = 420

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.large) {
                Text(title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: DS.Spacing.medium) {
                    fact("arrow.down", Text("\(request.label) is \(AppFormat.byteSize(request.bytes)). Downloaded once, it works without a connection."))
                    fact("antenna.radiowaves.left.and.right", Text("You’re on mobile data, a hotspot or in Low Data Mode."))
                    if let meanwhile { fact("checkmark", Text(meanwhile)) }
                }
                buttons
            }
            .padding(.horizontal, DS.Spacing.large)
            .padding(.top, DS.Spacing.large + DS.Spacing.medium)
            .padding(.bottom, DS.Spacing.small)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(.systemBackground))
    }

    private var title: LocalizedStringKey {
        switch request.purpose {
        case .model: "Download \(request.label)?"
        case .savedRecording, .transcribingAgain, .file, .runningRecording, .captions: "Parola needs a model to write the text"
        }
    }

    private var meanwhile: LocalizedStringKey? {
        switch request.purpose {
        case .model: nil
        case .savedRecording: "Your recording is saved. Its text comes when the model is here."
        case .transcribingAgain: "The recording keeps its text. Once the model is here, tap Transcribe Again."
        case .file: "Your file is kept. Its text comes when the model is here."
        case .runningRecording: "The recording goes on. Its text comes when the model is here."
        case .captions: "Live Captions start when the model is here."
        }
    }

    private func fact(_ symbol: String, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.regular) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DS.Color.accentInk)
                .frame(width: 24)
                .accessibilityHidden(true)
            text
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var buttons: some View {
        VStack(spacing: DS.Spacing.regular) {
            Button { reply(.now) } label: { wide("Download Now") }
                .buttonStyle(.borderedProminent)
            Button { reply(.onWiFi) } label: { wide("Wait for Wi-Fi") }
                .quietButton()
            Button { reply(.no) } label: { wide("Not Now") }
                .buttonStyle(.borderless)
                .tint(DS.Color.accentInk)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    private func wide(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.headline).frame(maxWidth: .infinity)
    }
}
