import ParolaCore
import SwiftUI

struct ICloudPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsForm {
            if let sync = model.iCloud.sync {
                ICloudSettings(sync: sync)
            } else {
                SettingsSection {
                    SettingRow("Sync with iCloud", description: "This copy of Parola can't use iCloud.") { EmptyView() }
                }
            }
        }
    }
}

private struct ICloudSettings: View {
    let sync: ICloudSync
    @State private var confirmingStop = false
    @State private var failure: String?
    @State private var answering: LibrarySync.Clash?

    var body: some View {
        SettingsSection {
            SettingToggle(
                "Sync with iCloud",
                description: "Your Mac, iPhone and iPad then have the same recordings: text, titles, notes and labels. They go through your own iCloud, not through us.",
                isOn: Binding(get: { sync.isOn }, set: { on in
                    if on { Task { await sync.turnOn() } } else { confirmingStop = true }
                })
            )
            .axLeaf("ICloud.Toggle.Sync")
            .confirmationDialog("Stop syncing on this Mac?", isPresented: $confirmingStop, titleVisibility: .visible) {
                Button("Stop Syncing") { stop(deletingCopy: false) }
                Button("Stop and Delete from iCloud", role: .destructive) { stop(deletingCopy: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Everything stays on this Mac. If you delete the copy in iCloud, your other devices stop syncing too and keep what they have.")
            }
            if sync.isOn { standing }
        }
        if sync.isOn {
            if !sync.clashes.isEmpty { clashes }
            SettingsSection {
                SettingToggle(
                    "Audio too",
                    description: "An hour takes about 20 MB of your iCloud storage. This Mac downloads the audio of all your recordings. Videos stay where they are.",
                    isOn: Binding(get: { sync.carriesSounds }, set: { on in Task { await sync.setCarriesSounds(on) } })
                )
                .axLeaf("ICloud.Toggle.Audio")
            }
        }
        Color.clear.frame(height: 0)
            .sheet(item: $answering) { ClashSheet(clash: $0, sync: sync) }
            .alert("Couldn't stop syncing", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text(verbatim: $0) }
    }

    @ViewBuilder
    private var standing: some View {
        switch sync.standing {
        case .off:
            EmptyView()
        case .working:
            SettingRow("Syncing…") { ProgressView().controlSize(.small) }
        case .upToDate(let date):
            SettingRow("Up to date") { Text(date, format: .dateTime.hour().minute()).foregroundStyle(DS.Color.secondaryText) }
        case .stopped(let reason):
            SettingRow(titleVerbatim: Self.text(for: reason)) { again(Self.button(for: reason)) }
        case .failed(let message):
            SettingRow(titleVerbatim: message) { again(String(localized: "Try Again")) }
        }
    }

    @ViewBuilder
    private func again(_ title: String?) -> some View {
        if let title {
            Button { Task { await sync.startAgain() } } label: { Text(verbatim: title) }
                .axLeaf("ICloud.Button.StartAgain")
        }
    }

    private static func text(for reason: CloudSync.Pause) -> String {
        switch reason {
        case .signedOut: String(localized: "Sign in to iCloud in System Settings, and syncing goes on.")
        case .otherAccount: String(localized: "This Mac uses another iCloud account now. Nothing is sent until you say so.")
        case .emptied: String(localized: "The recordings in iCloud were deleted. The ones on this Mac are all still here.")
        case .full: String(localized: "Your iCloud storage is full.")
        }
    }

    private static func button(for reason: CloudSync.Pause) -> String? {
        switch reason {
        case .signedOut: nil
        case .otherAccount: String(localized: "Sync with This Account")
        case .emptied: String(localized: "Send Them Again")
        case .full: String(localized: "Try Again")
        }
    }

    private var clashes: some View {
        SettingsSection("Changed on two devices") {
            ForEach(sync.clashes) { clash in
                SettingRow(titleVerbatim: ClashComparison(clash).title) {
                    Button("Choose…") { answering = clash }.axLeaf("ICloud.Button.Choose")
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
