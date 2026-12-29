import Foundation
import Testing
@testable import Parola

@MainActor
@Suite("The notice for a recording that ends with the app")
struct TakeWatchTests {
    private final class Notices {
        var log: [String] = []
    }

    private func state(_ stage: RecordingActivityPlan.Stage, paused: Bool = false, at now: Date) -> RecordingActivityEvent {
        .state(take: 1, RecordingActivityPlan.state(stage: stage, isPaused: paused, elapsed: 0, note: nil, now: now))
    }

    @Test("it is put off while the recording goes on, always well before it is due, and taken back by a pause and by the end")
    func putsOff() {
        let notices = Notices()
        let watch = TakeWatch(set: { notices.log.append("set \(Int($0))") }, withdraw: { notices.log.append("withdraw") })
        let start = Date(timeIntervalSinceReferenceDate: 0)
        watch.handle(state(.starting, at: start), now: start)
        #expect(notices.log.isEmpty)

        for second in stride(from: 0.0, through: 60, by: 2) { watch.handle(state(.recording, at: start), now: start + second) }
        #expect(notices.log == Array(repeating: "set 75", count: 4))
        #expect(TakeWatch.interval + 2 < TakeWatch.delay / 2)

        watch.handle(state(.recording, paused: true, at: start), now: start + 62)
        watch.handle(state(.recording, paused: true, at: start), now: start + 64)
        #expect(notices.log.suffix(1) == ["withdraw"] && notices.log.count == 5)

        watch.handle(state(.recording, at: start), now: start + 66)
        watch.handle(state(.saving, at: start), now: start + 68)
        let final = RecordingActivityPlan.final(outcome: .saved, elapsed: 68, now: start)
        watch.handle(.end(take: 1, final.state, immediately: final.immediately), now: start + 70)
        #expect(notices.log.suffix(2) == ["set 75", "withdraw"] && notices.log.count == 7)
    }
}
