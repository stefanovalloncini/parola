import ParolaCore
import SwiftUI

/// Asks which version of a recording to keep that was changed on two devices. ⎋ leaves the question for later.
struct ClashSheet: View {
    let clash: LibrarySync.Clash
    let sync: ICloudSync
    @Environment(\.dismiss) private var dismiss
    @State private var isKeeping = false
    @State private var failure: String?

    var body: some View {
        let comparison = ClashComparison(clash)
        SheetFrame(
            titleVerbatim: comparison.title,
            onClose: { dismiss() },
            content: {
                VStack(alignment: .leading, spacing: DS.Spacing.regular) {
                    Text("This recording was changed on two devices before they could sync. Which version do you want to keep?")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: DS.Spacing.regular) {
                        version(comparison.here, name: Text("This Mac"), keepsHere: true)
                        version(comparison.there, name: comparison.there.device.map { Text(verbatim: $0) } ?? Text("Other device"), keepsHere: false)
                    }
                    if let failure { Text(verbatim: failure).foregroundStyle(DS.Color.dangerText) }
                }
                .font(DS.Font.body)
                .padding(DS.Spacing.regular)
            },
            footer: {
                HStack(spacing: DS.Spacing.small) {
                    Text("The other version goes to Recently Deleted.")
                        .font(DS.Font.secondary)
                        .foregroundStyle(DS.Color.secondaryText)
                    Spacer(minLength: DS.Spacing.small)
                    Button("Not Now") { dismiss() }
                        .sheetSecondaryAction()
                        .axLeaf("Button.NotNow")
                }
            }
        )
        .sheetSize(width: 620, minHeight: 260, maxHeight: 560)
        .disabled(isKeeping)
        .axBranch("Clash")
    }

    private func version(_ version: ClashComparison.Version, name: Text, keepsHere: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.small) {
            name.font(DS.Font.body.weight(.semibold))
            Text("Changed \(AppFormat.dateAndTime(version.editedAt))")
                .font(DS.Font.secondary)
                .foregroundStyle(DS.Color.secondaryText)
            Group {
                if version.line.isEmpty {
                    Text("Speakers, summary or chat differ.").foregroundStyle(DS.Color.secondaryText)
                } else {
                    Text(verbatim: version.line).lineLimit(6)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
            Button("Keep This Version") { keep(here: keepsHere) }
                .sheetButton()
                .accessibilityHint(name)
                .axLeaf(keepsHere ? "Button.KeepHere" : "Button.KeepThere")
        }
        .padding(DS.Spacing.regular)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: DS.Radius.regular, style: .continuous))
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

/// The library's line about recordings that wait for an answer.
struct ClashBanner: View {
    @Environment(AppModel.self) private var model: AppModel?
    @State private var answering: LibrarySync.Clash?

    var body: some View {
        if let sync = model?.iCloud.sync, let first = sync.clashes.first {
            HStack(spacing: DS.Spacing.small) {
                Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange).accessibilityHidden(true)
                Text(sync.clashes.count == 1 ? "A recording was changed on two devices." : "\(sync.clashes.count) recordings were changed on two devices.")
                Spacer(minLength: DS.Spacing.small)
                Button("Choose…") { answering = first }.axLeaf("Library.Button.ChooseVersion")
            }
            .font(DS.Font.body)
            .padding(DS.Spacing.regular)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: DS.Radius.regular, style: .continuous))
            .padding(.top, DS.Spacing.regular)
            .sheet(item: $answering) { ClashSheet(clash: $0, sync: sync) }
        }
    }
}
