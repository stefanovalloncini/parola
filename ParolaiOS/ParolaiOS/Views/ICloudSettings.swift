import ParolaCore
import SwiftUI

struct ICloudSettings: View {
    let sync: ICloudSync
    @State private var confirmingStop = false
    @State private var failure: String?
    @State private var answering: LibrarySync.Clash?

    var body: some View {
        Form {
            Section {
                Toggle("Sync with iCloud", isOn: Binding(get: { sync.isOn }, set: { on in
                    if on { Task { await sync.turnOn() } } else { confirmingStop = true }
                }))
                .confirmationDialog("Stop syncing on this device?", isPresented: $confirmingStop, titleVisibility: .visible) {
                    Button("Stop Syncing") { stop(deletingCopy: false) }
                    Button("Stop and Delete from iCloud", role: .destructive) { stop(deletingCopy: true) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Everything stays on this device. If you delete the copy in iCloud, your other devices stop syncing too and keep what they have.")
                }
                if sync.isOn { standing }
            } footer: {
                Text("Your Mac, iPhone and iPad then have the same recordings: text, titles, notes and labels. They go through your own iCloud, not through us.")
            }
            if sync.isOn {
                if !sync.clashes.isEmpty { clashes }
                Section {
                    Toggle("Audio too", isOn: Binding(get: { sync.carriesSounds }, set: { on in Task { await sync.setCarriesSounds(on) } }))
                } footer: {
                    Text("An hour takes about 20 MB of your iCloud storage. This device downloads the audio of a recording when you ask for it. Videos stay where they are.")
                }
            }
        }
        .formColors()
        .navigationTitle(Text(verbatim: "iCloud"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $answering) { ClashSheet(clash: $0, sync: sync).pageMessages(.quietSheet) }
        .alert("Couldn’t stop syncing", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: $0) }
    }

    @ViewBuilder
    private var standing: some View {
        switch sync.standing {
        case .off:
            EmptyView()
        case .working:
            LabeledContent("Syncing…") { ProgressView() }
        case .upToDate(let date):
            LabeledContent("Up to date") { Text(date, format: .dateTime.hour().minute()) }
        case .stopped(let reason):
            stopped(Self.text(for: reason), button: Self.button(for: reason))
        case .failed(let message):
            stopped(message, button: String(localized: "Try Again"))
        }
    }

    @ViewBuilder
    private func stopped(_ text: String, button: String?) -> some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange)
        }
        if let button {
            Button { Task { await sync.startAgain() } } label: { Text(verbatim: button).foregroundStyle(DS.Color.accentInk) }
        }
    }

    static func text(for reason: CloudSync.Pause) -> String {
        switch reason {
        case .signedOut: String(localized: "Sign in to iCloud in the Settings app, and syncing goes on.")
        case .otherAccount: String(localized: "This device uses another iCloud account now. Nothing is sent until you say so.")
        case .emptied: String(localized: "The recordings in iCloud were deleted. The ones on this device are all still here.")
        case .full: String(localized: "Your iCloud storage is full.")
        }
    }

    static func button(for reason: CloudSync.Pause) -> String? {
        switch reason {
        case .signedOut: nil
        case .otherAccount: String(localized: "Sync with This Account")
        case .emptied: String(localized: "Send Them Again")
        case .full: String(localized: "Try Again")
        }
    }

    private var clashes: some View {
        Section("Changed on two devices") {
            ForEach(sync.clashes) { clash in
                Button { answering = clash } label: {
                    LabeledContent {
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    } label: {
                        Text(verbatim: ClashComparison(clash).title).foregroundStyle(Color.primary)
                    }
                }
            }
        }
    }

    private func stop(deletingCopy: Bool) {
        Task {
            do {
                try await sync.turnOff(deletingCopy: deletingCopy)
            } catch {
                failure = FailureText.message(for: error)
            }
        }
    }
}
