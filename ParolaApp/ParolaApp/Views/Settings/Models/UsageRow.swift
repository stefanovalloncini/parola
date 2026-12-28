import SwiftUI

struct UsageRow: View {
    let label: LocalizedStringKey
    let value: String
    var delete: Delete?

    struct Delete {
        let help: LocalizedStringKey
        let isDeleting: Bool
        let action: () -> Void
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(DS.Font.body)
                .foregroundStyle(DS.Color.primaryText)
            Spacer()
            if let delete {
                if delete.isDeleting {
                    ProgressView().controlSize(.small)
                } else {
                    Button(action: delete.action) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(DS.Color.secondaryText)
                    .help(delete.help)
                    .accessibilityLabel(Text(delete.help))
                }
            }
            Text(value)
                .font(DS.Font.bodyDigits)
                .foregroundStyle(DS.Color.secondaryText)
        }
    }
}
