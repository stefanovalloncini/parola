import Foundation
import os
import Testing
@testable import ParolaCore
@testable import ParolaDictation

/// Takes into a field whose answers the test writes, one for each time it is looked at; the last one stays.
@Suite("Dictation into a password field")
struct DictationPasswordFieldTests {
    private actor QuietHotkey: HotkeyMonitor {
        func start(handler: @escaping @Sendable (HotkeyEvent) -> Void) async {}
        func stop() async {}
    }

    private final class Seen: Sendable {
        let field = OSAllocatedUnfairLock(initialState: (answers: [DictationFieldSecrecy](), looks: 0))
        let bound = OSAllocatedUnfairLock(initialState: [DictationFieldSecrecy]())
        let sent = OSAllocatedUnfairLock(initialState: [String]())
        let inserted = OSAllocatedUnfairLock(initialState: [String]())
        let reports = OSAllocatedUnfairLock(initialState: [DictationTakeReport]())

        init(_ answers: [DictationFieldSecrecy]) { field.withLock { $0.answers = answers } }

        func look() -> DictationFieldSecrecy {
            field.withLock { field in
                field.looks += 1
                return field.answers.count > 1 ? field.answers.removeFirst() : field.answers[0]
            }
        }
    }

    /// Logs what an engine does: once from a task that lives as long as the take, once as it finishes.
    private actor LoggingRecorder: DictationRecorder {
        private var live: Task<Void, Never>?
        private let stopped = AsyncStream<Void>.makeStream()

        func start() async throws {
            let ends = stopped.stream
            live = Task {
                for await _ in ends { break }
                ParolaLog.info(.streaming, "live part finished", [.count: .int(3), .audioSeconds: .seconds(2.5)])
            }
        }

        func stopCapture() async throws -> DictationTake {
            DictationTake(finalize: { await self.finish() })
        }

        func stopAndTranscribe() async throws -> String { await finish() }

        func partials() async -> AsyncStream<String> {
            AsyncStream { $0.yield("Hunter"); $0.finish() }
        }

        private func finish() async -> String {
            stopped.continuation.yield()
            await live?.value
            ParolaLog.info(.models, "transcribe finished", [.count: .int(4), .elapsed: .seconds(1), .engine: .safe(EngineID.whisperKit)])
            return " Hunter two "
        }
    }

    private struct Sending: TextPostProcessor {
        let seen: Seen
        func process(_ text: String) async -> String {
            seen.sent.withLock { $0.append(text) }
            return "cleaned"
        }
    }

    private struct Inserter: TextInserter {
        struct Blocked: LocalizedError { var errorDescription: String? { "blocked" } }
        let seen: Seen
        var isBlocked = false
        func insert(_ text: String) async throws {
            if isBlocked { throw Blocked() }
            seen.inserted.withLock { $0.append(text) }
        }
    }

    private func coordinator(_ seen: Seen, binds: Bool = true, readsTarget: Bool = true, isBlocked: Bool = false) -> DictationCoordinator {
        let inserter = Inserter(seen: seen, isBlocked: isBlocked)
        let bind: @Sendable (DictationTarget?) -> DictationTakeBinding = { target in
            let secrecy = target?.secrecy ?? .open
            seen.bound.withLock { $0.append(secrecy) }
            let processor: any TextPostProcessor = secrecy == .open ? Sending(seen: seen) : PassThroughPostProcessor()
            return DictationTakeBinding(postProcessor: processor, inserter: inserter)
        }
        return DictationCoordinator(
            hotkey: QuietHotkey(), recorder: LoggingRecorder(), inserter: inserter,
            configurationProvider: {
                DictationPipelineConfiguration(
                    postProcessor: Sending(seen: seen), readsTarget: readsTarget,
                    bind: binds ? bind : nil
                )
            },
            targetProvider: { _ in DictationTarget(processID: 7) },
            secrecyProvider: { seen.look() },
            onTakeFinished: { report in seen.reports.withLock { $0.append(report) } },
            features: .all
        )
    }

    private func take(_ coordinator: DictationCoordinator, held: Bool = false) async {
        await coordinator.handle(.press)
        if held { await coordinator.stopListeningWithoutInserting() } else { await coordinator.handle(.release) }
        await coordinator.drain()
        await coordinator.finishedProcessing()
    }

    @Test("the take goes in as heard, no processor gets it, and its report has no words", arguments: [true, false])
    func asHeard(binds: Bool) async throws {
        let seen = Seen([.secure])
        await take(coordinator(seen, binds: binds))
        #expect(seen.inserted.withLock { $0 } == ["Hunter two"])
        #expect(seen.sent.withLock { $0 }.isEmpty)
        let report = try #require(seen.reports.withLock { $0.first })
        #expect(report.rawText.isEmpty && report.finalText.isEmpty)
        #expect(report.target?.isSecure == true)
        #expect(DictationHistoryPolicy.record(for: report) == nil)
    }

    @Test("the field in focus as the take ends decides, whatever it was at the press")
    func theEndDecides() async {
        let left = Seen([.secure, .open])
        await take(coordinator(left))
        #expect(left.bound.withLock { $0 } == [.open])
        #expect(left.sent.withLock { $0 } == ["Hunter two"])

        let entered = Seen([.open, .secure])
        await take(coordinator(entered))
        #expect(entered.bound.withLock { $0 } == [.secure])
        #expect(entered.sent.withLock { $0 }.isEmpty)
    }

    @Test("a field that doesn't answer at the end keeps the words from an online service, even if it answers later")
    func noAnswerAtTheEnd() async throws {
        let seen = Seen([.open, .unknown, .open])
        await take(coordinator(seen))
        #expect(seen.bound.withLock { $0 } == [.unknown])
        #expect(seen.sent.withLock { $0 }.isEmpty)
        let report = try #require(seen.reports.withLock { $0.first })
        #expect(report.rawText == "Hunter two", "it isn't known to be a password, so History still has it")
    }

    @Test("it is looked at again before the words are sent, and a password field by then keeps them back but not out of History")
    func lookedAtBeforeSending() async throws {
        let seen = Seen([.open, .open, .secure])
        await take(coordinator(seen))
        #expect(seen.field.withLock { $0.looks } == 3)
        #expect(seen.bound.withLock { $0 } == [.open, .unknown])
        #expect(seen.sent.withLock { $0 }.isEmpty)
        #expect(try #require(seen.reports.withLock { $0.first }).rawText == "Hunter two")
    }

    @Test("a take the lock screen cut off goes by the field it began in")
    func heldTake() async throws {
        let seen = Seen([.secure, .open])
        await take(coordinator(seen), held: true)
        #expect(seen.bound.withLock { $0 } == [.secure])
        #expect(seen.inserted.withLock { $0 }.isEmpty)
        #expect(try #require(seen.reports.withLock { $0.first }).finalText.isEmpty)
    }

    @Test("the words don't show while they are spoken, in another field they do", arguments: [
        (DictationFieldSecrecy.secure, [String]()), (.open, ["Hunter"]),
    ])
    func wordsWhileSpeaking(field: DictationFieldSecrecy, shown: [String]) async {
        let coordinator = coordinator(Seen([field]))
        await coordinator.handle(.press)
        var words: [String] = []
        for await text in await coordinator.partials() { words.append(text) }
        #expect(words == shown)
        await coordinator.handle(.release)
    }

    @Test("a take for Parola's own notepad looks at no field")
    func ownNotepad() async {
        let seen = Seen([.secure])
        await take(coordinator(seen, readsTarget: false))
        #expect(seen.field.withLock { $0.looks } == 0)
        #expect(seen.sent.withLock { $0 } == ["Hunter two"])
    }

    @Test("a password that couldn't be typed isn't said to be on the clipboard")
    func blockedInsertion() async throws {
        let seen = Seen([.secure])
        await take(coordinator(seen, isBlocked: true))
        #expect(try #require(seen.reports.withLock { $0.first }).outcome == .notInserted(reason: "blocked"))
    }

    @Test("the log keeps what ran and leaves out how much was said", arguments: [
        ([DictationFieldSecrecy.secure], false), ([.open, .secure], false), ([.open], true),
    ])
    func logSaysLess(answers: [DictationFieldSecrecy], measures: Bool) async throws {
        let sink = CapturingDiagnosticsSink()
        await ParolaLog.withSink(sink) { await take(coordinator(Seen(answers))) }
        let live = try #require(sink.records.first { $0.message.rendered == "live part finished" })
        let finished = try #require(sink.records.first { $0.message.rendered == "transcribe finished" })
        #expect(finished.fields[.engine] != nil)
        for field in [LogField.count, .elapsed, .audioSeconds] {
            #expect(!measures || field == .audioSeconds || finished.fields[field] != nil)
            #expect(measures || finished.fields[field] == nil && live.fields[field] == nil)
        }
        #expect(!sink.records.contains { $0.formattedLine.lowercased().contains("hunter") })
    }
}
