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

    // MARK: - 꾹 눌러 단어 지우기

    /// 문단 맨 앞에서 앱이 앞 글을 비워 줘도 멈추지 않고 끝까지 지운다 (제보 2027-01-01).
    func testDeleteWord_continuesAcrossParagraphs() {
        let host = ParagraphHost("가나 다라\n\n마바 사아\n자차", caret: 15)
        viewModel.delegate = host
        for _ in 0..<12 { viewModel.deleteWord() }
        XCTAssertEqual(host.text, "")
    }

    /// 지우다 문단 맨 앞에 닿으면 앱 알림 때 앞뒤 글이 비어 와 조합이 초기화된다 — 그래도 누르고 있으면 계속 지운다 (제보 2027-01-02).
    func testHoldBackspace_survivesComposerReset() {
        let host = ParagraphHost("가나 다라\n\n마바 사아\n자차", caret: 15)
        viewModel.delegate = host
        viewModel.beginBackspacePress()
        viewModel.resetComposer()
        let held = host.text.count
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        XCTAssertLessThan(host.text.count, held, "누르고 있는데 지우기가 멈췄다")
        viewModel.endBackspacePress()
        let released = host.text
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(host.text, released, "손을 뗐는데 계속 지운다")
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
    func moveCursor(by offset: Int) { cursorMoves.append(offset) }
}

/// 진짜 앱처럼 커서가 든 문단의 글만 준다.
private final class ParagraphHost: KeyboardViewModelDelegate {
    private var characters: [Character]
    private(set) var caret: Int
    var text: String { String(characters) }

    init(_ text: String, caret: Int) {
        characters = Array(text)
        self.caret = min(caret, characters.count)
    }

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
    func moveCursor(by offset: Int) { caret = max(0, min(characters.count, caret + offset)) }
    func textBeforeCursor() -> String? {
        let part = characters[..<caret]
        let start = part.lastIndex(of: "\n").map { $0 + 1 } ?? 0
        if start == caret { return nil }
        return String(part[start...])
    }
    func textAfterCursor() -> String? {
        let part = characters[caret...]
        let end = part.firstIndex(of: "\n") ?? characters.count
        if end == caret { return nil }
        return String(part[..<end])
    }
}
