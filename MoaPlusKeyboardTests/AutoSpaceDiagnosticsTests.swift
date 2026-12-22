import XCTest

/// 개발자 리포트 「저절로 띄기」 줄 (새모아 2026-12-23, 사용자 결정 112) — 예약 · 띄움 · 취소 · 안 한 까닭을
/// 실제 가드 그대로 나눠 세는지, 친 글자가 줄에 안 들어가는지 본다.
final class AutoSpaceDiagnosticsTests: XCTestCase {
    private var viewModel: KeyboardViewModel!
    private var delegate: AutoSpaceTextDelegate!
    private var written: [String] = []
    private var savedAutoSpaceEnabled: Bool!
    private var savedStore: ShortcutExpansionStore!
    private var savedPeriodEnabled: Bool!

    override func setUp() {
        super.setUp()
        let settings = KeyboardSettings.shared
        savedAutoSpaceEnabled = settings.autoSpaceOnPauseEnabled
        savedStore = settings.shortcutExpansionStore
        savedPeriodEnabled = settings.periodOnDoubleSpaceEnabled
        settings.autoSpaceOnPauseEnabled = true
        settings.shortcutExpansionStore = ShortcutExpansionStore()
        settings.periodOnDoubleSpaceEnabled = false

        AutoSpaceDiagnostics.resetForTesting(recording: true)
        written = []
        AutoSpaceDiagnostics.write = { [weak self] in self?.written.append($0) }

        delegate = AutoSpaceTextDelegate()
        viewModel = KeyboardViewModel()
        viewModel.delegate = delegate
    }

    override func tearDown() {
        viewModel?.cancelAutoSpace()
        AutoSpaceDiagnostics.resetForTesting(recording: false)
        let settings = KeyboardSettings.shared
        settings.autoSpaceOnPauseEnabled = savedAutoSpaceEnabled
        settings.shortcutExpansionStore = savedStore
        settings.periodOnDoubleSpaceEnabled = savedPeriodEnabled
        KeyboardViewModel.autoSpaceDelay = 1.0
        viewModel = nil
        delegate = nil
        super.tearDown()
    }

    private var counts: AutoSpaceDiagnostics.Counts { AutoSpaceDiagnostics.counts }

    private func skipped(_ reason: AutoSpaceDiagnostics.Reason, _ stage: AutoSpaceDiagnostics.Stage) -> Int {
        switch stage {
        case .schedule: return counts.skippedAtSchedule[reason.rawValue]
        case .fire: return counts.skippedAtFire[reason.rawValue]
        }
    }

    /// 키보드처럼 키를 누르는 순간(햅틱 자리)을 거쳐 친다.
    private func typeGa() {
        viewModel.keyPressFeedback()
        viewModel.inputConsonant(.ㄱ)
        viewModel.keyPressFeedback()
        viewModel.inputVowel(.ㅏ)
    }

    func test_typing_countsScheduledAndKeyCancel() {
        typeGa()
        XCTAssertEqual(counts.scheduled, 2, "글자 키마다 예약한다")
        XCTAssertEqual(counts.cancelledByKey, 1, "다음 키를 누르는 순간 앞 예약을 취소한다")
        XCTAssertEqual(counts.rescheduled, 0, "키 누름이 먼저 취소했으므로 다시 예약으로 세지 않는다")
        XCTAssertEqual(counts.attempts, 2)
    }

    func test_inputWithoutKeyPress_countsRescheduled() {
        viewModel.inputConsonant(.ㄱ)
        viewModel.inputVowel(.ㅏ)
        XCTAssertEqual(counts.rescheduled, 1)
        XCTAssertEqual(counts.cancelledByKey, 0)
    }

    func test_endSession_countsOtherCancel_onlyWhenWaiting() {
        typeGa()
        viewModel.endAutoSpaceSession()
        XCTAssertEqual(counts.cancelledOther, 1, "키보드가 내려가면 기다리던 것을 그 밖에 취소로 센다")
        viewModel.endAutoSpaceSession()
        XCTAssertEqual(counts.cancelledOther, 1, "기다리던 것이 없으면 세지 않는다")
    }

    func test_insert_countsInserted_andForcesWrite() {
        typeGa()
        XCTAssertTrue(viewModel.insertAutoSpaceIfAppropriate())
        XCTAssertEqual(counts.inserted, 1)
        XCTAssertFalse(written.isEmpty, "띄웠으면 바로 쓴다")
    }

    func test_timerFires_countsInserted() {
        KeyboardViewModel.autoSpaceDelay = 0.05
        typeGa()
        let done = expectation(description: "main queue")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(delegate.text, "가 ")
        XCTAssertEqual(counts.inserted, 1)
    }

    // MARK: - 안 한 까닭 (가드 차례 그대로)

    func test_settingOff_skippedAtSchedule() {
        KeyboardSettings.shared.autoSpaceOnPauseEnabled = false
        typeGa()
        XCTAssertEqual(skipped(.settingOff, .schedule), 2)
        XCTAssertEqual(counts.scheduled, 0)
        XCTAssertEqual(counts.attempts, 2)
    }

    func test_englishMode_skippedAtSchedule_asNotKorean() {
        viewModel.keyboardMode = .english
        viewModel.inputConsonant(.ㄱ)
        XCTAssertEqual(skipped(.notKorean, .schedule), 1)
    }

    func test_afterBackspace_skippedAsPaused() {
        typeGa()
        viewModel.deleteBackward()
        viewModel.inputConsonant(.ㄱ)
        viewModel.inputVowel(.ㅏ)
        XCTAssertEqual(skipped(.pausedByBackspace, .schedule), 2)
        XCTAssertFalse(viewModel.insertAutoSpaceIfAppropriate())
        XCTAssertEqual(skipped(.pausedByBackspace, .fire), 1)
    }

    func test_blockedField_skippedAtFire() {
        delegate.allowsLearning = false
        typeGa()
        XCTAssertEqual(counts.scheduled, 2, "입력란 막음은 띄울 때 본다")
        XCTAssertFalse(viewModel.insertAutoSpaceIfAppropriate())
        XCTAssertEqual(skipped(.hostBlocked, .fire), 1)
    }

    func test_textAfterCursor_skippedAtFire() {
        delegate.after = "뒤"
        typeGa()
        XCTAssertFalse(viewModel.insertAutoSpaceIfAppropriate())
        XCTAssertEqual(skipped(.textAfterCursor, .fire), 1)
    }

    func test_lastNotHangul_skippedAtFire() {
        delegate.text = "abc"
        XCTAssertFalse(viewModel.insertAutoSpaceIfAppropriate())
        XCTAssertEqual(skipped(.lastNotHangul, .fire), 1)
    }

    func test_dotComposing_skippedAtFire() {
        viewModel.inputConsonant(.ㅇ)
        viewModel.inputVowel(.ㆍ)
        XCTAssertFalse(viewModel.insertAutoSpaceIfAppropriate())
        XCTAssertEqual(skipped(.dotComposing, .fire), 1)
    }

    func test_previewMode_skippedAtFire() {
        typeGa()
        viewModel.previewMode = true
        XCTAssertFalse(viewModel.insertAutoSpaceIfAppropriate())
        XCTAssertEqual(skipped(.preview, .fire), 1)
    }

    // MARK: - 쓰기

    func test_line_hasNumbersOnly_noTypedText() {
        typeGa()
        viewModel.insertAutoSpaceIfAppropriate()
        AutoSpaceDiagnostics.flush(force: true)
        let line = AutoSpaceDiagnostics.line()
        XCTAssertTrue(line.contains("띄움 1"), line)
        XCTAssertTrue(line.contains("백스페이스 뒤 멈춤 0"), line)
        XCTAssertFalse(line.contains("가 ") || line.hasSuffix("가"), "친 글자는 담지 않는다: \(line)")
    }

    func test_notRecording_countsNothing() {
        AutoSpaceDiagnostics.resetForTesting(recording: false)
        AutoSpaceDiagnostics.write = { [weak self] in self?.written.append($0) }
        typeGa()
        viewModel.insertAutoSpaceIfAppropriate()
        AutoSpaceDiagnostics.flush(force: true)
        XCTAssertEqual(AutoSpaceDiagnostics.counts, AutoSpaceDiagnostics.Counts())
        XCTAssertTrue(written.isEmpty, "앱 미리보기 · 테스트는 App Group 값을 덮지 않는다")
    }
}

private final class AutoSpaceTextDelegate: KeyboardViewModelDelegate {
    var text: String = ""
    var after: String?
    var allowsLearning = true

    func insertText(_ string: String) { text.append(string) }

    func deleteBackward() {
        if !text.isEmpty { text.removeLast() }
    }

    func updateComposingText(from previous: String, to current: String) {
        for _ in previous where !text.isEmpty { text.removeLast() }
        text.append(current)
    }

    func switchToNextKeyboard() {}
    func triggerHapticFeedback() {}
    func moveCursor(by offset: Int) {}
    func textBeforeCursor() -> String? { text }
    func textAfterCursor() -> String? { after }
    func hostAllowsLearning() -> Bool { allowsLearning }
}
