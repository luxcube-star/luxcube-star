import UIKit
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

    /// 리포트 「꾹 지우기」 줄 — 글이 안 바뀐 번과 끝난 까닭을 숫자로 남기고, 글자는 담지 않는다.
    func testBackspaceHoldDiagnostics_countsStallAndCause() {
        defer { BackspaceHoldDiagnostics.resetForTesting(recording: false) }
        BackspaceHoldDiagnostics.resetForTesting(recording: true)
        var clock: TimeInterval = 10
        var written = ""
        BackspaceHoldDiagnostics.uptime = { clock }
        BackspaceHoldDiagnostics.write = { written = $0 }
        BackspaceHoldDiagnostics.began()
        for before in ["가나", "가", nil, nil, nil] { BackspaceHoldDiagnostics.tick(before: before, word: false) }
        BackspaceHoldDiagnostics.emptyContextNotified()
        clock = 13
        BackspaceHoldDiagnostics.ended(.keyboardReset)
        XCTAssertTrue(written.contains("3.0초 글자 5 · 빠르게 0 · 앞 글 빔 3 · 그대로 2(잇달아 2, 끝 2) · 빈 알림 1 · 끝 키보드 정리"), written)
        XCTAssertFalse(written.contains("가"), "친 글자가 들어갔다")
    }

    /// 진짜 컨트롤러로 여러 문단을 꾹 눌러 끝까지 지운다 — 1단계(글자) · 2단계(낱말) 모두.
    /// iOS 의 `hasText` 는 「앞뒤로 읽히는 글이 모두 비었나」라 글 끝 문단 맨 앞에서 거짓이 된다(iOS 27.3 확인) —
    /// 그것을 「정말 빈 입력란」으로 보고 반복을 끄면 문단마다 멈춘다 (제보 2027-01-02 두 번째).
    func testHoldBackspace_controllerDeletesThroughParagraphs() {
        let settings = KeyboardSettings.shared
        let (enabled, delay) = (settings.wordDeleteEnabled, settings.wordDeleteDelay)
        defer { settings.wordDeleteEnabled = enabled; settings.wordDeleteDelay = delay }
        for wordDelete in [false, true] {
            settings.wordDeleteEnabled = wordDelete
            settings.wordDeleteDelay = 0.3
            let controller = ParagraphProxyController()
            controller.viewModel.delegate = controller
            controller.proxy.text = wordDelete ? "가나 다라 마바\n\n사아 자차\n카타 파하\n\n가나 다라" : "가나\n\n다라\n마"
            controller.proxy.onChange = { [unowned controller] in controller.textDidChange(nil) }
            controller.viewModel.beginBackspacePress()
            let end = Date().addingTimeInterval(4)
            while !controller.proxy.text.isEmpty, Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            controller.viewModel.endBackspacePress()
            XCTAssertEqual(controller.proxy.text, "", "문단 경계에서 멈췄다 (낱말 지우기 \(wordDelete))")
        }
    }

    /// 여러 글자를 한꺼번에 지우면 글을 되돌려 놓는 앱에서도 끝까지 지운다 — 실기기 기록(2027-01-02): 한 글자씩은 매번 지워지고
    /// 낱말 단계의 한꺼번에 지우기만 글이 그대로였다. 너무 잦은 것도 되돌리는 앱이면 느린 간격으로 물러선다.
    func testHoldBackspace_hostRejectingBursts_keepsDeleting() {
        let settings = KeyboardSettings.shared
        let (enabled, delay) = (settings.wordDeleteEnabled, settings.wordDeleteDelay)
        defer { settings.wordDeleteEnabled = enabled; settings.wordDeleteDelay = delay }
        settings.wordDeleteEnabled = true
        settings.wordDeleteDelay = 0.3
        for gap in [0.005, 0.04] {
            let controller = ParagraphProxyController()
            controller.viewModel.delegate = controller
            controller.proxy.text = "가나 다라 마바 사아 자차 카타 파하\n가나 다라"
            controller.proxy.minimumGap = gap
            controller.viewModel.beginBackspacePress()
            let end = Date().addingTimeInterval(5)
            while !controller.proxy.text.isEmpty, Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            controller.viewModel.endBackspacePress()
            XCTAssertEqual(controller.proxy.text, "", "글이 그대로인 채 멈췄다 (간격 \(gap))")
        }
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

/// 커서가 글 끝에 있고 지금 문단만 읽히는 입력란. `hasText` 는 iOS 처럼 읽히는 앞뒤 글로만 답한다.
private final class ParagraphProxy: NSObject, UITextDocumentProxy {
    var text = ""
    var onChange: () -> Void = {}
    var documentContextBeforeInput: String? {
        let line = text.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        return line.isEmpty ? nil : line
    }
    var documentContextAfterInput: String? { nil }
    var selectedText: String? { nil }
    var documentInputMode: UITextInputMode? { nil }
    let documentIdentifier = UUID()
    var hasText: Bool { documentContextBeforeInput != nil }
    func insertText(_ new: String) { text += new; onChange() }
    /// 이 간격보다 잦게 지우면 그 묶음을 통째로 되돌린다.
    var minimumGap: TimeInterval = 0
    private var lastDelete: TimeInterval = 0
    private var beforeBurst = ""
    func deleteBackward() {
        let now = ProcessInfo.processInfo.systemUptime
        defer { lastDelete = now }
        if now - lastDelete < minimumGap {
            text = beforeBurst
        } else {
            beforeBurst = text
            if !text.isEmpty { text.removeLast() }
        }
        onChange()
    }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
}

private final class ParagraphProxyController: KeyboardViewController {
    let proxy = ParagraphProxy()
    override var textDocumentProxy: UITextDocumentProxy { proxy }
}
