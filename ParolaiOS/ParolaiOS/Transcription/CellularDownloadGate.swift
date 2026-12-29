import Foundation
import Network
import SwiftUI
import os
import ParolaCore

protocol DownloadPathMonitoring: AnyObject, Sendable {
    var isExpensiveOrConstrained: Bool { get async }
}

/// What the person says to a download over a connection that may cost them.
enum DownloadAnswer: Equatable, Sendable {
    case now
    /// It waits in line and starts by itself once there is Wi-Fi.
    case onWiFi
    case no
}

/// What somebody was doing when the model turned out to be missing, so the question can say what happens to it.
enum DownloadPurpose: Equatable, Sendable {
    /// They asked for the model itself.
    case model
    case savedRecording
    /// A recording that has its text, and would get another.
    case transcribingAgain
    case file
    case runningRecording
    case captions
}

/// Answers only once the first path update has arrived, so a cold launch never reads "no network cost" by default.
final class NetworkPathMonitor: DownloadPathMonitoring {
    private struct State {
        var costly: Bool?
        var waiting: [CheckedContinuation<Bool, Never>] = []
    }

    private let monitor = NWPathMonitor()
    private let state = OSAllocatedUnfairLock(initialState: State())

    init() {
        monitor.pathUpdateHandler = { [state] path in
            let costly = path.isExpensive || path.isConstrained
            let waiting = state.withLock { state -> [CheckedContinuation<Bool, Never>] in
                state.costly = costly
                defer { state.waiting = [] }
                return state.waiting
            }
            for continuation in waiting { continuation.resume(returning: costly) }
        }
        monitor.start(queue: DispatchQueue(label: "app.parola.download-path", qos: .utility))
    }

    deinit { monitor.cancel() }

    var isExpensiveOrConstrained: Bool {
        get async {
            await withCheckedContinuation { continuation in
                let known = state.withLock { state -> Bool? in
                    if state.costly == nil { state.waiting.append(continuation) }
                    return state.costly
                }
                if let known { continuation.resume(returning: known) }
            }
        }
    }
}

@MainActor
@Observable
final class CellularDownloadGate {
    struct Request: Identifiable, Equatable {
        let id = UUID()
        let modelName: String
        let label: String
        let bytes: Int64
        let purpose: DownloadPurpose
    }

    private(set) var pending: Request?
    @ObservationIgnored private let path: any DownloadPathMonitoring
    @ObservationIgnored private let isInstalled: (String) -> Bool
    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<DownloadAnswer, Never>] = [:]
    /// Models the person agreed to download, until that download ends: a take started meanwhile doesn't ask again.
    @ObservationIgnored private var agreed: Set<String> = []
    /// A model on its way already isn't asked about again: whoever needs it waits for it.
    @ObservationIgnored var isInLine: (String) -> Bool = { _ in false }
    /// Puts a model in line for Wi-Fi, for whoever can't wait for it.
    @ObservationIgnored var fetchOnWiFi: (String) -> Void = { _ in }

    init(
        path: any DownloadPathMonitoring = NetworkPathMonitor(),
        isInstalled: @escaping (String) -> Bool = { ModelStore.shared.isInstalled($0) }
    ) {
        self.path = path
        self.isInstalled = isInstalled
    }

    /// Whether a download of this model waits for the person's answer.
    func asksFirst(for modelName: String) async -> Bool {
        guard !isInstalled(modelName), !agreed.contains(modelName),
              let variant = ModelCatalog.variant(id: modelName), variant.sizeBytes > 0 else { return false }
        return await path.isExpensiveOrConstrained
    }

    /// Whether the model may come down now. With "Wait for Wi-Fi" it may not, and is put in line.
    func allowsDownload(of modelName: String, for purpose: DownloadPurpose) async -> Bool {
        await settledAnswer(of: modelName, for: purpose) == .now
    }

    /// The answer, with a model that waits for Wi-Fi put in line. The line has it only a moment later, so whoever waits with it goes by the answer.
    func settledAnswer(of modelName: String, for purpose: DownloadPurpose) async -> DownloadAnswer {
        let answer = await answer(of: modelName, for: purpose)
        if answer == .onWiFi, !isInLine(modelName) { fetchOnWiFi(modelName) }
        return answer
    }

    func answer(of modelName: String, for purpose: DownloadPurpose) async -> DownloadAnswer {
        guard let variant = ModelCatalog.variant(id: modelName), await asksFirst(for: modelName), !Task.isCancelled else { return .now }
        if isInLine(modelName) { return .onWiFi }
        if let pending, pending.modelName != modelName { return .no }
        if pending == nil {
            pending = Request(modelName: modelName, label: variant.displayName, bytes: variant.sizeBytes, purpose: purpose)
        }
        let ticket = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: .no)
                    clearPendingIfUnwaited()
                } else {
                    waiting[ticket] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in self.withdraw(ticket) }
        }
    }

    func reply(_ answer: DownloadAnswer) {
        if answer == .now, let pending { agree(to: pending.modelName) }
        pending = nil
        let continuations = waiting.values
        waiting = [:]
        for continuation in continuations { continuation.resume(returning: answer) }
    }

    func agree(to modelName: String) {
        agreed.insert(modelName)
    }

    func hasAgreed(to modelName: String) -> Bool {
        agreed.contains(modelName)
    }

    func forgetAnswer(for modelName: String) {
        agreed.remove(modelName)
    }

    private func withdraw(_ ticket: UUID) {
        waiting.removeValue(forKey: ticket)?.resume(returning: .no)
        clearPendingIfUnwaited()
    }

    private func clearPendingIfUnwaited() {
        if waiting.isEmpty { pending = nil }
    }
}
