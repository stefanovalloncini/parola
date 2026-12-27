import Foundation
import Observation
import ParolaCore

/// A few points on what a recording still running has said so far. They are shown and not kept.
@MainActor
@Observable
final class CatchUp {
    enum State: Equatable {
        case working
        case ready(String)
        case failed(String)
    }

    private(set) var state: State?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let makeModel: @Sendable (String) async throws -> any LanguageModel

    init(makeModel: @escaping @Sendable (String) async throws -> any LanguageModel = { try await LanguageModelFactory.makeOnDevice(instructions: $0) }) {
        self.makeModel = makeModel
    }

    @discardableResult
    func start(on segments: [TranscriptSegment]) -> Task<Void, Never> {
        work?.cancel()
        state = .working
        let task = Task { [makeModel] in
            let ended: State
            do {
                let points = try await CatchMeUp.summarise(segments, budget: .onDevice, makeModel: makeModel)
                ended = points.map(State.ready) ?? .failed(String(localized: "Nothing has been said yet."))
            } catch {
                ended = .failed(FailureText.cardMessage(for: error))
            }
            // Closed or asked again meanwhile, these points are no longer wanted.
            if !Task.isCancelled { state = ended }
        }
        work = task
        return task
    }

    func end() {
        work?.cancel()
        work = nil
        state = nil
    }
}
