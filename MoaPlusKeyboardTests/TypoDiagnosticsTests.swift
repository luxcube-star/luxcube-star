import XCTest

/// 개발자 리포트 「오타」 줄 (새모아 2026-12-24) — 지운 글 · 다시 친 글을 갈래별로 나누는지,
/// 버릇 맞추기를 꺼도 세는지, 친 글자가 줄 · 저장값에 안 들어가는지 본다.
final class TypoDiagnosticsTests: XCTestCase {
    private var written: [(line: String, state: Data?)] = []

    override func setUp() {
        super.setUp()
        TypoDiagnostics.resetForTesting(recording: true)
        written = []
        TypoDiagnostics.write = { [weak self] in self?.written.append((line: $0, state: $1)) }
    }

    override func tearDown() {
        TypoDiagnostics.resetForTesting(recording: false)
        super.tearDown()
    }

    private func kind(_ deleted: String, _ retyped: String) -> TypoDiagnostics.Kind? {
        TypoDiagnostics.classify(deleted: Array(deleted), retyped: Array(retyped))
    }

    // MARK: - 갈래 나누기

    func test_same_isNotCounted() {
        XCTAssertNil(kind("가", "가"))
        XCTAssertNil(kind("각종 ", "각종 "))
    }

    func test_vowel() {
        XCTAssertEqual(kind("기", "가"), .vowelShort(from: .ㅣ, to: .ㅏ))
        XCTAssertEqual(kind("긱종", "각종"), .vowelShort(from: .ㅣ, to: .ㅏ), "받침이 같으면 모음 갈래")
        XCTAssertEqual(kind("이", "와"), .vowelCompound(from: .ㅣ, to: .ㅘ))
        XCTAssertEqual(kind("개", "게"), .vowelCompound(from: .ㅐ, to: .ㅔ))
        XCTAssertEqual(kind("ㄱ", "가"), .vowelTap, "낱자음 → 받침 없는 글자 = 탭 ↔ 긋기")
        XCTAssertEqual(kind("가", "ㄱ"), .vowelTap)
        XCTAssertEqual(kind("ㄱ", "각"), .multiPart, "받침까지 다르면 낱자음 ↔ 글자가 아님")
    }

    func test_consonant_nearAndFar() {
        XCTAssertEqual(kind("가", "다"), .consonantNear, "ㄱ ↔ ㄷ 가로로 붙음")
        XCTAssertEqual(kind("가", "까"), .consonantNear, "쌍자음 줄 세로")
        XCTAssertEqual(kind("가", "아"), .consonantNear, "ㄱ ↔ ㅇ 대각선")
        XCTAssertEqual(kind("가", "바"), .consonantFar)
        XCTAssertEqual(kind("가", "카"), .consonantFar)
        XCTAssertTrue(TypoDiagnostics.areAdjacentKeys(.ㅁ, .ㅋ))
        XCTAssertTrue(TypoDiagnostics.areAdjacentKeys(.ㅎ, .ㅆ) == false, "두 줄 떨어짐")
        XCTAssertFalse(TypoDiagnostics.areAdjacentKeys(.ㄱ, .ㄱ))
    }

    func test_batchim() {
        XCTAssertEqual(kind("가", "각"), .batchimMissing, "지운 글에 받침이 없었다 = 빠뜨림")
        XCTAssertEqual(kind("각", "가"), .batchimAdded)
        XCTAssertEqual(kind("각", "간"), .batchimOther)
    }

    func test_other() {
        XCTAssertEqual(kind("오늘", "내일"), .multiChar, "다른 글자 둘")
        XCTAssertEqual(kind("기", "닥"), .multiPart, "한 글자 안 셋 다름")
        XCTAssertEqual(kind("가.", "가,"), .nonHangul)
    }

    func test_tooManyDeleted_countedInOther() {
        let t = GestureHabitTracker()
        t.onEpisodeEnded = { TypoDiagnostics.episodeEnded($0) }
        let long = String(repeating: "가", count: GestureHabitTracker.maxDeletedCharacters + 1)
        _ = t.tick(before: long, composerIdle: true)
        var text = long
        while !text.isEmpty {
            t.noteDeletion(before: text)
            text = String(text.dropLast())
            _ = t.tick(before: text, composerIdle: true)
        }
        _ = t.tick(before: "가", composerIdle: false)
        XCTAssertEqual(TypoDiagnostics.counts.tooManyDeleted, 1)
        XCTAssertEqual(TypoDiagnostics.counts.other, 1)
    }

    // MARK: - 줄 · 이어 세기

    func test_line_numbersAndJamoOnly() {
        TypoDiagnostics.now = { Date(timeIntervalSince1970: 1_798_070_400) }   // 2026-12-24 (UTC)
        for _ in 0..<20 { TypoDiagnostics.gestureNoted() }
        // 글자는 리포트 낱말(긋기 · 다름 …)에 안 나오는 것으로 고른다.
        TypoDiagnostics.episodeEnded(.compared(deleted: Array("고"), retyped: Array("구")))
        TypoDiagnostics.episodeEnded(.compared(deleted: Array("노"), retyped: Array("도")))   // ㄴ ↔ ㄷ 대각선
        TypoDiagnostics.episodeEnded(.compared(deleted: Array("고 "), retyped: Array("고 ")))   // 같음 — 안 셈
        let line = TypoDiagnostics.line()
        XCTAssertTrue(line.contains("긋기 20"), line)
        XCTAssertTrue(line.contains("100번당 10.0"), line)
        XCTAssertTrue(line.contains("모음 1(단모음 1"), line)
        XCTAssertTrue(line.contains("ㅗ→ㅜ 1"), line)
        XCTAssertTrue(line.contains("자음 1(옆 1 · 먼 0)"), line)
        XCTAssertTrue(line.contains("부터"), line)
        for word in ["고", "구", "노", "도"] {
            XCTAssertFalse(line.contains(word), "친 글자는 담지 않는다: \(line)")
            let state = String(decoding: written.last?.state ?? Data(), as: UTF8.self)
            XCTAssertFalse(state.contains(word), "저장값에도 글자 없음: \(state)")
        }
    }

    func test_continuesFromStoredCounts() throws {
        var stored = TypoDiagnostics.Counts()
        stored.since = Date(timeIntervalSince1970: 1_798_070_400)
        stored.gestures = 100
        stored.batchimMissing = 2
        let data = try JSONEncoder().encode(stored)
        TypoDiagnostics.resetForTesting(recording: true)
        TypoDiagnostics.load = { data }
        TypoDiagnostics.write = { [weak self] in self?.written.append((line: $0, state: $1)) }
        TypoDiagnostics.gestureNoted()
        XCTAssertEqual(TypoDiagnostics.counts.gestures, 101, "키보드를 새로 띄워도 이어 센다")
        XCTAssertEqual(TypoDiagnostics.counts.batchimMissing, 2)
        XCTAssertEqual(TypoDiagnostics.counts.since, stored.since, "첫 기록 날짜는 그대로")
        XCTAssertEqual(try JSONDecoder().decode(TypoDiagnostics.Counts.self, from: Data("{}".utf8)), TypoDiagnostics.Counts())
    }

    func test_notRecording_countsNothing() {
        TypoDiagnostics.resetForTesting(recording: false)
        TypoDiagnostics.write = { [weak self] in self?.written.append((line: $0, state: $1)) }
        TypoDiagnostics.gestureNoted()
        TypoDiagnostics.episodeEnded(.compared(deleted: Array("기"), retyped: Array("가")))
        TypoDiagnostics.flush(force: true)
        XCTAssertEqual(TypoDiagnostics.counts, TypoDiagnostics.Counts())
        XCTAssertTrue(written.isEmpty, "앱 미리보기 · 테스트는 App Group 값을 덮지 않는다")
    }
}

/// 뷰모델 경로 — 긋고 지우고 다시 그으면 세어지는지, 버릇 맞추기를 꺼도 세는지.
final class KeyboardViewModelTypoDiagnosticsTests: XCTestCase {
    private var savedAutoSpace = true
    private var savedHabitEnabled = true
    private var savedAbbreviation: ShortcutExpansionStore!

    override func setUp() {
        super.setUp()
        let s = KeyboardSettings.shared
        savedAutoSpace = s.autoSpaceOnPauseEnabled
        savedHabitEnabled = s.gestureHabitEnabled
        savedAbbreviation = s.shortcutExpansionStore
        s.autoSpaceOnPauseEnabled = false
        s.shortcutExpansionStore = ShortcutExpansionStore()
        TypoDiagnostics.resetForTesting(recording: true)
        TypoDiagnostics.write = { _, _ in }
    }

    override func tearDown() {
        TypoDiagnostics.resetForTesting(recording: false)
        let s = KeyboardSettings.shared
        s.autoSpaceOnPauseEnabled = savedAutoSpace
        s.gestureHabitEnabled = savedHabitEnabled
        s.shortcutExpansionStore = savedAbbreviation
        super.tearDown()
    }

    private func key(for consonant: Choseong) -> (row: Int, column: Int)? {
        let layout = KeyboardSettings.shared.layoutCustomization
        for row in 0..<4 {
            for column in 0..<8 {
                if case .consonant(let c)? = KeyboardMetrics.keyContent(at: row, column: column, mode: .korean, layout: layout),
                   c == consonant { return (row, column) }
            }
        }
        return nil
    }

    private func swipe(_ vm: KeyboardViewModel, key: (row: Int, column: Int), dx: CGFloat, dy: CGFloat) {
        let start = CGPoint(x: 150, y: 150)
        vm.gestureStarted(row: key.row, column: key.column, at: start)
        for i in 1...10 {
            let f = CGFloat(i) / 10
            vm.gestureMoved(row: key.row, column: key.column, to: CGPoint(x: start.x + dx * f, y: start.y + dy * f))
        }
        vm.gestureEnded(row: key.row, column: key.column)
    }

    /// 「기」 → 지움 → 「가 」.
    private func typeGiThenGa(habitEnabled: Bool) throws -> KeyboardViewModel {
        KeyboardSettings.shared.gestureHabitEnabled = habitEnabled
        let delegate = TypoTextDelegate()
        let vm = KeyboardViewModel(predictionEngine: PredictionEngine(), gestureHabitLearner: GestureHabitLearner())
        vm.delegate = delegate
        let giyeok = try XCTUnwrap(key(for: .ㄱ))
        swipe(vm, key: giyeok, dx: 42, dy: -42); vm.refreshPredictions()     // ↗ = ㅣ → 「기」
        XCTAssertEqual(delegate.text, "기")
        vm.deleteBackward(); vm.refreshPredictions()
        vm.deleteBackward(); vm.refreshPredictions()
        XCTAssertEqual(delegate.text, "")
        swipe(vm, key: giyeok, dx: 60, dy: 0); vm.refreshPredictions()       // → = ㅏ → 「가」
        XCTAssertEqual(delegate.text, "가")
        vm.inputSpace(); vm.refreshPredictions()
        return vm
    }

    func testDeleteAndRedraw_countsShortVowelTypo() throws {
        let vm = try typeGiThenGa(habitEnabled: true)
        let c = TypoDiagnostics.counts
        XCTAssertEqual(c.gestures, 2)
        XCTAssertEqual(c.vowelShort, 1)
        XCTAssertEqual(c.vowelPairs["ㅣ→ㅏ"], 1)
        XCTAssertEqual(vm.gestureHabitModel.observedCount, 1, "버릇 맞추기도 예전처럼 센다")
    }

    func testHabitTurnedOff_stillCountsTypo() throws {
        let vm = try typeGiThenGa(habitEnabled: false)
        XCTAssertEqual(TypoDiagnostics.counts.gestures, 2)
        XCTAssertEqual(TypoDiagnostics.counts.vowelShort, 1, "버릇 맞추기를 꺼도 오타는 센다")
        XCTAssertEqual(vm.gestureHabitModel.observedCount, 0, "맞춘 값은 그대로")
    }
}

private final class TypoTextDelegate: KeyboardViewModelDelegate {
    var text: String = ""
    func insertText(_ string: String) { text.append(string) }
    func deleteBackward() { if !text.isEmpty { text.removeLast() } }
    func updateComposingText(from previous: String, to current: String) {
        for _ in previous where !text.isEmpty { text.removeLast() }
        text.append(current)
    }
    func switchToNextKeyboard() {}
    func triggerHapticFeedback() {}
    func moveCursor(by offset: Int) {}
    func textBeforeCursor() -> String? { text }
    func textAfterCursor() -> String? { nil }
    func hostAllowsAutoCapitalization() -> Bool { true }
    func hostInputTraitsDebugInfo() -> String { "" }
}
