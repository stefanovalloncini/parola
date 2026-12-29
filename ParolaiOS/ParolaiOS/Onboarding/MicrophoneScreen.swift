import SwiftUI
import AVFoundation

struct MicrophoneScreen: View {
    var isActive: Bool = true
    let onContinue: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var requesting = false
    @State private var isOff = MicrophoneAccess.isOff
    @State private var refusedAt: ContinuousClock.Instant?

    var body: some View {
        OnboardingScreen(primaryTitle: "onboarding.cta.continue", primaryAction: { Task { await next() } }) {
            OnboardingHeader(
                headline: "onboarding.mic.headline",
                lines: isOff ? ["Parola can't record without it. You can still transcribe files."] : ["onboarding.mic.body", "onboarding.mic.privacy"],
                isActive: isActive
            )
            if isOff {
                Button("Open Settings") { MicrophoneAccess.openSettings(comingBackTo: .microphone) }
                    .font(.headline)
                    .quietButton()
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .padding(.top, 20)
                    .transition(.opacity)
            }
            MicRippleView(isActive: isActive, isOff: isOff)
                .frame(maxWidth: .infinity)
                .frame(height: 240)
                .padding(.top, 20)
                .onboardingEntrance(order: 2, isActive: isActive)
        }
        .animation(.smooth, value: isOff)
        .onChange(of: isActive) { _, active in if active { isOff = MicrophoneAccess.isOff } }
        .onChange(of: scenePhase) { _, phase in if phase == .active, !requesting { isOff = MicrophoneAccess.isOff } }
    }

    /// Continue leads to the system prompt while access is undecided; a refusal stays on the page, which then says what it means.
    private func next() async {
        guard !requesting else { return }
        // A second tap on the way to the prompt would otherwise leave before the page has said it.
        if let refusedAt, refusedAt.duration(to: .now) < .milliseconds(500) { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return onContinue() }
        requesting = true
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        requesting = false
        if granted {
            try? await Task.sleep(for: .milliseconds(200))
            onContinue()
        } else {
            refusedAt = .now
            isOff = true
        }
    }
}

@MainActor
enum MicrophoneAccess {
    static var isOff: Bool {
        if OnboardingPreview.isOn(.microphoneOff) { return true }
        return [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio))
    }

    static func openSettings(comingBackTo step: OnboardingStep) {
        UserDefaults.standard.set(step.rawValue, forKey: OnboardingStep.resumeKey)
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}
