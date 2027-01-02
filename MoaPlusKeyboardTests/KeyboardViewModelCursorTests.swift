import XCTest

final class KeyboardViewModelCursorTests: XCTestCase {
    private var viewModel: KeyboardViewModel!
    private var delegate: MockKeyboardDelegate!

    override func setUp() {
        super.setUp()
        viewModel = KeyboardViewModel()
        delegate = MockKeyboardDelegate()
        viewModel.delegate = delegate
    }

    override func tearDown() {
        viewModel = nil
        delegate = nil
        super.tearDown()
    }

    func testMoveCursorByZero_isNoOp() {
        viewModel.moveCursor(by: 0)
        XCTAssertTrue(delegate.cursorMoves.isEmpty, "moveCursor(by: 0) must not call delegate")
    }

    func testMoveCursorForward_callsDelegate() {
        viewModel.moveCursor(by: 1)
        XCTAssertEqual(delegate.cursorMoves, [1])
    }

    func testMoveCursorBackward_callsDelegate() {
        viewModel.moveCursor(by: -3)
        XCTAssertEqual(delegate.cursorMoves, [-3])
    }

    func testMoveCursorWhileComposing_commitsAndMoves() {
        // Start composing "ㅂ"
        viewModel.gestureStarted(row: 1, column: 1, at: .zero)
        viewModel.gestureEnded(row: 1, column: 1)
        // Verify we have a composing character
        XCTAssertEqual(delegate.composingUpdates.last?.current, "ㅂ")

        delegate.cursorMoves = []
        viewModel.moveCursor(by: 1)

        // After moveCursor, composer should be cleared (no pending composing text)
        XCTAssertEqual(viewModel.composingText, "",
                       "Composer must be cleared after moveCursor")
        XCTAssertEqual(delegate.cursorMoves, [1],
                       "Delegate must receive the cursor move")
    }

    func testMoveCursorResetsAbbreviationBuffer() {
        // Feed some characters into the abbreviation engine buffer
        viewModel.inputSpace() // triggers processCharacter(" ")
        // Now move cursor — abbreviation buffer should reset (no crash, clean state)
        viewModel.moveCursor(by: -1)
        XCTAssertEqual(delegate.cursorMoves, [-1])
    }

    // MARK: - 줄 이동 (스페이스바 위아래 끌기)

    private func lineHost(_ text: String, caret: Int, perLine: Int = 0) -> ParagraphHost {
        let settings = KeyboardSettings.shared
        let original = settings.cursorLineCharacters
        addTeardownBlock { settings.cursorLineCharacters = original }
        settings.cursorLineCharacters = perLine
        let host = ParagraphHost(text, caret: caret)
        viewModel.delegate = host
        viewModel.lineMoveScheduler = { _, block in host.waiting.append(block) }
        return host
    }

    /// 앱이 그 문단 글만 줄 때도 다음 문단의 같은 칸으로 간다 (제보: 다음 문장 처음으로 감).
    func testMoveCursorLines_hostGivesOnlyOneParagraph() {
        let host = lineHost("가나다라\n마바사아\n자차카타", caret: 3)
        var moved = false
        viewModel.moveCursor(lines: 1, startsNewDrag: true) { moved = true }
        host.settle()
        XCTAssertEqual(host.caret, 8)
        XCTAssertTrue(moved)
        viewModel.moveCursor(lines: 1, startsNewDrag: false)
        host.settle()
        XCTAssertEqual(host.caret, 13)
        viewModel.moveCursor(lines: -2, startsNewDrag: true)
        host.settle()
        XCTAssertEqual(host.caret, 3)
    }

    /// 글을 읽던 중에 키를 누르면 커서가 원래 자리로 돌아온다. 어느 순간에 끊겨도 같다.
    func testMoveCursorLines_keyPressWhileReading_restoresCaret() {
        for steps in 0..<12 {
            let host = lineHost("가나\n다라마바\n사아", caret: 5)
            viewModel.moveCursor(lines: -2, startsNewDrag: true)
            for _ in 0..<steps where !host.waiting.isEmpty { host.waiting.removeFirst()() }
            let finished = host.waiting.isEmpty
            viewModel.keyPressFeedback()
            host.settle()
            if !finished { XCTAssertEqual(host.caret, 5, "\(steps)") }
        }
    }

    /// 글 끝에서 치다가 아래로 미끄러진 것은 움직인 것이 아니다 — 공백이 들어가야 한다.
    func testMoveCursorLines_downAtEnd_doesNotMove() {
        let host = lineHost("가나\n다라", caret: 5)
        viewModel.moveCursor(lines: 1, startsNewDrag: true) { XCTFail() }
        host.settle()
        XCTAssertEqual(host.caret, 5)
    }

    /// 긴 글에서 한 줄 옮길 때 커서가 목표 너머로 날아갔다 오지 않는다 (제보 2027-01-02 「훨씬 앞으로 감」).
    func testMoveCursorLines_longText_neverFliesPastTarget() {
        let sentence = String(repeating: "가", count: 28) + ". "
        let text = String(repeating: sentence, count: 30)
        for lines in [-3, -1, 1, 3] {
            let host = lineHost(text, caret: 455, perLine: 20)
            host.givesSentences = true
            viewModel.moveCursor(lines: lines, startsNewDrag: true)
            host.settle()
            XCTAssertEqual(Double(host.caret), Double(455 + lines * 20), accuracy: 5, "\(lines)")
            XCTAssertGreaterThanOrEqual(host.visited.min()!, min(455, host.caret) - 1, "\(lines)")
            XCTAssertLessThanOrEqual(host.visited.max()!, max(455, host.caret) + 1, "\(lines)")
        }
    }

    /// 접힌 짧은 문단 — 처음을 아니까 같은 칸으로, 문단을 넘어서도 바로 위 · 아래 줄로.
    func testMoveCursorLines_wrappedShortParagraphs() {
        let ga = String(repeating: "가", count: 25), na = String(repeating: "나", count: 25)
        let host = lineHost(ga + "\n" + na, caret: 29, perLine: 10)   // 둘째 문단 첫 줄 3칸째
        host.givesSentences = true
        viewModel.moveCursor(lines: -1, startsNewDrag: true)
        host.settle()
        XCTAssertEqual(host.caret, 23, "앞 문단 마지막 줄 3칸째")
        viewModel.moveCursor(lines: 2, startsNewDrag: false)
        host.settle()
        XCTAssertEqual(host.caret, 39, "둘째 문단 둘째 줄 3칸째")
    }

    /// 한 번 누른 채 위아래와 좌우를 섞는다 (사용자 결정 2027-01-02 21).
    func testMoveCursor_linesAndCharactersInOneDrag() {
        let host = lineHost("가나다라\n마바사아\n자차카타", caret: 2)
        viewModel.moveCursor(lines: 0, startsNewDrag: true)
        viewModel.moveCursor(lines: 1, startsNewDrag: false)
        viewModel.moveCursor(by: 1)          // 줄을 옮기는 중에 온 것도 잃지 않는다
        host.settle()
        XCTAssertEqual(host.caret, 8)
        viewModel.moveCursor(by: -2)
        viewModel.moveCursor(lines: 1, startsNewDrag: false)
        host.settle()
        XCTAssertEqual(host.caret, 11, "좌우로 옮긴 자리를 새 칸으로")
        viewModel.moveCursor(by: -5)
        viewModel.moveCursor(lines: -1, startsNewDrag: false)
        host.settle()
        XCTAssertEqual(host.caret, 1)
    }

    func testSpaceCursorTracker_freeDirectionsWithoutDrift() {
        var tracker = SpaceCursorTracker(at: .zero)
        func step(_ w: CGFloat, _ h: CGFloat) -> [Int] {
            let s = tracker.update(CGSize(width: w, height: h)); return [s.characters, s.lines]
        }
        // 위로 곧게 끌며 옆으로 조금 샌 것은 버린다.
        XCTAssertEqual(step(5, -20), [0, -1])
        XCTAssertEqual(step(10, -40), [0, -1])
        XCTAssertEqual(step(15, -60), [0, -1])
        // 이어서 오른쪽으로.
        XCTAssertEqual(step(27, -62), [1, 0])
        XCTAssertEqual(step(51, -63), [2, 0])
        // 걸음 경계에서 떨어도 오가지 않는다.
        XCTAssertEqual(step(49, -62), [0, 0])
        XCTAssertEqual(step(52, -63), [0, 0])
    }

    // MARK: - 꾹 눌러 단어 지우기

    /// 문단 맨 앞에서 앱이 앞 글을 비워 줘도 멈추지 않고 끝까지 지운다 (제보 2027-01-01).
    func testDeleteWord_continuesAcrossParagraphs() {
        let host = ParagraphHost("가나 다라\n\n마바 사아\n자차", caret: 15)
        viewModel.delegate = host
        for _ in 0..<12 { viewModel.deleteWord() }
        XCTAssertEqual(host.text, "")
    }

    func testVerticalDrag_axisAndThrottle() {
        typealias Drag = SpaceVerticalCursorDrag
        XCTAssertNil(Drag.axis(for: CGSize(width: 3, height: 15)))
        XCTAssertEqual(Drag.axis(for: CGSize(width: 9, height: 4)), .horizontal)
        XCTAssertEqual(Drag.axis(for: CGSize(width: 9, height: -21)), .vertical)
        let drag = Drag()
        var time: TimeInterval = 10
        var moves: [Int] = []
        var firsts: [Bool] = []
        drag.now = { time }
        drag.onMove = { moves.append($0); firsts.append($1) }
        drag.add(lines: -1)
        drag.add(lines: -1)   // 0.08초 안 — 미룬다
        XCTAssertEqual(moves, [-1])
        time += 0.1
        drag.add(lines: -1)
        XCTAssertEqual(moves, [-1, -2])
        XCTAssertEqual(firsts, [true, false])
        drag.reset()
    }

    // MARK: - External cursor move (user tapped elsewhere in the text field)

    /// When the user moves the caret by tapping directly in the host text
    /// field, iOS has *already* repositioned the caret. The composing glyph
    /// is on screen as plain text at its old position. We must only clear
    /// composer state — never touch the proxy (no delete/insert/cursor move),
    /// otherwise the next keystroke's commit path edits at the wrong place.
    func testExternalCursorMoveWhileComposing_clearsComposerWithoutTouchingProxy() {
        viewModel.inputConsonant(.ㅂ)
        XCTAssertEqual(viewModel.composingText, "ㅂ", "precondition: composing ㅂ")

        delegate.cursorMoves = []
        delegate.insertedTexts = []
        delegate.deleteCount = 0

        viewModel.handleExternalCursorMove()

        XCTAssertEqual(viewModel.composingText, "",
                       "composer must be cleared after external caret move")
        XCTAssertTrue(delegate.cursorMoves.isEmpty,
                      "must NOT move the proxy caret — iOS already moved it")
        XCTAssertEqual(delegate.deleteCount, 0,
                       "must NOT delete anything on an external caret move")
        XCTAssertTrue(delegate.insertedTexts.isEmpty,
                      "must NOT insert anything on an external caret move")
    }

    /// Reproduces the "안욥하세욥" data-corruption bug: composing glyph, then
    /// the user taps elsewhere, then types. The next input must start a fresh
    /// composition at the new caret — the old composing glyph must not be
    /// re-deleted or re-inserted via the commit path.
    func testInputAfterExternalCursorMove_doesNotReinsertOldComposingGlyph() {
        viewModel.inputConsonant(.ㅂ)
        XCTAssertEqual(viewModel.composingText, "ㅂ", "precondition: composing ㅂ")

        viewModel.handleExternalCursorMove() // user taps between other glyphs

        delegate.cursorMoves = []
        delegate.insertedTexts = []
        delegate.deleteCount = 0
        delegate.composingUpdates = []

        viewModel.inputConsonant(.ㅈ)

        XCTAssertEqual(delegate.deleteCount, 0,
                       "must not delete a glyph at the new caret (the old ㅂ bug)")
        XCTAssertEqual(delegate.insertedTexts, [],
                       "must not re-insert the old committed glyph at the new caret")
        XCTAssertEqual(delegate.composingUpdates.last?.current, "ㅈ",
                       "new composition is just ㅈ")
        XCTAssertEqual(delegate.composingUpdates.last?.previous, "",
                       "composition starts fresh, not from the stale ㅂ")
    }
}

private final class MockKeyboardDelegate: KeyboardViewModelDelegate {
    struct ComposingUpdate: Equatable {
        let previous: String
        let current: String
    }

    var insertedTexts: [String] = []
    var deleteCount = 0
    var composingUpdates: [ComposingUpdate] = []
    var switchKeyboardCount = 0
    var hapticCount = 0
    var cursorMoves: [Int] = []

    func insertText(_ text: String) { insertedTexts.append(text) }
    func deleteBackward() { deleteCount += 1 }
    func updateComposingText(from previous: String, to current: String) {
        composingUpdates.append(.init(previous: previous, current: current))
    }
    func switchToNextKeyboard() { switchKeyboardCount += 1 }
    func triggerHapticFeedback() { hapticCount += 1 }
    var before: String?
    func moveCursor(by offset: Int) { cursorMoves.append(offset) }
    func textBeforeCursor() -> String? { before }
}

/// 진짜 앱처럼 커서가 든 문단의 글만 준다.
private final class ParagraphHost: KeyboardViewModelDelegate {
    private var characters: [Character]
    private(set) var caret: Int
    var waiting: [() -> Void] = []
    /// iOS 입력란처럼 — 앞은 「앞 문장 + 지금 문장」, 뒤는 지금 문장까지만 (가상 아이폰 iOS 27.3 실측).
    var givesSentences = false
    private(set) var visited: [Int] = []
    var text: String { String(characters) }

    init(_ text: String, caret: Int) {
        characters = Array(text)
        self.caret = min(caret, characters.count)
    }

    func settle() { while !waiting.isEmpty { waiting.removeFirst()() } }

    func insertText(_ text: String) { characters.insert(contentsOf: Array(text), at: caret); caret += text.count }
    func deleteBackward() {
        guard caret > 0 else { return }
        caret -= 1
        characters.remove(at: caret)
    }
    func updateComposingText(from previous: String, to current: String) {
        for _ in previous { deleteBackward() }
        insertText(current)
    }
    func switchToNextKeyboard() {}
    func triggerHapticFeedback() {}
    func moveCursor(by offset: Int) { caret = max(0, min(characters.count, caret + offset)); visited.append(caret) }
    func textBeforeCursor() -> String? {
        let part = characters[..<caret]
        let start = part.lastIndex(of: "\n").map { $0 + 1 } ?? 0
        if start == caret { return nil }
        let text = String(part[start...])
        guard givesSentences else { return text }
        var starts: [String.Index] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { _, range, _, _ in starts.append(range.lowerBound) }
        return String(text[(starts.suffix(2).first ?? text.startIndex)...])
    }
    func textAfterCursor() -> String? {
        let part = characters[caret...]
        let end = part.firstIndex(of: "\n") ?? characters.count
        if end == caret { return nil }
        let text = String(part[..<end])
        guard givesSentences else { return text }
        var first = text.endIndex
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { _, range, _, stop in first = range.upperBound; stop = true }
        return String(text[..<first])
    }
}
