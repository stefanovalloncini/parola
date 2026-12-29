import SwiftUI
import ParolaCore

/// Beside an AI run that failed: the other models set up on this Mac, for this one attempt, or the way to the page where one gets one.
struct TryAnotherModel: View {
    @Environment(AppModel.self) private var model
    let failure: AIFailure
    /// The part of the screen it stands in, as its accessibility identifiers begin.
    let place: String
    /// For a button style of the app's own, in which the system draws no arrow.
    var drawsArrow = false
    let ask: (LanguageModelProviderChoice) -> Void
    @State private var pending: OtherModels.Option?

    var body: some View {
        let options = OtherModels.options(in: model, besides: failure.asked)
        if options.isEmpty {
            OpenAISettingsButton(leaf: "\(place).Button.OpenAISettings")
        } else {
            Menu {
                let here = options.filter { !$0.leavesThisMac }, online = options.filter(\.leavesThisMac)
                if !here.isEmpty {
                    Section("On This Mac") { rows(here) }
                }
                if !online.isEmpty {
                    Section("Online: the text leaves this Mac") { rows(online) }
                }
                Divider()
                OpenAISettingsButton(leaf: "\(place).Button.OpenAISettings")
            } label: {
                HStack(spacing: DS.Spacing.tight) {
                    Text("Try Another Model")
                    if drawsArrow {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                }
            }
            .menuStyle(.button)
            .menuIndicator(drawsArrow ? .hidden : .automatic)
            .help("For this attempt only. Settings stay as they are.")
            .axLeaf("\(place).Menu.TryAnotherModel")
            .sheet(item: $pending) { option in
                RemoteAIAcknowledgementSheet(
                    serviceName: model.languageModelServiceName(for: option.choice) ?? option.name,
                    onAccept: {
                        model.acknowledgeRemoteAI()
                        pending = nil
                        ask(option.choice)
                    },
                    onCancel: { pending = nil }
                )
            }
        }
    }

    private func rows(_ options: [OtherModels.Option]) -> some View {
        ForEach(options) { option in
            Button {
                if model.needsRemoteAIAcknowledgement(for: option.choice) { pending = option } else { ask(option.choice) }
            } label: {
                Text(verbatim: option.name)
            }
            .axLeaf("\(place).MenuItem.TryModel")
        }
    }
}
