import XCTest

/// 알아차림 재기 (새모아 개선 방안 17번, 2026-11-29 사용자 「구현해」) — 끝낸 단어가 추천 칸에 몇 글자째에 처음 떴는지.
final class PredictionRecognitionTests: XCTestCase {

    func test_firstCharacter_whenWordAppearsAfterOneLetter() {
        let engine = PredictionEngine()
        engine.learnRepeated("감정평가", times: 2)
        engine.noteShown(engine.scoredSuggestions(prefix: "감", previous: nil), typedLength: 1, countAsShown: true)
        engine.noteShown(engine.scoredSuggestions(prefix: "감정", previous: nil), typedLength: 2, countAsShown: false)
        XCTAssertEqual(engine.recognitionOutcome(for: "감정평가"), .shown(atLength: 1), "처음 뜬 글자 수를 센다")
        engine.recordRecognition(.shown(atLength: 1))
        XCTAssertEqual(engine.model.stats.recognition.finishedWords, 1)
        XCTAssertEqual(engine.model.stats.recognition.atFirstCharacter, 1)
        XCTAssertNotNil(engine.model.stats.recognition.since)
    }

    func test_beforeTyping_whenNextWordAlreadyShown() {
        let engine = PredictionEngine()
        engine.learnRepeated("감사", times: 2)
        for _ in 0..<2 { engine.learn(word: "드립니다", previous: "감사") }
        engine.noteShown(engine.scoredSuggestions(prefix: "", previous: "감사"), typedLength: 0, countAsShown: true)
        XCTAssertEqual(engine.recognitionOutcome(for: "드립니다"), .shown(atLength: 0))
    }

    func test_neverShown_knownOnlyIfSuggestableBefore() {
        let engine = PredictionEngine()
        engine.learnRepeated("안녕", times: 2)
        engine.learnRepeated("한번", times: 1)
        XCTAssertEqual(engine.recognitionOutcome(for: "안녕"), .neverShown(known: true), "두 번 쓴 단어 = 알고 있었는데 못 띄움")
        XCTAssertEqual(engine.recognitionOutcome(for: "한번"), .neverShown(known: false))
        XCTAssertEqual(engine.recognitionOutcome(for: "처음"), .neverShown(known: false))
        engine.recordRecognition(.neverShown(known: true))
        engine.recordRecognition(.neverShown(known: false))
        XCTAssertEqual(engine.model.stats.recognition.neverShown, 2)
        XCTAssertEqual(engine.model.stats.recognition.neverShownKnown, 1)
    }

    func test_outcomeClearsTrace_soNextWordStartsFresh() {
        let engine = PredictionEngine()
        engine.noteShown([PredictionCandidate(text: "가나다", score: 0.5)], typedLength: 1, countAsShown: true)
        XCTAssertEqual(engine.recognitionOutcome(for: "가나다"), .shown(atLength: 1))
        XCTAssertEqual(engine.recognitionOutcome(for: "가나다"), .neverShown(known: false), "단어가 끝나면 기록을 지운다")
    }

    func test_backToEmptyPrefix_startsNewWord() {
        // 학습을 꺼서 단어 끝 판정이 안 와도, 치기 전 자리로 돌아오면 앞 단어 기록을 버린다.
        let engine = PredictionEngine()
        engine.noteShown([PredictionCandidate(text: "가나다", score: 0.5)], typedLength: 2, countAsShown: true)
        engine.noteShown([PredictionCandidate(text: "라마", score: 0.5)], typedLength: 0, countAsShown: true)
        XCTAssertEqual(engine.recognitionOutcome(for: "라마"), .shown(atLength: 0))
        engine.noteShown([PredictionCandidate(text: "가나다", score: 0.5)], typedLength: 2, countAsShown: true)
        engine.resetRecognitionTrace()
        XCTAssertEqual(engine.recognitionOutcome(for: "가나다"), .neverShown(known: false), "커서 이동 · 키보드 닫힘")
    }

    func test_phraseCountsItsFirstWord() {
        let engine = PredictionEngine()
        engine.noteShown([PredictionCandidate(text: "수고 많으셨습니다", score: 9)], typedLength: 1, countAsShown: true)
        XCTAssertEqual(engine.recognitionOutcome(for: "수고"), .shown(atLength: 1), "구절을 고르면 그 단어가 들어가므로 뜬 것으로 친다")
        XCTAssertEqual(engine.model.stats.recognition.shownByConfidence, [0, 0, 0], "구절은 확신 셈에 넣지 않는다")
    }

    func test_acceptedLengthWins() {
        let engine = PredictionEngine()
        engine.noteShown([PredictionCandidate(text: "가나다", score: 0.5)], typedLength: 1, countAsShown: true)
        XCTAssertEqual(engine.recognitionOutcome(for: "가나다", acceptedAtLength: 2), .shown(atLength: 2))
    }

    func test_buckets() {
        let engine = PredictionEngine()
        engine.recordRecognition(.shown(atLength: 0))
        engine.recordRecognition(.shown(atLength: 1))
        engine.recordRecognition(.shown(atLength: 2))
        engine.recordRecognition(.shown(atLength: 5))
        let r = engine.model.stats.recognition
        XCTAssertEqual([r.beforeTyping, r.atFirstCharacter, r.atSecondCharacter, r.later], [1, 1, 1, 1])
        XCTAssertEqual(r.finishedWords, 4)
        XCTAssertEqual(r.withinOneCharacterPercent ?? -1, 50, accuracy: 0.001)
    }

    func test_confidenceBucketBoundaries() {
        XCTAssertEqual(PredictionEngine.confidenceBucket(0.3), 0)
        XCTAssertEqual(PredictionEngine.confidenceBucket(0.29), 1)
        XCTAssertEqual(PredictionEngine.confidenceBucket(0.05), 1)
        XCTAssertEqual(PredictionEngine.confidenceBucket(0.049), 2)
    }

    func test_acceptedSlotAndConfidence() {
        let engine = PredictionEngine()
        let shown = [PredictionCandidate(text: "가나", score: 0.6),
                     PredictionCandidate(text: "가다", score: 0.01),
                     PredictionCandidate(text: "가 나다", score: 3)]
        engine.noteShown(shown, typedLength: 1, countAsShown: true)
        XCTAssertEqual(engine.model.stats.recognition.shownByConfidence, [1, 0, 1])
        engine.recordAccepted(word: "가다", typed: "가")
        engine.recordAccepted(word: "가 나다", typed: "가")
        XCTAssertEqual(engine.model.stats.recognition.acceptedSlots, [0, 1, 1, 0])
        XCTAssertEqual(engine.model.stats.recognition.acceptedByConfidence, [0, 0, 1], "구절은 확신 셈에서 뺀다")
    }

    func test_scoredSuggestions_matchSuggestions() {
        let engine = PredictionEngine()
        engine.learnRepeated("감정평가", times: 3)
        engine.learnRepeated("감사합니다", times: 2)
        XCTAssertEqual(engine.scoredSuggestions(prefix: "감", previous: nil).map(\.text),
                       engine.suggestions(prefix: "감", previous: nil))
    }

    func test_oldStatsJSON_decodes_andShortArraysPad() throws {
        let old = #"{"shown":3,"accepted":1}"#.data(using: .utf8)!
        let stats = try JSONDecoder().decode(PredictionStats.self, from: old)
        XCTAssertEqual(stats.shown, 3)
        XCTAssertEqual(stats.recognition, PredictionRecognitionStats())
        let short = #"{"recognition":{"finishedWords":2,"acceptedSlots":[1],"shownByConfidence":[1,2,3,4]}}"#.data(using: .utf8)!
        let padded = try JSONDecoder().decode(PredictionStats.self, from: short)
        XCTAssertEqual(padded.recognition.finishedWords, 2)
        XCTAssertEqual(padded.recognition.acceptedSlots, [1, 0, 0, 0])
        XCTAssertEqual(padded.recognition.shownByConfidence, [1, 2, 3])
        let model = PredictionModel()
        let roundTrip = try JSONDecoder().decode(PredictionModel.self, from: JSONEncoder().encode(model))
        XCTAssertEqual(roundTrip.stats.recognition, model.stats.recognition)
    }

    func test_diagnosticLine_numbersOnly() {
        let engine = PredictionEngine()
        XCTAssertEqual(engine.recognitionDiagnosticLine, "아직 센 단어 없음")
        engine.recordRecognition(.shown(atLength: 0))
        engine.recordRecognition(.neverShown(known: true))
        let line = engine.recognitionDiagnosticLine
        XCTAssertTrue(line.hasPrefix("끝낸 단어 2개("), line)
        XCTAssertTrue(line.contains("한 자 안에 50.0% / 치기 전 1 · 1글자째 0 · 2글자째 0 · 3글자 넘어 0 · 안 뜸 1(그중 배운 단어 1)"), line)
        XCTAssertTrue(line.contains("고른 칸 1~4 = 0·0·0·0"), line)
    }

    func test_resetClearsRecognition() {
        let engine = PredictionEngine()
        engine.recordRecognition(.shown(atLength: 1))
        engine.noteShown([PredictionCandidate(text: "가나", score: 0.5)], typedLength: 1, countAsShown: true)
        engine.reset()
        XCTAssertEqual(engine.model.stats.recognition, PredictionRecognitionStats())
        XCTAssertEqual(engine.recognitionOutcome(for: "가나"), .neverShown(known: false))
    }
}

private extension PredictionEngine {
    func learnRepeated(_ word: String, times: Int) {
        for _ in 0..<times { learn(word: word, previous: nil) }
    }
}

/// 아이폰 사전 섞기 (사용자 결정 2026-12-25) — 배운 말로 못 채운 추천 칸을 사전 완성어로 채우는 합치기 규칙과 측정.
final class PredictionDictionaryMixTests: XCTestCase {
    private func learned(_ texts: [String]) -> [PredictionCandidate] {
        texts.map { PredictionCandidate(text: $0, score: 0.5) }
    }

    func test_merge_learnedFirst_dictionaryFillsRemainingSlots() {
        let merged = PredictionEngine.mergingDictionaryCompletions(
            learned(["감정평가서", "감사 드립니다"]), dictionary: ["감자", "감기", "감독"], typed: "감")
        XCTAssertEqual(merged.map(\.text), ["감정평가서", "감사 드립니다", "감자", "감기"], "배운 말이 앞, 남는 칸만 사전")
        XCTAssertEqual(merged.map(\.isDictionary), [false, false, true, true])
    }

    func test_merge_removesOverlapTypedWordAndDuplicates() {
        let merged = PredictionEngine.mergingDictionaryCompletions(
            learned(["Thanks"]), dictionary: ["thanks", "th", "the", "The", "  ", "this is"], typed: "Th")
        XCTAssertEqual(merged.map(\.text), ["Thanks", "The"],
                       "배운 후보와 같은 말(대소문자 무시) · 입력 중 단어 · 사전 안 중복 · 빈 것 · 띄어쓰기 든 것은 뺀다")
    }

    func test_merge_respectsLimit_andFullLearnedKeepsDictionaryOut() {
        let full = PredictionEngine.mergingDictionaryCompletions(
            learned(["가나", "가다", "가라", "가마"]), dictionary: ["가방"], typed: "가")
        XCTAssertEqual(full.map(\.text), ["가나", "가다", "가라", "가마"])
        let limited = PredictionEngine.mergingDictionaryCompletions(
            [], dictionary: ["가방", "가게", "가족", "가을", "가요"], typed: "가", limit: 3)
        XCTAssertEqual(limited.map(\.text), ["가방", "가게", "가족"])
    }

    func test_merge_emptyTypedWord_noDictionary() {
        let merged = PredictionEngine.mergingDictionaryCompletions(
            learned(["드립니다"]), dictionary: ["감자"], typed: "")
        XCTAssertEqual(merged.map(\.text), ["드립니다"], "스페이스 뒤 다음 단어 추천에는 사전을 쓰지 않는다")
    }

    func test_merge_disabled_noDictionary() {
        let merged = PredictionEngine.mergingDictionaryCompletions(
            learned(["감정평가서"]), dictionary: ["감자"], typed: "감", enabled: false)
        XCTAssertEqual(merged.map(\.text), ["감정평가서"], "설정이 꺼지면 섞지 않는다")
    }

    func test_merge_capitalizesWhenTypedStartsUppercase() {
        let merged = PredictionEngine.mergingDictionaryCompletions([], dictionary: ["hello", "help"], typed: "He")
        XCTAssertEqual(merged.map(\.text), ["Hello", "Help"])
    }

    func test_stats_dictionaryShownAndAccepted_notInConfidence() {
        let engine = PredictionEngine()
        let candidates = PredictionEngine.mergingDictionaryCompletions(
            [PredictionCandidate(text: "감정평가서", score: 0.5)], dictionary: ["감자", "감기"], typed: "감")
        engine.noteShown(candidates, typedLength: 1, countAsShown: true)
        engine.noteShown(candidates, typedLength: 1, countAsShown: false)
        var r = engine.model.stats.recognition
        XCTAssertEqual(r.dictionaryShown, 2, "칸이 새로 나타날 때 사전 후보 하나마다 +1")
        XCTAssertEqual(r.shownByConfidence.reduce(0, +), 1, "사전 후보는 확신 칸에 넣지 않는다")
        engine.recordAccepted(word: "감자", typed: "감")
        r = engine.model.stats.recognition
        XCTAssertEqual(r.dictionaryAccepted, 1)
        XCTAssertEqual(r.acceptedByConfidence.reduce(0, +), 0)
        XCTAssertEqual(r.acceptedSlots, [0, 1, 0, 0])
    }

    func test_dictionaryCandidate_countsAsRecognized() {
        let engine = PredictionEngine()
        engine.noteShown(PredictionEngine.mergingDictionaryCompletions([], dictionary: ["감자"], typed: "감"),
                         typedLength: 1, countAsShown: true)
        XCTAssertEqual(engine.recognitionOutcome(for: "감자"), .shown(atLength: 1), "사전 후보도 칸에 뜬 것으로 친다")
    }

    func test_oldStatsWithoutDictionaryFields_decode_andDiagnosticLine() throws {
        let old = #"{"finishedWords":1,"beforeTyping":1}"#.data(using: .utf8)!
        let r = try JSONDecoder().decode(PredictionRecognitionStats.self, from: old)
        XCTAssertEqual(r.dictionaryShown, 0)
        XCTAssertEqual(r.dictionaryAccepted, 0)
        let engine = PredictionEngine()
        engine.recordRecognition(.shown(atLength: 1))
        engine.noteShown([PredictionCandidate(text: "감자", score: 0, isDictionary: true)], typedLength: 1, countAsShown: true)
        engine.recordAccepted(word: "감자", typed: "감")
        XCTAssertTrue(engine.recognitionDiagnosticLine.hasSuffix(" / 사전 보여 줌·고름 1·1"), engine.recognitionDiagnosticLine)
    }
}
