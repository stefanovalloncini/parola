import SwiftUI

struct ShareSheet: View {
    let model: ShareModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                content
                Spacer(minLength: 0)
                actions
            }
            .padding(20)
            .navigationTitle("Parola")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.state == .ready || model.state == .failed {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: model.cancel)
                    }
                }
            }
        }
        .buttonBorderShape(.capsule)
        .interactiveDismissDisabled(model.state == .saving)
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .ready, .saving:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(model.candidates, content: row)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        case .saved(let count):
            message(count == 1 ? "Parola will transcribe it when you open it." : "Parola will transcribe them next time you open it.", symbol: "checkmark.circle.fill")
        case .unsupported:
            message("Parola can only transcribe audio and video files.", symbol: "exclamationmark.circle")
        case .unavailable:
            message("Sharing to Parola isn't available right now.", symbol: "exclamationmark.circle")
        case .failed:
            message("Couldn't save the file. Try again.", symbol: "exclamationmark.circle")
        }
    }

    @ViewBuilder private var actions: some View {
        switch model.state {
        case .ready:
            Text("Parola keeps a copy and writes the text when you open it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button { Task { await model.save() } } label: {
                Text("Transcribe in Parola").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        case .saving:
            ProgressView("Saving…")
        case .saved, .unsupported, .unavailable:
            Button { model.finish() } label: {
                Text("Done").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        case .failed:
            Button { model.retry() } label: {
                Text("Try again").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    /// As the library lists a recording.
    private func row(_ candidate: ShareModel.Candidate) -> some View {
        HStack(spacing: 12) {
            let color = color(isVideo: candidate.isVideo)
            Image(systemName: candidate.isVideo ? "film" : "waveform")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
                .background(color.opacity(scheme == .dark ? 0.22 : 0.13), in: .rect(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.name).fontWeight(.semibold).lineLimit(2)
                if let seconds = candidate.seconds {
                    Text(Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func color(isVideo: Bool) -> Color {
        let pair = isVideo ? BrandPalette.KindSound.video : BrandPalette.KindSound.audio
        return Color(uiColor: UIColor { traits in
            let shade = traits.userInterfaceStyle == .dark ? pair.dark : pair.light
            return UIColor(red: shade.r, green: shade.g, blue: shade.b, alpha: shade.a)
        })
    }

    private func message(_ text: LocalizedStringKey, symbol: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.tint)
            Text(text).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }
}
