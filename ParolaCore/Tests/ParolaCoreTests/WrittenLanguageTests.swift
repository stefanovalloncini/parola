import Foundation
import os
import Testing
@testable import ParolaCore

@Suite("The language a title and a summary are written in")
struct WrittenLanguageTests {
    private func transcript(_ text: String, _ language: String, detected: Bool = false) -> Transcript {
        Transcript(
            segments: [TranscriptSegment(id: 0, start: 0, end: 60, text: text)], language: language, modelName: "test",
            languageDetection: detected ? .detected(language) : nil
        )
    }

    private static let japanese = "はい、皆さんこんにちは。今日は先週の温泉旅行のお話とお土産の紹介をしたいと思います。すごく楽しかったですね。"
    private static let simplified = "大家好，今天想和大家聊聊上周的温泉旅行，还有我们带回来的礼物。是的，这次真的很开心。"
    private static let traditional = "大家好，今天想和大家聊聊上週的溫泉旅行，還有我們帶回來的禮物。是的，這次真的很開心。"
    private static let korean = "안녕하세요 여러분, 오늘은 지난주에 다녀온 온천 여행 이야기와 사 온 선물을 소개해 드리려고 해요."

    @Test("Japanese, both ways of writing Chinese, and Korean are told apart")
    func eastAsian() {
        #expect(WrittenLanguage.of(transcript(Self.japanese, "ja")) == "ja")
        #expect(WrittenLanguage.of(transcript(Self.simplified, "zh")) == "zh-Hans")
        #expect(WrittenLanguage.of(transcript(Self.traditional, "zh")) == "zh-Hant")
        #expect(WrittenLanguage.of(transcript(Self.korean, "ko")) == "ko")
        // Heard as Chinese by an engine, but written in Japanese.
        #expect(WrittenLanguage.of(transcript(Self.japanese, "zh", detected: true)) == "ja")
    }

    @Test("a language somebody chose decides between Japanese and Chinese; one that was only detected doesn't")
    func chosenWins() {
        let headlines = "温泉旅行、土産紹介、唐辛子購入、離乳食準備、玩具紹介、来週予定、伊豆旅行計画、宿泊予算検討"
        #expect(WrittenLanguage.of(transcript(headlines, "ja")) == "ja")
        #expect(WrittenLanguage.of(transcript(headlines, "ja", detected: true))?.hasPrefix("zh") == true)
    }

    @Test("a translated run, and every language written with spaces, is told by its words as before", arguments: [
        ("Okay everyone, let us look at the numbers for this month and decide what we do next.", "ja", "en"),
        ("Allora, ragazzi, guardiamo insieme i numeri di questo mese e decidiamo cosa fare.", "it", "it"),
        ("Bueno, chicos, miremos juntos los números de este mes y decidamos qué hacer.", "es", "es"),
        ("Bon, regardons ensemble les chiffres de ce mois et décidons ce que nous allons faire.", "fr", "fr"),
        ("Also gut, schauen wir uns zusammen die Zahlen dieses Monats an und entscheiden dann.", "de", "de"),
    ])
    func asBefore(text: String, tag: String, expected: String) {
        let transcript = transcript(text, tag)
        #expect(WrittenLanguage.of(transcript) == expected)
        #expect(WrittenLanguage.of(transcript) == TextLanguageGuess.dominantLanguage(of: transcript.segments))
        let name = Locale(identifier: "en_US_POSIX").localizedString(forLanguageCode: expected) ?? ""
        #expect(WrittenLanguage.sentence("both", in: expected) == "Write both in \(name).")
    }

    @Test("an answer in another language is noticed", arguments: [
        ("這段對話圍繞溫泉旅行，大家討論了當地的牛肉及調味料，並分享了家庭互動的樂趣。", "ja"),
        ("本次录音讲述了一个温泉旅行经历以及介绍了一些当地的礼品。", "ja"), ("孕期輔美Q產品", "ja"), ("项目进度会议", "ja"),
        ("温泉旅行の思い出とお土産の紹介です。", "zh-Hans"), ("這次溫泉旅行讓全家人很開心，住的山裡小旅館有露天溫泉。", "zh-Hans"),
        ("本次温泉旅行让全家人感到很开心，住的山里小旅馆有露天温泉。", "zh-Hant"), ("温泉旅行の思い出とお土産の紹介です。", "ko"),
        ("The family talks about last week's trip to the hot springs and the presents they brought back.", "ja"),
        ("The team reviews the numbers for this month and decides what to do next about the budget.", "it"),
        ("Il gruppo guarda i numeri di questo mese e decide che cosa fare con il bilancio.", "de"),
    ])
    func otherLanguageIsNoticed(answer: String, asked: String) {
        #expect(WrittenLanguage.isOther(answer, than: asked))
    }

    @Test("an answer in the right language, or too short to tell, is taken", arguments: [
        ("温泉旅行とお土産", "ja"), ("温泉旅行", "ja"), ("離乳食準備", "ja"), ("玩具紹介", "ja"), ("営業会議記録", "ja"), ("唐辛子購入", "ja"),
        ("AirPods Proの紹介", "ja"), ("温泉旅行回忆", "zh-Hans"), ("溫泉旅行回憶", "zh-Hant"), ("温泉旅行", "zh-Hant"), ("온천 여행과 선물", "ko"),
        ("Weekly product sync", "it"), ("Brainstorming con Marco", "it"), ("Meeting", "de"), ("Sprint-Retro", "fr"), ("iPhone 17 Pro Max", "es"),
        ("Il gruppo guarda i numeri di questo mese e decide che cosa fare con il bilancio.", "it"),
        ("El equipo revisa los números de este mes y decide qué hacer con el presupuesto.", "es"),
        ("L'équipe regarde les chiffres de ce mois et décide quoi faire du budget.", "fr"),
        ("Das Team sieht sich die Zahlen dieses Monats an und entscheidet über das Budget.", "de"),
        ("The team reviews the numbers for this month and decides what to do next.", "en"), ("", "ja"),
    ])
    func rightLanguageIsTaken(answer: String, asked: String) {
        #expect(!WrittenLanguage.isOther(answer, than: asked))
    }

    @Test("a language the recognizer takes for its neighbour, or doesn't know, is never asked for twice", arguments: [
        ("Gruppen går gjennom tallene for denne måneden og bestemmer hva de skal gjøre med budsjettet.", "no"),
        ("Gruppa går gjennom tala for denne månaden og avgjer kva dei skal gjere med budsjettet.", "nn"),
        ("Samtale om ferien i Danmark og planer for sommeren.", "nb"), ("Samtale om ferien i Norge og planer for sommeren.", "da"),
        ("Grupa pregleda brojke za ovaj mesec i odlučuje šta da uradi sa budžetom.", "sr"),
        ("Skupina pregleda številke za ta mesec in se odloči, kaj storiti s proračunom.", "sl"),
        ("Kumpulan ini menyemak angka bulan ini dan memutuskan apa yang perlu dilakukan dengan bajet.", "ms"),
        ("Die groep kyk na die syfers vir hierdie maand en besluit wat om met die begroting te doen.", "af"),
        ("O grupo repasa os números deste mes e decide que facer co orzamento.", "gl"),
        ("Група праглядае лічбы за гэты месяц і вырашае, што рабіць з бюджэтам.", "be"),
        ("今次溫泉旅行大家都好開心，住嘅酒店喺山入面，仲有露天溫泉。", "yue"),
        ("O grupo analisa os números deste mês e decide o que fazer com o orçamento.", "pt"),
        ("El grup repassa els números d'aquest mes i decideix què fer amb el pressupost.", "ca"),
    ])
    func neighboursAreTaken(answer: String, asked: String) {
        #expect(!WrittenLanguage.isOther(answer, than: asked))
    }

    @Test("Portuguese for Spanish, and English for Norwegian or Catalan, are still noticed")
    func neighboursToldApart() {
        #expect(WrittenLanguage.isOther("O grupo analisa os números deste mês e decide o que fazer com o orçamento.", than: "es"))
        for code in ["no", "ca", "pt"] {
            #expect(WrittenLanguage.isOther("The team reviews the numbers for this month and decides what to do next.", than: code))
        }
    }

    /// Gives its replies in turn and keeps what it was told.
    private final class Model: LanguageModel {
        private let state: OSAllocatedUnfairLock<(replies: [String], asked: [String])>
        init(_ replies: [String]) { state = OSAllocatedUnfairLock(initialState: (replies, [])) }
        var asked: [String] { state.withLock { $0.asked } }
        func note(_ instructions: String) { state.withLock { $0.asked.append(instructions) } }
        func respond(history: [ChatTurn]) async throws -> String {
            state.withLock { state in
                state.asked.append(history.last?.text ?? "")
                return state.replies.count > 1 ? state.replies.removeFirst() : state.replies[0]
            }
        }
    }

    private static let chineseCard = "温泉旅行与礼物\n本次录音讲述了一个温泉旅行经历以及介绍了一些当地的礼品。"
    private static let japaneseCard = "温泉旅行とお土産\n先週の温泉旅行の思い出と、お土産の紹介について話しています。"

    private func card(_ replies: [String], prompts: CardMetadataPrompts = .init()) async throws -> (CardMetadata, [String]) {
        let model = Model(replies)
        let card = try await CardMetadataService.generate(for: transcript(Self.japanese, "ja"), prompts: prompts, features: .all) {
            model.note($0 ?? "")
            return model
        }
        return (card, model.asked)
    }

    @Test("a Chinese title for a Japanese recording is asked for again, and none is given when it stays Chinese")
    func titleIsAskedAgain() async throws {
        let (mended, asked) = try await card([Self.chineseCard, Self.japaneseCard])
        #expect(mended.title == "温泉旅行とお土産")
        #expect(asked.count == 4 && asked[0].contains("Write both in Japanese.") && asked[2].contains("no other language"))

        await #expect(throws: CardMetadataService.Failure.otherLanguage) { try await card([Self.chineseCard]) }
        #expect(try await card([Self.japaneseCard]).1.count == 2, "a right one is asked for once")
        #expect(try await card([Self.chineseCard], prompts: .init(title: "a title in Chinese")).0.title == "温泉旅行与礼物", "a prompt of one's own decides")
    }

    @Test("an English name for a meeting stays over an Italian sentence; an English card doesn't")
    func namesStay() async throws {
        let named = CardMetadata(title: "Sprint Review: Backlog Grooming and Roadmap Update", summary: "Il gruppo guarda i numeri del mese e decide che cosa rimandare a gennaio.")
        let english = CardMetadata(title: "Sprint Review", summary: "The team reviews the numbers for this month and decides what to postpone.")
        func ask(_ replies: [CardMetadata]) async throws -> CardMetadata {
            var left = replies
            return try await CardMetadataService.inLanguage("it", prompts: .init()) { _ in
                guard !left.isEmpty else { throw ReplyCutOff() }
                return left.removeFirst()
            }
        }
        #expect(try await ask([named, named]) == named)
        #expect(try await ask([named]) == named, "the second try failed")
        #expect(try await ask([named, english]) == named)
        await #expect(throws: CardMetadataService.Failure.otherLanguage) { try await ask([english, english]) }
        await #expect(throws: ReplyCutOff.self) { try await ask([english]) }
    }

    @Test("a spoken request may ask for another language, a part of a meeting may be in its own, and Slovenian isn't asked for in Croatian")
    func ownLanguageIsTaken() async throws {
        let italian = "Allora, ragazzi, guardiamo insieme i numeri di questo mese e decidiamo che cosa fare con il bilancio. "
        let english = "So let us look at the numbers for this month together and decide what to do with the budget. "
        let slovenian = "Dobro, poglejmo si številke za ta mesec in se odločimo, kaj bomo naredili s proračunom. "
        func calls(_ name: String, _ text: String, _ language: String, reply: String) async throws -> Int {
            let model = Model([reply]), prompt = try #require(Prompt.builtIns.first { $0.name == name })
            _ = try await PromptRunner.answer(prompt, on: transcript(text, language), budget: TokenBudget(tokens: 8_000), features: .all) { _ in model }
            return model.asked.count
        }
        #expect(try await calls("Assistant", italian + "Scrivi una mail in inglese.", "it", reply: english) == 1)
        #expect(try await calls("Bullet points", slovenian, "sl", reply: english) == 1)
        #expect(try await calls("Bullet points", italian, "it", reply: english) == 2)

        let meeting = Transcript(segments: (0..<90).map { index in
            TranscriptSegment(id: index, start: Double(index) * 10, end: Double(index) * 10 + 9, text: index < 60 ? italian : english)
        }, language: "it", modelName: "test")
        let echo = Echo(), prompt = try #require(Prompt.builtIns.first { $0.name == "Extract questions" })
        let answer = try await PromptRunner.answer(prompt, on: meeting, budget: TokenBudget(tokens: 700), features: .all) { _ in echo }
        #expect(answer.text.contains("the budget") && answer.text.contains("il bilancio"))
        #expect(echo.count <= answer.text.components(separatedBy: "\n\n").count + 1, "only the part with both in it may be asked about twice")
    }

    /// Answers with the end of what it was asked about, and only `most` times.
    private final class Echo: LanguageModel {
        private let calls = OSAllocatedUnfairLock(initialState: 0)
        private let most: Int
        private let reply: String?
        init(_ reply: String? = nil, most: Int = .max) {
            self.reply = reply
            self.most = most
        }
        var count: Int { calls.withLock { $0 } }
        func respond(history: [ChatTurn]) async throws -> String {
            let call = calls.withLock { calls in
                calls += 1
                return calls
            }
            guard call <= most else { throw CloudLLMError.disabledByPolicy }
            return reply ?? String((history.last?.text ?? "").suffix(200))
        }
    }

    @Test("chapters in another language stay when the second try fails")
    func chaptersStay() async throws {
        let long = transcript(String(repeating: Self.japanese, count: 3), "ja"), model = Echo("00:00 温泉旅行回忆\n00:30 我们带回来的礼物", most: 1)
        #expect(try await SmartChapters.generate(for: long, model: model, budget: TokenBudget(tokens: 8_000)).first?.title == "温泉旅行回忆")
        #expect(model.count == 2)
    }

    @Test("tasks are asked for in the transcript's language, and an answer in English is asked for again")
    func tasksAreAskedAgain() async throws {
        let prompt = try #require(Prompt.builtIns.first { $0.name == "Action items" })
        func run(_ prompt: Prompt, _ replies: [String]) async throws -> (String, [String]) {
            let model = Model(replies)
            let answer = try await PromptRunner.answer(prompt, on: transcript(Self.japanese, "ja"), budget: TokenBudget(tokens: 8_000), features: .all) {
                model.note($0)
                return model
            }
            return (answer.text, model.asked)
        }
        let english = "- Anna should send the information about the travel plans to the group by Thursday."
        let (text, asked) = try await run(prompt, [english, "- 伊豆の宿を調べる"])
        #expect(text == "- 伊豆の宿を調べる")
        #expect(asked.count == 3 && asked[0].contains("Write every item in Japanese.") && asked[2].contains("no other language"))
        #expect(try await run(prompt, [english]).0 == english, "an answer is never thrown away")

        let toEnglish = try #require(Prompt.builtIns.first { $0.name == "Translate to English" })
        #expect(try await run(toEnglish, [english]).1.count == 2, "a translation is taken as it comes")
        #expect(try await run(Prompt(name: "Mine", instructions: "Say it in English."), [english]).1.count == 2, "and so is somebody's own prompt")
    }

    @Test("a summary in the wrong language is asked for again; the first stays when the second is no better")
    func summaryIsAskedAgain() async throws {
        let wrong = "SUMMARY:\n本次温泉旅行让全家人感到很开心，住的山里小旅馆有露天温泉和当地美食。\n\nCHAPTERS:\n00:00 温泉旅行回忆"
        let right = "SUMMARY:\n家族で行った温泉旅行の思い出と、お土産の紹介です。\n\nCHAPTERS:\n00:00 温泉旅行の思い出"
        let long = transcript(String(repeating: Self.japanese, count: 3), "ja")
        func summary(_ replies: [String], options: SummaryOptions = .default) async throws -> (Summary, Int) {
            let model = Model(replies)
            let summary = try await SummaryService(budget: TokenBudget(tokens: 8_000), features: .all) { _ in model }.summarise(long, options: options)
            return (summary, model.asked.count)
        }
        let mended = try await summary([wrong, right])
        #expect(mended.0.text.contains("思い出") && mended.0.chapters.first?.title == "温泉旅行の思い出" && mended.1 == 2)
        #expect(try await summary([wrong]).0.text.contains("让全家人"))
        #expect(try await summary([right]).1 == 1)
        #expect(try await summary([wrong], options: SummaryOptions(customPrompt: "Write it in Chinese.")).1 == 1)
    }
}
