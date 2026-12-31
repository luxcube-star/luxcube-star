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

    func testLineMove_upAndDown_keepColumn() {
        // "가나다라\n마바|사아\n자차카"
        let up = KeyboardViewModel.lineMove(before: "가나다라\n마바", after: "사아\n자차카", lines: -1, column: nil)
        XCTAssertEqual(up?.offset, -5)   // 가나|다라
        let down = KeyboardViewModel.lineMove(before: "가나다라\n마바", after: "사아\n자차카", lines: 1, column: nil)
        XCTAssertEqual(down?.offset, 5)  // 자차|카
    }

    func testLineMove_shortLine_clampsButRemembersColumn() {
        let first = KeyboardViewModel.lineMove(before: "가나다라\n마\n바사아", after: "", lines: -1, column: nil)
        XCTAssertEqual(first?.offset, -4)   // 마|
        XCTAssertEqual(first?.column, 3)
        let second = KeyboardViewModel.lineMove(before: "가나다라\n마", after: "\n바사아", lines: -1, column: first?.column)
        XCTAssertEqual(second?.offset, -3)  // 가나다|라
    }

    func testLineMove_emptyLines_manyLines_andNoLine() {
        XCTAssertEqual(KeyboardViewModel.lineMove(before: "가나\n\n", after: "", lines: -1, column: nil)?.offset, -1)
        XCTAssertEqual(KeyboardViewModel.lineMove(before: "가나\n다라\n마", after: "", lines: -9, column: nil)?.offset, -6,
                       "줄이 모자라면 있는 데까지")
        XCTAssertEqual(KeyboardViewModel.lineMove(before: "", after: "가\n나\n다", lines: 2, column: nil)?.offset, 4)
        XCTAssertNil(KeyboardViewModel.lineMove(before: "가나다", after: "라\n마", lines: -1, column: nil))
        XCTAssertNil(KeyboardViewModel.lineMove(before: "가\n나", after: "", lines: 1, column: nil))
    }

    func testMoveCursorLines_movesDelegateAndCommits() {
        viewModel.inputConsonant(.ㅂ)
        delegate.before = "가나\nㅂ"
        XCTAssertTrue(viewModel.moveCursor(lines: -1, startsNewDrag: true))
        XCTAssertEqual(delegate.cursorMoves, [-3])
        XCTAssertEqual(viewModel.composingText, "")
        delegate.before = "가"
        XCTAssertFalse(viewModel.moveCursor(lines: -1, startsNewDrag: true))
        XCTAssertEqual(delegate.cursorMoves, [-3])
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
        drag.update(translationY: -21)
        drag.update(translationY: -45)   // 0.08초 안 — 미룬다
        XCTAssertEqual(moves, [-1])
        time += 0.1
        drag.update(translationY: -61)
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
