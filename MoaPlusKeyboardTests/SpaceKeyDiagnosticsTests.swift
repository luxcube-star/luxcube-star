import XCTest
import UIKit

/// 스페이스바 — 미끄러짐 살림 + 손가락 · 펜슬 따로 세기 (새모아 2026-11-30, 아이패드 미니 펜슬로 치면 띄어쓰기가 자주 빠짐).
final class SpaceKeyDiagnosticsTests: XCTestCase {
    private var written: [String] = []

    override func setUp() {
        super.setUp()
        SpaceKeyDiagnostics.resetForTesting(recording: true)
        written = []
        SpaceKeyDiagnostics.write = { [weak self] in self?.written.append($0) }
    }

    override func tearDown() {
        SpaceKeyDiagnostics.resetForTesting(recording: false)
        super.tearDown()
    }

    private func counts(_ kind: SpaceKeyDiagnostics.Kind) -> SpaceKeyDiagnostics.Counts {
        SpaceKeyDiagnostics.counts[kind.rawValue]
    }

    func test_plainTap_insertsSpace_andTimesReleaseToEnd() {
        let trace = SpaceKeyTrace()
        trace.uptime = { 100.04 }
        trace.earlyPressed(touchType: .pencil)
        trace.swiftUIChanged(wasPressed: true)
        trace.released(at: 100.0)
        XCTAssertTrue(trace.swiftUIEnded(didDrag: false, translationX: 1))
        let c = counts(.pencil)
        XCTAssertEqual(c.inserted, 1)
        XCTAssertEqual(c.endUnder50, 1)
        XCTAssertEqual(c.endMaxMs, 40, accuracy: 0.5)
        XCTAssertEqual(counts(.finger), SpaceKeyDiagnostics.Counts(), "펜슬과 손가락을 따로 센다")
    }

    func test_slipWithoutCursorMove_insertsSpace() {
        // 8~12pt 미끄러짐: 커서 옮기기로 바뀌었지만 한 칸도 안 움직였다 — 예전엔 공백이 사라졌다.
        let trace = SpaceKeyTrace()
        trace.earlyPressed(touchType: .pencil)
        trace.swiftUIChanged(wasPressed: true)
        XCTAssertTrue(trace.swiftUIEnded(didDrag: true, translationX: -10))
        XCTAssertEqual(counts(.pencil).slipRescued, 1)
        XCTAssertEqual(counts(.pencil).slipMaxPt, 10)
        XCTAssertEqual(written.count, 1, "살린 미끄러짐은 바로 쓴다")
    }

    func test_dragThatMovedCursor_insertsNothing() {
        let trace = SpaceKeyTrace()
        trace.earlyPressed(touchType: .direct)
        trace.swiftUIChanged(wasPressed: true)
        trace.didMoveCursor = true
        XCTAssertFalse(trace.swiftUIEnded(didDrag: true, translationX: 30))
        XCTAssertEqual(counts(.finger).cursorMoved, 1)
        // 다음 누름은 새로 시작한다.
        trace.earlyPressed(touchType: .direct)
        trace.swiftUIChanged(wasPressed: true)
        XCTAssertTrue(trace.swiftUIEnded(didDrag: true, translationX: 9), "커서 이동 표시는 누름마다 지운다")
    }

    func test_unhandledRelease_isDropped_thenLateSwiftUICountsAsLate() {
        let trace = SpaceKeyTrace()
        trace.uptime = { 10.5 }
        trace.earlyPressed(touchType: .pencil)
        trace.released(at: 10.0)
        trace.unhandledRelease()
        XCTAssertEqual(counts(.pencil).dropped, 1)
        // 정리가 끝난 뒤(눌림 풀림) SwiftUI 가 늦게 온다.
        trace.swiftUIChanged(wasPressed: false)
        XCTAssertTrue(trace.swiftUIEnded(didDrag: false, translationX: 0))
        let c = counts(.pencil)
        XCTAssertEqual(c.late, 1)
        XCTAssertEqual(c.inserted, 0, "늦게 들어간 것은 사라짐의 하나로만 센다")
        XCTAssertEqual(c.presses, 1)
        XCTAssertEqual(c.endOver300, 1)
        XCTAssertEqual(c.swiftUIOnly, 0)
    }

    func test_swiftUIWithoutEarlyPress_isUnknownKind() {
        let trace = SpaceKeyTrace()
        trace.swiftUIChanged(wasPressed: false)
        trace.swiftUIChanged(wasPressed: true)   // 같은 누름의 다음 onChanged 는 세지 않는다
        XCTAssertTrue(trace.swiftUIEnded(didDrag: false, translationX: 0))
        let c = counts(.other)
        XCTAssertEqual(c.swiftUIOnly, 1)
        XCTAssertEqual(c.inserted, 1)
        XCTAssertEqual(c.endMaxMs, 0, "뗀 때를 모르면 시간을 재지 않는다")
    }

    func test_line_listsOnlyUsedKinds() {
        let trace = SpaceKeyTrace()
        trace.earlyPressed(touchType: .pencil)
        trace.swiftUIChanged(wasPressed: true)
        _ = trace.swiftUIEnded(didDrag: false, translationX: 0)
        trace.earlyPressed(touchType: .pencil)
        trace.unhandledRelease()
        let line = SpaceKeyDiagnostics.line()
        XCTAssertTrue(line.contains("펜슬 누름 2: 공백 1 · 미끄러짐 살림 0 (최대 0pt) · 커서 이동 0 · 사라짐 1 (그중 늦게 들어감 0)"), line)
        XCTAssertFalse(line.contains("손가락"), line)
        XCTAssertTrue(line.contains("부터"), line)
    }

    func test_flush_throttles_andForceWrites() {
        var t = Date(timeIntervalSince1970: 1_000)
        SpaceKeyDiagnostics.now = { t }
        SpaceKeyDiagnostics.record(.finger, .inserted)
        SpaceKeyDiagnostics.record(.finger, .inserted)
        XCTAssertEqual(written.count, 1, "2초 안에는 한 번만")
        SpaceKeyDiagnostics.flush(force: true)
        XCTAssertEqual(written.count, 2)
        SpaceKeyDiagnostics.flush(force: true)
        XCTAssertEqual(written.count, 2, "새로 센 것이 없으면 안 쓴다")
        t = t.addingTimeInterval(3)
        SpaceKeyDiagnostics.record(.finger, .inserted)
        XCTAssertEqual(written.count, 3)
    }

    func test_notRecording_doesNothing() {
        SpaceKeyDiagnostics.resetForTesting(recording: false)
        SpaceKeyDiagnostics.write = { [weak self] in self?.written.append($0) }
        let trace = SpaceKeyTrace()
        trace.earlyPressed(touchType: .pencil)
        trace.unhandledRelease()
        SpaceKeyDiagnostics.flush(force: true)
        XCTAssertEqual(SpaceKeyDiagnostics.counts[SpaceKeyDiagnostics.Kind.pencil.rawValue], SpaceKeyDiagnostics.Counts())
        XCTAssertTrue(written.isEmpty)
    }

    func test_earlyTouchTarget_passesTouchTypeAndTimes() {
        let target = EarlyTouchTarget()
        var pressed: (UITouch.TouchType, TimeInterval)?
        var released: TimeInterval?
        var order: [String] = []
        target.onPressTouch = { pressed = ($0, $1); order.append("touch") }
        target.onPress = { _ in order.append("press") }
        target.onReleaseTouch = { released = $0 }
        target.press(atWindowPoint: .zero, touchType: .pencil, timestamp: 5)
        target.release(timestamp: 6, scheduler: { _, _ in })
        XCTAssertEqual(pressed?.0, .pencil)
        XCTAssertEqual(pressed?.1, 5)
        XCTAssertEqual(released, 6)
        XCTAssertEqual(order, ["touch", "press"], "종류를 먼저 넘겨야 onPress 가 이번 누름의 종류를 안다")
    }
}
