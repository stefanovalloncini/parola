import SwiftUI
import ParolaCore

struct DoneScreen: View {
    var isActive: Bool = true
    let firstRun: FirstRunDownload
    let onFinish: () -> Void
    let onTryIt: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var openPlace: RecordAnywherePlace?
    @State private var microphoneIsOff = MicrophoneAccess.isOff

    var body: some View {
        OnboardingScreen(primaryTitle: "onboarding.done.cta", primaryAction: onFinish) {
            OnboardingHeader(headline: "onboarding.done.headline", lines: [], isActive: isActive)
            VStack(spacing: 12) {
                FirstNoteCard(microphoneIsOff: microphoneIsOff) {
                    if microphoneIsOff { MicrophoneAccess.openSettings(comingBackTo: .done) } else { onTryIt() }
                }
                if let state = firstRun.card(for: model.settings.modelName, in: model.downloadLane) {
                    let variant = ModelCatalog.variant(id: model.settings.modelName)
                    DownloadCard(
                        name: variant?.displayName ?? model.settings.modelName,
                        bytes: variant?.sizeBytes ?? 0,
                        state: state,
                        retry: retry,
                        downloadAnyway: { model.downloadAnyway(model.settings.modelName) }
                    )
                }
                RecordAnywhereCard(open: { openPlace = $0 })
            }
            .padding(.top, 24)
            .onboardingEntrance(order: 2, isActive: isActive)
        }
        .sheet(item: $openPlace) { RecordAnywhereSheet(place: $0) }
        .onChange(of: isActive) { _, active in if active { microphoneIsOff = MicrophoneAccess.isOff } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { microphoneIsOff = MicrophoneAccess.isOff } }
        .onAppear {
            #if DEBUG
            if isActive { openPlace = OnboardingPreview.all.lazy.compactMap(RecordAnywherePlace.init(preview:)).first }
            #endif
        }
    }

    private func retry() {
        if case .heldUp = firstRun.card(for: model.settings.modelName, in: model.downloadLane) {
            return model.downloadLane.resume(model.settings.modelName)
        }
        let appModel = model
        let download = firstRun
        Task { await download.retry(for: appModel) }
    }
}

private struct FirstNoteCard: View {
    let microphoneIsOff: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: microphoneIsOff ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(microphoneIsOff ? Color.secondary : DS.Color.onAccent)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(microphoneIsOff ? Color(.secondarySystemFill) : DS.Color.recordingFill))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("onboarding.done.first.title")
                        .font(.headline)
                    Text(microphoneIsOff ? "Parola can't record without the microphone." : "onboarding.done.first.body")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if microphoneIsOff {
                        Text("Open Settings")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(DS.Color.accentInk)
                            .padding(.top, 4)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .onboardingCard()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("onboarding.done.try")
    }
}

private struct DownloadCard: View {
    let name: String
    let bytes: Int64
    let state: DownloadCardState
    let retry: () -> Void
    let downloadAnyway: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            OnboardingIconChip(symbol: symbol).frame(minWidth: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: name)
                    .font(.headline)
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .onboardingCard()
        .animation(.smooth, value: state)
    }

    private var symbol: String {
        switch state {
        case .downloading, .heldUp, .later: "arrow.down"
        case .ready: "checkmark"
        case .failed: "exclamationmark.triangle"
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch state {
        case .downloading(let fraction):
            Text("onboarding.done.download.progress")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ProgressView(value: fraction)
                    .tint(DS.Color.brand)
                Text(AppFormat.percent(fraction))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.top, 6)
        case .ready:
            Text("onboarding.done.download.ready")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .failed(let message):
            stopped(message, wayOn: "Try Again", action: retry)
        case .heldUp(.metered):
            stopped(DownloadText.heldUp(.metered), wayOn: "Download Anyway", action: downloadAnyway)
        case .heldUp(let state):
            stopped(DownloadText.heldUp(state), wayOn: "Try Again", action: retry)
        case .later:
            (bytes > 0 ? Text("onboarding.done.download.later.size \(AppFormat.byteSize(bytes))") : Text("onboarding.done.download.later"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func stopped(_ message: String, wayOn: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Text(verbatim: message)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Button(wayOn, action: action)
            .quietButton()
            .padding(.top, 6)
    }
}

private struct RecordAnywhereCard: View {
    let open: (RecordAnywherePlace) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("onboarding.done.anywhere")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: 8) {
                ForEach(RecordAnywherePlace.places(for: UIDevice.current.userInterfaceIdiom)) { place in
                    Button {
                        open(place)
                    } label: {
                        HStack(spacing: DS.Spacing.snug) {
                            Image(systemName: place.symbol)
                            Text(place.title)
                        }
                    }
                    .quietButton()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .onboardingCard()
    }
}
