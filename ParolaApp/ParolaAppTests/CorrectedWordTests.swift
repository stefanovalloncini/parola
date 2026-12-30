import Foundation
import ParolaCore
import ParolaDictation
import Testing
@testable import Parola
import ParolaTestSupport

/// A name corrected in a transcript joins the word list, and changes other text only where a person said so.
@MainActor
@Suite("A corrected word is kept")
struct CorrectedWordTests {
    private static let said = ["Priya Nayar takes the notes.", "Ask nayar, or Nayara, about it.", "Good."]

    private static let words: Set<String> = ["bill", "will", "rose", "perch\u{E9}", "the", "takes", "notes", "red", "gran", "fondo"]

    private func makeModel(_ texts: [String] = said, language: String = "en") -> AppModel {
        let model = AppModel(
            skipBootstrap: true, defaults: temporaryDefaults(), libraryURL: makeTempLibraryURL("corrected-word"),
            ruleListsStandIns: .init(spellingKnows: { word, _ in Self.words.contains(word.lowercased()) })
        )
        model.transcript = transcript(texts, language: language)
        model.phase = .ready
        model.ruleLists.wordRules = []
        return model
    }

    private func pair(_ rule: FindReplaceRule?) -> String {
        rule.map { "\($0.find) → \($0.replace)" } ?? "none"
    }

    /// Corrects the first line by hand and returns what is offered for it.
    private func offer(_ old: String, _ new: String) -> String {
        let model = makeModel([old, "Next."], language: "it")
        model.editSegment(id: 0, newText: new, openedOn: model.openTranscriptID)
        return model.ruleLists.wordOffer.map { "\($0.pair.heard) → \($0.pair.written)" } ?? "none"
    }

    /// Always writes `written` for `heard` in a transcript of these lines, and returns the lines.
    private func confirm(_ heard: String, _ written: String, in texts: [String]) -> [String] {
        let model = makeModel(texts)
        model.ruleLists.beginAlwaysWriting(heard, language: "en", in: model.openTranscriptID)
        model.ruleLists.wordDraft?.written = written
        model.ruleLists.confirmWordDraft()
        let now = self.texts(model)
        #expect(model.ruleLists.postProcess(transcript(texts)).segments.map(\.text) == now, "a new transcript is written the same way")
        #expect(model.ruleLists.postProcess(transcript(now)).segments.map(\.text) == now, "and running the list again changes nothing")
        return now
    }

    private func transcript(_ texts: [String], language: String = "en") -> Transcript {
        Transcript(
            segments: texts.enumerated().map { TranscriptSegment(id: $0.offset, start: Double($0.offset) * 4, end: Double($0.offset) * 4 + 3, text: $0.element) },
            language: language, modelName: "stub"
        )
    }

    private func texts(_ model: AppModel) -> [String] {
        model.transcript?.segments.map(\.text) ?? []
    }

    @Test("a word or a short name can join the list; a sentence and lines can't")
    func whatIsOffered() {
        #expect(RuleListsController.offersAlwaysWriting("Nayar"))
        #expect(RuleListsController.offersAlwaysWriting(" Priya Nayar. "))
        #expect(!RuleListsController.offersAlwaysWriting("Priya Nayar takes the notes"))
        #expect(!RuleListsController.offersAlwaysWriting("Nayar\nGood"))
        #expect(!RuleListsController.offersAlwaysWriting(" . "))
    }

    @Test("the picked word fills both sides, without the full stop, and adds nothing until it is changed")
    func draft() {
        let model = makeModel()
        model.ruleLists.beginAlwaysWriting("Nayar.", language: "en", in: model.openTranscriptID)
        #expect(model.ruleLists.wordDraft?.heard == "Nayar" && model.ruleLists.wordDraft?.written == "Nayar")
        model.ruleLists.confirmWordDraft()
        #expect(model.ruleLists.wordRules.isEmpty)
        #expect(texts(model) == Self.said)
    }

    @Test("confirmed, the pair is written in both, and the transcript changes whole words alone, as one step to undo")
    func confirm() throws {
        let model = makeModel()
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        model.ruleLists.beginAlwaysWriting("Nayar", language: "en", in: model.openTranscriptID)
        model.ruleLists.wordDraft?.written = "Nair"
        let draft = try #require(model.ruleLists.wordDraft)
        #expect(model.openTranscript(applying: try #require(model.ruleLists.rule(for: draft)))?.lines == 2)
        model.ruleLists.confirmWordDraft()

        let rule = try #require(model.ruleLists.wordRules.first)
        #expect(model.ruleLists.wordRules.count == 1)
        #expect(rule.find == "Nayar" && rule.replace == "Nair" && rule.wholeWord && rule.appliesTo == .both && rule.enabled)
        #expect(texts(model) == ["Priya Nair takes the notes.", "Ask Nair, or Nayara, about it.", "Good."])
        #expect(model.ruleLists.wordDraft == nil)
        undo.undo()
        #expect(texts(model) == Self.said)
        #expect(model.ruleLists.wordRules.count == 1, "the list is changed in Settings")
        undo.redo()
        #expect(texts(model)[0] == "Priya Nair takes the notes.")
    }

    @Test("with the switch off, or another transcript open by then, no text changes")
    func leavesOtherTextAlone() {
        let model = makeModel()
        model.ruleLists.beginAlwaysWriting("Nayar", language: "en", in: model.openTranscriptID)
        model.ruleLists.wordDraft?.written = "Nair"
        model.ruleLists.wordDraft?.changesTranscript = false
        model.ruleLists.confirmWordDraft()
        #expect(texts(model) == Self.said)

        let opened = OpenTranscriptID(entryID: "another", install: -1)
        model.ruleLists.beginAlwaysWriting("Nayar", language: "en", in: opened)
        model.ruleLists.wordDraft?.written = "Nair"
        model.ruleLists.confirmWordDraft()
        #expect(texts(model) == Self.said)
    }

    @Test("while the transcript is written anew only the list takes the pair; the new text comes in with it")
    func duringTranscribeAgain() throws {
        let model = makeModel()
        model.selectedEntryID = "open"
        model.transcript = transcript(Self.said)
        model.ruleLists.beginAlwaysWriting("Nayar", language: "en", in: model.openTranscriptID)
        model.ruleLists.wordDraft?.written = "Nair"
        model.retranscribeRequest = RetranscribeRequest(entryID: "open", modelName: "stub", language: nil)
        let draft = try #require(model.ruleLists.wordDraft)
        #expect(model.openTranscript(applying: try #require(model.ruleLists.rule(for: draft))) == nil)
        model.ruleLists.confirmWordDraft()
        #expect(texts(model) == Self.said)
        #expect(model.ruleLists.wordRules.map { pair($0) } == ["Nayar → Nair"])
    }

    @Test("a second correction of the same word changes its entry, and a rule with a pattern is left alone")
    func oneEntryPerWord() {
        let model = makeModel()
        model.ruleLists.wordRules = [
            FindReplaceRule(find: "nayar", replace: "Nayer", enabled: false, appliesTo: .dictation),
            FindReplaceRule(find: "Nair", replace: "x", regex: true),
        ]
        model.ruleLists.alwaysWrite(FindReplaceRule(find: "Nayar", replace: "Nair", wholeWord: true))
        #expect(model.ruleLists.wordRules.map(\.replace) == ["Nair", "x"])
        #expect(model.ruleLists.wordRules[0].enabled && model.ruleLists.wordRules[0].appliesTo == .both && model.ruleLists.wordRules[0].wholeWord)
        model.ruleLists.alwaysWrite(FindReplaceRule(find: "Nair", replace: "Anna", wholeWord: true))
        #expect(model.ruleLists.wordRules.map(\.replace) == ["Nair", "x", "Anna"])
    }

    @Test("a name that is also a word goes before the entry for that word and leaves it as it was")
    func nameBesideAWord() {
        let model = makeModel(["Pay the bill.", "Ask Bill."])
        model.ruleLists.wordRules = [FindReplaceRule(find: "bill", replace: "invoice", wholeWord: true)]
        model.ruleLists.beginAlwaysWriting("Bill", language: "en", in: model.openTranscriptID)
        model.ruleLists.wordDraft?.written = "Will"
        model.ruleLists.confirmWordDraft()
        #expect(model.ruleLists.wordRules.map { pair($0) } == ["Bill → Will", "bill → invoice"])
        #expect(texts(model) == ["Pay the bill.", "Ask Will."])
        #expect(model.ruleLists.postProcess(transcript(["Pay the bill.", "Ask Bill."])).segments.map(\.text) == ["Pay the invoice.", "Ask Will."])
    }

    @Test("a pair changes whole words alone, once, and keeps the name that is a word too to its capital")
    func whatChanges() {
        #expect(confirm("Rossi", "De Rossi", in: ["Rossi and De Rossi", "grande Rossi"]) == ["De Rossi and De Rossi", "grande De Rossi"])
        #expect(confirm("Johnson", "Johnson-Lee", in: ["Johnson-Lee said", "ask Johnson."]) == ["Johnson-Lee said", "ask Johnson-Lee."])
        #expect(confirm("Bill", "Will", in: ["Bill pays the bill."]) == ["Will pays the bill."])
        #expect(confirm("perche", "perch\u{E9}", in: ["Perche no?", "ecco perche, perch\u{E9}"]) == ["Perch\u{E9} no?", "ecco perch\u{E9}, perch\u{E9}"])
        #expect(confirm("dell'Nayar", "dell'Nair", in: ["quella dell'Nayar", "Nayar"]) == ["quella dell'Nair", "Nayar"])
    }

    @Test("the marks of a sentence go from a picked word, the ones of a name stay")
    func marks() {
        #expect(WordDraft.trimmed(" \u{201C}Nayar\u{201D}, ") == "Nayar")
        #expect(WordDraft.trimmed("(Nayar).") == "Nayar")
        for name in [".NET", "C#", "po'", "C++", "@parola", "Jean-Luc"] { #expect(WordDraft.trimmed(name) == name) }
    }

    @Test("the offer is for the word alone: no article, no possessive, and small when only a sentence's start gave it its capital")
    func offeredBare() {
        #expect(offer("la lista dell'Nayar qui", "la lista dell'Nair qui") == "Nayar → Nair")
        #expect(offer("la lista dell'Nayar qui", "la lista dell\u{2019}Nair qui") == "Nayar → Nair")
        #expect(offer("ask Nayar's team", "ask Nair's team") == "Nayar → Nair")
        #expect(offer("ask O'Brian now", "ask O'Brien now") == "O'Brian → O'Brien")
        #expect(offer("Perche no", "Perch\u{E9} no") == "perche → perch\u{E9}")
        #expect(offer("Nayar parla", "Nair parla") == "Nayar → Nair")
        #expect(offer("ask Rosi now", "ask Rose now") == "Rosi → Rose")
    }

    @Test("an everyday word isn't offered as a name: every other one in a later transcript would change with it")
    func everydayWord() {
        #expect(offer("ask rose now", "ask Rosi now") == "none")
        #expect(offer("ask Bill now", "ask Will now") == "Bill → Will")
    }

    @Test("a name corrected by hand is offered, and taking the offer opens it filled in")
    func offered() {
        let model = makeModel()
        model.editSegment(id: 0, newText: "Priya Nair takes the notes.", openedOn: model.openTranscriptID)
        #expect(model.ruleLists.wordOffer?.pair == LearnedPair(heard: "Nayar", written: "Nair"))
        #expect(model.ruleLists.wordRules.isEmpty, "nothing joins the list unasked")
        #expect(texts(model)[1] == Self.said[1])
        model.ruleLists.takeWordOffer()
        #expect(model.ruleLists.wordOffer == nil)
        #expect(model.ruleLists.wordDraft?.heard == "Nayar" && model.ruleLists.wordDraft?.written == "Nair")
    }

    @Test("a rewritten line, a word already in the list, a refused pair and the switch in Settings bring no offer")
    func notOffered() {
        let model = makeModel()
        func correct(_ text: String) {
            model.transcript = transcript(Self.said)
            model.ruleLists.wordOffer = nil
            model.editSegment(id: 0, newText: text, openedOn: model.openTranscriptID)
        }
        correct("Somebody else writes everything down.")
        #expect(model.ruleLists.wordOffer == nil)

        let right = "Priya Nair takes the notes."
        model.ruleLists.wordRules = [FindReplaceRule(find: "Nayar", replace: "Nayer")]
        correct(right)
        #expect(model.ruleLists.wordOffer == nil)

        model.ruleLists.wordRules = []
        model.settings.learnsFromFixes = false
        correct(right)
        #expect(model.ruleLists.wordOffer == nil)

        model.settings.learnsFromFixes = true
        model.ruleLists.wordRules = [FindReplaceRule(find: "Nayar", replace: "Nair", appliesTo: .dictation, source: .learned)]
        correct(right)
        #expect(model.ruleLists.wordOffer != nil, "learned while dictating, it doesn't help a transcript yet")
        model.ruleLists.wordRules = []
        correct(right)
        #expect(model.ruleLists.wordOffer != nil)
        model.ruleLists.refuseWordOffer()
        correct(right)
        #expect(model.ruleLists.wordOffer == nil)
    }

    @Test("a new transcript is written with the corrected word")
    func nextTranscript() {
        let model = makeModel()
        model.ruleLists.alwaysWrite(FindReplaceRule(find: "Nayar", replace: "Nair", wholeWord: true))
        #expect(model.ruleLists.postProcess(transcript(Self.said)).segments.map(\.text) == ["Priya Nair takes the notes.", "Ask Nair, or Nayara, about it.", "Good."])
    }

    @Test("a word of the translation can't be picked: the pair would be for words nobody heard")
    func notOnTheTranslation() {
        let model = makeModel()
        let context = TranscriptTextMenuContext(selectedText: "Nayar", link: nil, lookUp: nil)
        func offers(isTranslation: Bool) -> Bool {
            ParagraphMenu(
                segment: model.transcript?.segments.first, context: context, turnText: "", isOneVoice: true, host: .main(model), model: model,
                isTranslation: isTranslation
            ).groups.joined().contains { $0.id == "alwaysWrite" }
        }
        #expect(offers(isTranslation: false))
        #expect(!offers(isTranslation: true))
    }
}
