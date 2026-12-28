import ParolaCore
import SwiftUI

/// Asks which version of a recording to keep that was changed on two devices.
struct ClashSheet: View {
    let clash: LibrarySync.Clash
    let sync: ICloudSync
    @Environment(\.dismiss) private var dismiss
    @State private var isKeeping = false
    @State private var failure: String?

    var body: some View {
        let comparison = ClashComparison(clash)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.large) {
                    VStack(alignment: .leading, spacing: DS.Spacing.small) {
                        Text(verbatim: comparison.title).font(.title2.weight(.bold))
                        Text("This recording was changed on two devices before they could sync. Which version do you want to keep?")
                            .foregroundStyle(.secondary)
                    }
                    version(comparison.here, name: Text(thisDevice), keepsHere: true)
                    version(comparison.there, name: comparison.there.device.map { Text(verbatim: $0) } ?? Text("Other device"), keepsHere: false)
                    Text("The other version goes to Recently Deleted.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let failure { Text(verbatim: failure).font(.footnote).foregroundStyle(.red) }
                }
                .padding(DS.Layout.screenMargin)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } }
            }
        }
        .disabled(isKeeping)
    }

    private var thisDevice: LocalizedStringResource {
        UIDevice.current.userInterfaceIdiom == .pad ? "This iPad" : "This iPhone"
    }

    private func version(_ version: ClashComparison.Version, name: Text, keepsHere: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.regular) {
            VStack(alignment: .leading, spacing: 2) {
                name.font(.headline)
                Text("Changed \(AppFormat.dateAndTime(version.editedAt))").font(.footnote).foregroundStyle(.secondary)
            }
            if version.line.isEmpty {
                Text("Speakers, summary or chat differ.").foregroundStyle(.secondary)
            } else {
                Text(verbatim: version.line).lineLimit(5)
            }
            Button { keep(here: keepsHere) } label: {
                Text("Keep This Version").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(DS.Color.accentInk)
            .accessibilityHint(name)
        }
        .padding(DS.Spacing.regular)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: DS.Radius.bubble, style: .continuous))
    }

    private func keep(here: Bool) {
        isKeeping = true
        Task {
            do {
                try await sync.settle(clash, keepsHere: here)
                dismiss()
            } catch {
                failure = FailureText.message(for: error)
                isKeeping = false
            }
        }
    }
}

/// In the player's place while the sound of a recording is only in iCloud.
struct SoundInICloudBar: View {
    let sound: SyncedSound
    let isOnTheWay: Bool
    let fetch: () -> Void

    var body: some View {
        HStack(spacing: DS.Spacing.regular) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text("The audio is in iCloud")
                    Text(verbatim: AppFormat.byteSize(Int64(sound.bytes))).font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "icloud")
            }
            Spacer(minLength: DS.Spacing.small)
            if isOnTheWay {
                ProgressView()
            } else {
                Button("Download", action: fetch).buttonStyle(.bordered).tint(DS.Color.accentInk)
            }
        }
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.vertical, DS.Spacing.regular)
        .accessibilityElement(children: .combine)
    }
}
