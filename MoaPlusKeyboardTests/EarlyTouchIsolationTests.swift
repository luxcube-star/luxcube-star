import XCTest
@testable import MoaPlusKeyboard

/// 익스텐션 프로세스에 옛 키보드가 살아 있어도 지금 키보드의 터치를 가져가지 않는다 (이슈 #63·#64).
/// 실제 컨트롤러 둘을 같은 자리에 띄워 인식기 → 환경 값 → 키 등록 배선까지 함께 본다.
final class EarlyTouchIsolationTests: XCTestCase {
    private func show() throws -> (window: UIWindow, registry: EarlyTouchRegistry) {
        let keyboard = KeyboardViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 260))
        window.rootViewController = keyboard
        window.isHidden = false
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))   // onAppear · 프레임 기록
        let hosting = try XCTUnwrap(keyboard.children.first?.view)
        let recognizer = try XCTUnwrap(
            hosting.gestureRecognizers?.compactMap { $0 as? EarlyTouchRecognizer }.first)
        return (window, recognizer.registry)
    }

    func test_oldKeyboardStillAlive_doesNotShareKeysWithCurrentOne() throws {
        let old = try show()
        let current = try show()
        defer { old.window.isHidden = true; current.window.isHidden = true }

        // 새모아: 원모아의 고정 자리 (150, 130) 은 새모아 배치(추천 줄 등)에서 키 사이 틈에 떨어질 수 있어
        // 지금 키보드에 키가 있는 자리를 찾아 쓴다. 키가 하나도 없으면(등록 누락 = 진짜 버그) 아래에서 실패한다.
        let probe = current.registry.lookup(atWindowPoint: CGPoint(x: 150, y: 130))
        XCTAssertGreaterThan(probe.registered, 0, "지금 키보드에 등록된 키가 없다")
        var point = CGPoint(x: 150, y: 130)
        search: for y in stride(from: 100.0, through: 250.0, by: 10.0) {
            for x in stride(from: 100.0, through: 300.0, by: 10.0) {
                let p = CGPoint(x: x, y: y)
                if current.registry.lookup(atWindowPoint: p).target != nil { point = p; break search }
            }
        }
        let oldHit = old.registry.lookup(atWindowPoint: point)
        let hit = current.registry.lookup(atWindowPoint: point)
        XCTAssertNotNil(hit.target,
                        "등록 \(probe.registered) · (150,130) 에서 가장 가까운 키까지 \(String(describing: probe.nearestOffset))")
        XCTAssertNotNil(oldHit.target, "옛 키보드의 키도 같은 자리에 살아 있다 — 이 테스트의 전제")
        XCTAssertEqual(hit.containing, 1)
        XCTAssertFalse(hit.target === oldHit.target)
    }

    /// UIKit 이 해제된 컨트롤러의 `view` 를 붙들어도 키보드 화면은 함께 사라져야 한다 — 안 그러면 쌓인다.
    func test_releasedKeyboard_freesItsViewTree() throws {
        let before = EarlyTouchRegistry.liveCount
        weak var hostingView: UIView?
        try autoreleasepool {
            let shown = try show()
            hostingView = shown.window.rootViewController?.children.first?.view
            XCTAssertNotNil(hostingView)
            shown.window.isHidden = true
            shown.window.rootViewController = nil
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertNil(hostingView)
        // 앞 테스트의 키보드가 이 사이에 해제될 수 있어 '늘지 않았다' 만 본다.
        XCTAssertLessThanOrEqual(EarlyTouchRegistry.liveCount, before)
    }
}
