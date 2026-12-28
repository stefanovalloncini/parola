import Foundation
import Testing
@testable import Parola

private final class FakePath: DownloadPathMonitoring {
    let isExpensiveOrConstrained: Bool
    init(expensive: Bool) { isExpensiveOrConstrained = expensive }
}

@MainActor
private final class ModelStepRecorder {
    var advanced = false
    var declined = false
    var downloads: [String] = []
}

@Suite("Cellular download gate")
@MainActor
struct CellularDownloadGateTests {
    private let model = "openai_whisper-small"

    @Test("Wi-Fi downloads without asking")
    func unmeteredPathSkipsThePrompt() async {
        let gate = CellularDownloadGate(path: FakePath(expensive: false), isInstalled: { _ in false })
        #expect(await gate.allowsDownload(of: model, for: .model))
        #expect(gate.pending == nil)
    }

    @Test("an installed model never asks")
    func installedModelSkipsThePrompt() async {
        let gate = CellularDownloadGate(path: FakePath(expensive: true), isInstalled: { _ in true })
        #expect(await gate.allowsDownload(of: model, for: .model))
        #expect(gate.pending == nil)
    }

    @Test("an expensive path waits for the answer")
    func expensivePathAsks() async {
        let gate = CellularDownloadGate(path: FakePath(expensive: true), isInstalled: { _ in false })
        let declined = Task { await gate.allowsDownload(of: model, for: .model) }
        while gate.pending == nil { await Task.yield() }
        #expect(gate.pending?.modelName == model)
        gate.reply(.no)
        #expect(await declined.value == false)
        #expect(gate.pending == nil)

        let accepted = Task { await gate.allowsDownload(of: model, for: .model) }
        while gate.pending == nil { await Task.yield() }
        gate.reply(.now)
        #expect(await accepted.value)
    }

    @Test("a cancelled wait answers no and clears the prompt")
    func cancelledWaitClearsThePrompt() async {
        let gate = CellularDownloadGate(path: FakePath(expensive: true), isInstalled: { _ in false })
        let waiting = Task { await gate.allowsDownload(of: model, for: .model) }
        while gate.pending == nil { await Task.yield() }
        waiting.cancel()
        #expect(await waiting.value == false)
        #expect(gate.pending == nil)
    }

    @Test("after Download, the same model doesn't ask again, and another model still does")
    func agreedModelDoesNotAskTwice() async {
        let gate = CellularDownloadGate(path: FakePath(expensive: true), isInstalled: { _ in false })
        let first = Task { await gate.allowsDownload(of: model, for: .model) }
        while gate.pending == nil { await Task.yield() }
        gate.reply(.now)
        #expect(await first.value)
        #expect(await gate.allowsDownload(of: model, for: .model))
        #expect(gate.pending == nil)
        let other = Task { await gate.allowsDownload(of: "openai_whisper-base", for: .model) }
        while gate.pending == nil { await Task.yield() }
        #expect(gate.pending?.modelName == "openai_whisper-base")
        gate.reply(.no)
        #expect(await other.value == false)
    }

    @Test("on a limited connection the model page asks before it moves on, then downloads")
    func modelStepAsksBeforeAdvancing() async throws {
        let gate = CellularDownloadGate(path: FakePath(expensive: true), isInstalled: { _ in false })
        let recorder = ModelStepRecorder()
        let confirming = Task {
            await FirstModelDownload.confirm(
                model, gate: gate,
                advance: { recorder.advanced = true },
                download: { recorder.downloads.append($0) }
            )
        }
        while gate.pending == nil { await Task.yield() }
        #expect(recorder.advanced == false)
        gate.reply(.now)
        await confirming.value
        #expect(recorder.advanced)
        try await pollUntil { recorder.downloads == [model] }
    }

    @Test("Not Now on the model page moves on without a download, and says so")
    func modelStepDeclinedAdvancesWithoutDownload() async {
        let gate = CellularDownloadGate(path: FakePath(expensive: true), isInstalled: { _ in false })
        let recorder = ModelStepRecorder()
        let confirming = Task {
            await FirstModelDownload.confirm(
                model, gate: gate,
                advance: { recorder.advanced = true },
                decline: { recorder.declined = true },
                download: { recorder.downloads.append($0) }
            )
        }
        while gate.pending == nil { await Task.yield() }
        #expect(recorder.advanced == false)
        gate.reply(.no)
        await confirming.value
        #expect(recorder.advanced)
        #expect(recorder.declined)
        await Task.yield()
        #expect(recorder.downloads.isEmpty)
    }

    @Test("Wait for Wi-Fi puts the model in line, keeps whoever needs it from starting, and isn't asked again")
    func waitsForWiFi() async {
        let gate = CellularDownloadGate(path: FakePath(expensive: true), isInstalled: { _ in false })
        var line: [String] = []
        gate.fetchOnWiFi = { line.append($0) }
        gate.isInLine = { line.contains($0) }
        let asking = Task { await gate.allowsDownload(of: model, for: .savedRecording) }
        while gate.pending == nil { await Task.yield() }
        #expect(gate.pending?.purpose == .savedRecording)
        gate.reply(.onWiFi)
        #expect(await asking.value == false)
        #expect(line == [model])
        #expect(!gate.hasAgreed(to: model), "a yes to Wi-Fi is no yes to mobile data")

        #expect(await gate.allowsDownload(of: model, for: .savedRecording) == false)
        #expect(gate.pending == nil && line == [model])
    }

    @Test("a failure's first sentence is its title, unless it is long", arguments: [
        ("Couldn't transcribe Interview. It's in your library: open it and tap Transcribe.", "Couldn't transcribe Interview", "It's in your library: open it and tap Transcribe."),
        ("The disk is full.", "The disk is full", nil),
        ("Is the model gone? Download it again.", "Is the model gone?", "Download it again."),
    ] as [(String, String, String?)])
    func failureWords(message: String, title: String, advice: String?) {
        #expect(FailureWords(message).title == title)
        #expect(FailureWords(message).advice == advice)
        let long = String(repeating: "very ", count: 30) + "long."
        #expect(FailureWords(long).advice == long)
    }

    @Test("on Wi-Fi the model page moves on and downloads without asking")
    func modelStepOnWiFiNeverAsks() async throws {
        let gate = CellularDownloadGate(path: FakePath(expensive: false), isInstalled: { _ in false })
        let recorder = ModelStepRecorder()
        await FirstModelDownload.confirm(
            model, gate: gate,
            advance: { recorder.advanced = true },
            download: { recorder.downloads.append($0) }
        )
        #expect(gate.pending == nil)
        #expect(recorder.advanced)
        try await pollUntil { recorder.downloads == [model] }
    }
}
