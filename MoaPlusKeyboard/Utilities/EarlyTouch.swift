import SwiftUI
import UIKit
import os

// MARK: - 하단 절반 키 반응 지연 우회 (iOS 27 메일 제보)
//
// 실측(iPhone 16 Pro / iOS 27.0.1, 2026-09-30):
// - 터치 **도착**(UITouch.timestamp → UIKit touchesBegan)은 어느 위치든 ~20ms.
// - SwiftUI `DragGesture` 의 첫 `onChanged` 까지의 **인식**은 키보드 위쪽 절반 ~81ms,
//   아래쪽 절반(y ≳ 130/260pt)은 **751ms 고정**. 거리 비례가 아니라 경계 계단형 +
//   고정값 = 시스템 제스처 판정의 타임아웃을 SwiftUI 인식기가 기다리는 것.
// 탭·긋기는 손을 떼거나 움직이는 순간 판정이 풀려 멀쩡하고, **가만히 누르는** 동작
// (롱프레스 팝업, 백스페이스 꾹, 누르는 순간의 햅틱)만 0.75초 밀린다.
//
// 그래서 "누름 시작" 만 UIKit 층에서 받는다. 호스팅 뷰의 `EarlyTouchRecognizer` 가
// ~20ms 에 터치를 받아, 각 키가 등록해 둔 창 좌표 프레임으로 키를 찾아 `onPress` 를
// 부른다. 키 뷰는 SwiftUI 첫 `onChanged` 가 하던 일을 여기서 먼저 하고, SwiftUI 경로는
// 이미 눌린 상태(`isHighlighted`/`isPressed`)를 보고 시작 처리를 건너뛴다 — 시작이 두 번
// 되면 백스페이스가 두 번 지워지거나 진동이 두 번 울린다.
//
// ⚠️ 이 인식기는 입력을 가로채지 않는다: 터치를 취소·지연하지 않고, 누구도 막지 않으며,
// 스스로 인식(.began)하지 않는다. 판정은 여전히 SwiftUI `DragGesture` 가 한다.
// 가드: `EarlyTouchTests`.

/// 키 하나의 조기 터치 수신처. 키 뷰가 `@State` 로 소유하고 매 렌더마다 콜백을 갱신한다.
final class EarlyTouchTarget: NSObject {
    /// 창 좌표계(`.global`) 프레임 — 인식기가 터치 위치로 키를 찾는 기준.
    var windowFrame: CGRect = .null
    /// `keyboardPreview` 좌표계 프레임 — 키 뷰의 SwiftUI 좌표로 바꿀 때 쓴다.
    var previewFrame: CGRect = .null

    var onPress: ((CGPoint) -> Void)?
    var onMove: ((CGSize) -> Void)?
    /// 손을 뗐는데 SwiftUI 가 끝내 이 터치를 처리하지 않았는지 묻는다.
    var isStillPressed: (() -> Bool)?
    var onUnhandledRelease: (() -> Void)?
    /// 누른 터치의 종류(손가락 · 펜슬 · 트랙패드)와 누른 때(`UITouch.timestamp`). 스페이스바 진단용
    /// (`SpaceKeyDiagnostics`, 새모아 2026-11-30 — 아이패드 미니 펜슬로 치면 띄어쓰기가 자주 빠짐).
    var onPressTouch: ((UITouch.TouchType, TimeInterval) -> Void)?
    /// 손을 뗀 때(`UITouch.timestamp`) — SwiftUI 뗌 처리가 얼마나 늦게 오는지 잰다.
    var onReleaseTouch: ((TimeInterval) -> Void)?

    /// 누를 때마다 증가. 뗀 뒤 지연 판정이 **다음** 누름을 건드리지 않게 한다
    /// (같은 키 빠른 연타).
    private(set) var generation = 0

    /// SwiftUI 가 뗌을 처리할 여유. 탭은 뗌과 같은 이벤트 처리에서 끝나므로 넉넉하다.
    static let unhandledReleaseDelay: TimeInterval = 0.3

    func press(atWindowPoint point: CGPoint, touchType: UITouch.TouchType = .direct,
               timestamp: TimeInterval? = nil) {
        generation += 1
        onPressTouch?(touchType, timestamp ?? ProcessInfo.processInfo.systemUptime)
        onPress?(previewPoint(fromWindowPoint: point))
    }

    func move(translation: CGSize) {
        onMove?(translation)
    }

    func release(timestamp: TimeInterval? = nil,
                 scheduler: (TimeInterval, @escaping () -> Void) -> Void = EarlyTouchTarget.mainAfter) {
        onReleaseTouch?(timestamp ?? ProcessInfo.processInfo.systemUptime)
        let pressGeneration = generation
        scheduler(Self.unhandledReleaseDelay) { [weak self] in
            guard let self, self.generation == pressGeneration,
                  self.isStillPressed?() == true else { return }
            self.onUnhandledRelease?()
        }
    }

    func previewPoint(fromWindowPoint point: CGPoint) -> CGPoint {
        guard !windowFrame.isNull, !previewFrame.isNull else { return point }
        return CGPoint(x: point.x - windowFrame.minX + previewFrame.minX,
                       y: point.y - windowFrame.minY + previewFrame.minY)
    }

    static func mainAfter(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

/// 키보드 **하나**의 조기 터치 수신처 목록. 키 뷰의 등장/퇴장으로 관리한다.
///
/// ⚠️ 프로세스 전역으로 되돌리지 말 것 (이슈 #63·#64). 익스텐션 프로세스에는 화면에서 사라진 옛
/// 키보드가 살아 있을 수 있고, 그 키들은 지금 키와 창 좌표가 같다. 목록을 같이 쓰면 조기 시작이 옛 키로
/// 가서 옛 키보드가 한 번, 뒤늦은 SwiftUI 가 지금 키보드에서 또 한 번 진동하고, 누른 순서도 뒤바뀐다
/// (없 → 엇ㅂ). 가드: `EarlyTouchIsolationTests`.
final class EarlyTouchRegistry {
    /// 프로세스에 살아 있는 키보드 수 — 개발자 리포트용 (이슈 #28: 옛 키보드가 쌓이는지).
    private(set) static var liveCount = 0

    private let targets = NSHashTable<EarlyTouchTarget>.weakObjects()

    init() { Self.liveCount += 1 }
    deinit { Self.liveCount -= 1 }

    func add(_ target: EarlyTouchTarget) { targets.add(target) }
    func remove(_ target: EarlyTouchTarget) { targets.remove(target) }

    /// 창 좌표 `point` 를 담는 키. 겹치면(팝업 등) 가장 작은 프레임이 이긴다.
    func target(atWindowPoint point: CGPoint) -> EarlyTouchTarget? {
        lookup(atWindowPoint: point).target
    }

    /// 키 찾기 결과 + 놓친 이유를 가를 단서 (`EarlyTouchDiagnostics`).
    struct Lookup {
        let target: EarlyTouchTarget?
        /// `point` 를 담은 키 수. 화면의 키 프레임은 서로 겹치지 않으므로 2 이상이면 화면에서
        /// 사라진 키가 남아 있을 수 있다 — 어느 쪽이 조기 시작을 받을지 정해져 있지 않다.
        let containing: Int
        let registered: Int
        /// 못 찾았을 때 가장 가까운 키 프레임에서 터치까지의 어긋남(pt). 배치된 키가 없으면 nil.
        let nearestOffset: CGVector?
    }

    func lookup(atWindowPoint point: CGPoint) -> Lookup {
        let all = targets.allObjects
        let laidOut = all.filter { !$0.windowFrame.isNull }
        let containing = laidOut.filter { $0.windowFrame.contains(point) }
        let best = containing.min { $0.windowFrame.width * $0.windowFrame.height
                                  < $1.windowFrame.width * $1.windowFrame.height }
        // 타입을 단계마다 드러낸다 — 한 식으로 묶으면 CI 컴파일러(Xcode 26.3)가 타입 추론 시간 초과.
        var nearest: CGVector? = .zero
        if best == nil {
            let offsets: [CGVector] = laidOut.map { Self.offset(from: $0.windowFrame, to: point) }
            nearest = offsets.min { Self.lengthSquared($0) < Self.lengthSquared($1) }
        }
        return Lookup(target: best, containing: containing.count, registered: all.count, nearestOffset: nearest)
    }

    private static func offset(from r: CGRect, to p: CGPoint) -> CGVector {
        let nearestX: CGFloat = min(max(p.x, r.minX), r.maxX)
        let nearestY: CGFloat = min(max(p.y, r.minY), r.maxY)
        return CGVector(dx: p.x - nearestX, dy: p.y - nearestY)
    }

    static func lengthSquared(_ v: CGVector) -> CGFloat {
        v.dx * v.dx + v.dy * v.dy
    }
}

// MARK: - 진단 (개발자 리포트, 이슈 #35)

/// 조기 시작이 실제로 먼저 누름을 시작했는지 — 개발자 리포트의 "조기 터치" 줄.
///
/// 조기 경로가 키를 찾으면 누름 시작은 SwiftUI(위쪽 ~80ms, 아래쪽 ~750ms)보다 항상 먼저다.
/// 그러니 **SwiftUI 가 먼저 시작한 그리드 누름 = 조기 경로가 놓친 누름**이다. 그 누름을 인식기가
/// 본 최근 터치와 짝지어(같은 y) 놓친 이유를 가른다:
/// - 터치 못 받음: 짝이 없다 — 인식기가 그 터치를 받지 못했다(인식기 상태·창 게이트)
/// - 키 못 찾음: 받았지만 키가 없었다 — 등록 누락(등록 0개) 또는 좌표 어긋남(먼 곳 어긋남 값)
/// - 다른 키: 다른 키에 조기 시작을 줬다 — 낡은 키 잔존 또는 좌표 어긋남(키 하나 이하)
/// - 같은 키: 맞는 키를 찾았는데도 SwiftUI 가 먼저 — 조기 시작이 먹히지 않았다
/// 증상 자체는 아래쪽 롱키 팝업이 **터치부터** 몇 ms 에 떴는지로 잰다(정상 = 롱프레스 딜레이).
/// 메모리 집계를 2초에 한 번(지연 사건은 즉시) App Group 에 쓴다. 아래쪽 SwiftUI 먼저가 있었던
/// 기록은 따로 남겨, 다음 깨끗한 실행이 덮어쓰지 못하게 한다.
enum EarlyTouchDiagnostics {
    struct Late: Equatable {
        var at: Date
        /// 터치부터 SwiftUI 시작까지. 짝 터치가 없으면 nil.
        var ms: Double?
        var y: CGFloat
        var height: CGFloat
    }

    struct FarMiss: Equatable {
        var y: CGFloat
        var height: CGFloat
        var offset: CGVector?
        var registered: Int
    }

    struct Counts: Equatable {
        var lowerTouches = 0
        var found = 0
        /// 키 사이 틈(가장 가까운 키가 `gapDistance` 이내) — 정상.
        var gap = 0
        /// 가장 가까운 키도 멀거나 배치된 키가 없음 — 등록 누락·좌표 어긋남 의심.
        var farMiss = 0
        var overlapped = 0
        var maxArrivalMs = 0.0
        var swiftUIFirst = 0
        var swiftUIFirstLower = 0
        var lowerNotSeen = 0
        var lowerMissed = 0
        var lowerOtherKey = 0
        var lowerSameKey = 0
        var lastLower: Late?
        var popupMaxMs = 0.0
        var popupLastMs: Double?
        var alreadyPressed = 0
        var lastFarMiss: FarMiss?
        /// 아래쪽 놓친 누름이 터치부터 얼마나 늦었나 (2026-11-27 새모아 — 햅틱 늦음 제보).
        /// 짝 터치가 없어 못 잰 것은 넣지 않는다(= 아래쪽 − 세 칸 합).
        var lateUnder150 = 0
        var late150to500 = 0
        var lateOver500 = 0
        /// 「같은 키」 가운데 그 터치 자리에 등록 키가 둘 이상(겹침)이었던 것. 같은 키 판정은
        /// 찾은 키의 **자리**만 보므로, 겹침이면 화면에서 사라진 키가 조기 시작을 받았을 수 있다.
        var lowerSameKeyOverlapped = 0
    }

    /// 아래쪽 판정 비율(키보드 높이 대비). 2행(ㅁ~ㅎ)이 높이의 ~41% 에서 시작한다.
    static let lowerRatio: CGFloat = 0.4
    static let gapDistance: CGFloat = 6
    /// SwiftUI 시작점과 같은 터치로 볼 y 차이. 같은 터치면 거의 같다.
    static let matchTolerance: CGFloat = 12
    static let writeInterval: TimeInterval = 2

    /// 익스텐션(`KeyboardViewController`)만 켠다 — 메인 앱의 키보드 미리보기가 같은 App Group
    /// 값을 앱 쪽 집계로 덮어쓰지 않게.
    private(set) static var isRecording = false
    /// SwiftUI 좌표의 아래쪽 판정 기준 높이. 컨트롤러가 레이아웃마다 갱신한다.
    static var keyboardHeight: CGFloat = 0

    static var now: () -> Date = Date.init
    /// `UITouch.timestamp` 와 같은 시계(시스템 업타임, 초).
    static var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    static var write: (String) -> Void = defaultWrite
    static var writeDelayed: (String) -> Void = defaultWriteDelayed
    /// 지연 사건 기록을 누름 처리 뒤로 미룬다 — 늦게 온 누름을 더 늦추지 않게.
    static var schedule: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }

    static let defaultWrite: (String) -> Void = { KeyboardSettings.shared.recordEarlyTouchDiagnostic($0) }
    static let defaultWriteDelayed: (String) -> Void = {
        KeyboardSettings.shared.recordEarlyTouchDelayedDiagnostic(
            $0, since: EarlyTouchDiagnostics.since, misses: EarlyTouchDiagnostics.counts.swiftUIFirstLower)
    }
    /// 지연 기록을 이번 실행으로 바꿔도 되나 — 저장된 기록의 (시작 시각, 아래쪽 놓침 수).
    static var storedDelayedRecord: () -> (since: Date, misses: Int)? = defaultStoredDelayedRecord
    static let defaultStoredDelayedRecord: () -> (since: Date, misses: Int)? = {
        KeyboardSettings.shared.earlyTouchDelayedRecordMeta
    }
    /// 저장된 지연 기록이 이보다 오래되면 덜 심한 실행도 덮는다 — 한 번의 큰 지연이 영영 남지 않게.
    static let delayedRecordMaxAge: TimeInterval = 3 * 24 * 60 * 60

    /// 지연 기록(「마지막 지연 기록」)을 이번 실행으로 바꿀지. 예전엔 놓침 1번짜리 실행도
    /// 47번짜리 기록을 덮었다(2026-11-27 리포트) — 같은 실행 · 더 많이(같게) 놓침 · 3일 지난 기록일 때만.
    static func shouldReplaceDelayedRecord(stored: (since: Date, misses: Int)?, since: Date,
                                           misses: Int, now: Date) -> Bool {
        guard let stored else { return true }
        if abs(stored.since.timeIntervalSince(since)) < 1 { return true }
        if misses >= stored.misses { return true }
        return now.timeIntervalSince(stored.since) > delayedRecordMaxAge
    }

    private(set) static var counts = Counts()

    // MARK: 햅틱 늦음 (새모아 2026-11-27 — 「누르고 한참 뒤에 울림」 제보)
    //
    // 누름이 제때 잡혔는데도(조기 터치 106/107) 햅틱이 늦게 느껴졌다. 햅틱은 누름 시작에서 바로 부르므로
    // 남은 까닭은 ① 키 처리(메인 스레드)가 그 순간 밀렸거나 ② 진동 장치가 늦게 울린 것. 이 둘을 가른다:
    // 터치 → 햅틱 부름 시간 · 메인 스레드 밀림(0.1초 박자) · 학습 저장 시간.
    struct HapticCounts: Equatable {
        var under50 = 0
        var from50to150 = 0
        var from150to500 = 0
        var over500 = 0
        var maxMs = 0.0
        var maxAt: Date?
        /// 0.1초 박자가 늦게 온 시간 = 메인 스레드가 다른 일로 붙잡혀 있던 시간.
        var stallMaxMs = 0.0
        var stallMaxAt: Date?
        var stallsOver100 = 0
        var saveMaxMs = 0.0
    }
    private(set) static var haptic = HapticCounts()
    /// 이미 햅틱 시간을 잰 터치 — 백스페이스 반복처럼 한 터치에 여러 번 울려도 한 번만 센다.
    private static var lastHapticTouchUptime: TimeInterval?
    static var writeHaptic: (String) -> Void = defaultWriteHaptic
    static let defaultWriteHaptic: (String) -> Void = { KeyboardSettings.shared.recordHapticDiagnostic($0) }
    /// 이보다 짧은 밀림은 남기지 않는다(한 프레임 남짓 — 평소 그리기).
    static let stallRecordFloorMs: Double = 50
    static let stallTickInterval: TimeInterval = 0.1
    private static var stallTimer: Timer?
    private static var lastTickUptime: TimeInterval?

    /// 컨트롤러가 탭 햅틱을 부르기 **직전**. 그 햅틱을 일으킨 터치 = 인식기가 본 가장 최근 터치(1.5초 안).
    static func hapticRequested() {
        guard isRecording, let touch = recent.last else { return }
        let t = uptime()
        guard t - touch.uptime <= 1.5, lastHapticTouchUptime != touch.uptime else { return }
        lastHapticTouchUptime = touch.uptime
        let ms = (t - touch.uptime) * 1000
        if ms < 50 { haptic.under50 += 1 }
        else if ms < 150 { haptic.from50to150 += 1 }
        else if ms <= 500 { haptic.from150to500 += 1 }
        else { haptic.over500 += 1 }
        if ms > haptic.maxMs { haptic.maxMs = ms; haptic.maxAt = now() }
        if ms >= 150 { schedule { flush(force: true) } }
    }

    /// 학습 저장(JSON 만들기 — 메인 스레드)에 걸린 시간.
    static func predictionSaveTook(ms: Double) {
        guard isRecording, ms > haptic.saveMaxMs else { return }
        haptic.saveMaxMs = ms
    }

    /// 0.1초 박자 한 번. `actual` 이 예정보다 늦은 만큼이 메인 스레드 밀림이다.
    static func stallTick(at actual: TimeInterval) {
        defer { lastTickUptime = actual }
        guard isRecording, let last = lastTickUptime else { return }
        let lateMs = (actual - last - stallTickInterval) * 1000
        guard lateMs >= stallRecordFloorMs else { return }
        if lateMs > 100 { haptic.stallsOver100 += 1 }
        if lateMs > haptic.stallMaxMs { haptic.stallMaxMs = lateMs; haptic.stallMaxAt = now() }
        if lateMs > 100 { schedule { flush(force: true) } }
    }

    /// 키보드가 보이는 동안만 박자를 잰다(내려가 있을 때 깨어 있는 시간은 밀림이 아니다).
    static func startStallWatch() {
        guard isRecording, stallTimer == nil else { return }
        lastTickUptime = nil
        let timer = Timer(timeInterval: stallTickInterval, repeats: true) { _ in
            EarlyTouchDiagnostics.stallTick(at: EarlyTouchDiagnostics.uptime())
        }
        RunLoop.main.add(timer, forMode: .common)
        stallTimer = timer
    }

    static func stopStallWatch() {
        stallTimer?.invalidate()
        stallTimer = nil
        lastTickUptime = nil
    }

    static func hapticLine() -> String {
        let h = haptic
        func ms(_ v: Double) -> String { String(format: "%.0fms", v) }
        func at(_ d: Date?) -> String { d.map { formatter.string(from: $0) } ?? "-" }
        var parts: [String] = []
        parts.append("\(formatter.string(from: since)) 부터")
        parts.append("터치→햅틱 50ms 아래 \(h.under50), 50~150ms \(h.from50to150), 150~500ms \(h.from150to500), 500ms 넘음 \(h.over500)")
        parts.append("최대 \(ms(h.maxMs)) (\(at(h.maxAt)))")
        parts.append("키 처리 밀림 최대 \(ms(h.stallMaxMs)) (\(at(h.stallMaxAt))) · 100ms 넘게 \(h.stallsOver100)번")
        parts.append("학습 저장 최대 \(ms(h.saveMaxMs))")
        return parts.joined(separator: " · ")
    }
    private(set) static var since = Date()
    private static var lastWrite: Date?

    private struct TouchRecord {
        let uptime: TimeInterval
        /// 호스팅 뷰 좌표 — `keyboardPreview` 와 y 원점이 같다.
        let y: CGFloat
        let foundPreviewFrame: CGRect?
        /// 그 자리를 담은 등록 키가 둘 이상이었나 (`Lookup.containing > 1`).
        let overlapped: Bool
    }
    private static var recent: [TouchRecord] = []
    private static let recentLimit = 8

    /// 익스텐션이 키보드 뷰를 만들 때 부른다. 집계 시작 시각은 프로세스당 한 번 잡는다.
    static func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        since = now()
    }

    /// 인식기의 touchesBegan. 짝짓기용으로 모든 터치를 기억하고, 집계는 아래쪽 터치만 —
    /// 위쪽은 조기 경로가 없어도 지연이 없다.
    static func touchBegan(at location: CGPoint, height: CGFloat, timestamp: TimeInterval,
                           lookup: EarlyTouchRegistry.Lookup) {
        guard isRecording, height > 0 else { return }
        recent.append(TouchRecord(uptime: timestamp, y: location.y,
                                  foundPreviewFrame: lookup.target?.previewFrame,
                                  overlapped: lookup.containing > 1))
        if recent.count > recentLimit { recent.removeFirst(recent.count - recentLimit) }

        guard location.y / height >= lowerRatio else { return }
        counts.lowerTouches += 1
        counts.maxArrivalMs = max(counts.maxArrivalMs, (uptime() - timestamp) * 1000)
        if lookup.target != nil {
            counts.found += 1
            if lookup.containing > 1 { counts.overlapped += 1 }
        } else if let o = lookup.nearestOffset,
                  EarlyTouchRegistry.lengthSquared(o) <= gapDistance * gapDistance {
            counts.gap += 1
        } else {
            counts.farMiss += 1
            counts.lastFarMiss = FarMiss(y: location.y, height: height,
                                         offset: lookup.nearestOffset, registered: lookup.registered)
        }
    }

    /// 그리드 키의 SwiftUI 첫 `onChanged` 가 누름을 시작했다 = 조기 경로가 놓쳤다.
    /// - Parameter point: 누른 지점(`keyboardPreview` 좌표).
    static func swiftUIStartedFirst(at point: CGPoint) {
        guard isRecording else { return }
        counts.swiftUIFirst += 1
        guard keyboardHeight > 0, point.y / keyboardHeight >= lowerRatio else { return }
        counts.swiftUIFirstLower += 1
        let match = matchingTouch(y: point.y, within: 1.5)
        if let match {
            if let frame = match.foundPreviewFrame {
                if frame.contains(point) {
                    counts.lowerSameKey += 1
                    if match.overlapped { counts.lowerSameKeyOverlapped += 1 }
                } else {
                    counts.lowerOtherKey += 1
                }
            } else {
                counts.lowerMissed += 1
            }
        } else {
            counts.lowerNotSeen += 1
        }
        let latencyMs: Double? = match.map { record in (uptime() - record.uptime) * 1000 }
        if let latencyMs {
            if latencyMs < 150 { counts.lateUnder150 += 1 }
            else if latencyMs <= 500 { counts.late150to500 += 1 }
            else { counts.lateOver500 += 1 }
        }
        counts.lastLower = Late(at: now(), ms: latencyMs, y: point.y, height: keyboardHeight)
        schedule { flush(force: true) }
    }

    /// 아래쪽 키의 롱키 팝업이 떴다 — 터치부터 걸린 시간이 증상 그 자체다.
    /// - Parameter previewY: 누름 시작점 y(`keyboardPreview` 좌표).
    static func longPressPopupShown(previewY: CGFloat) {
        guard isRecording, keyboardHeight > 0, previewY / keyboardHeight >= lowerRatio,
              let match = matchingTouch(y: previewY, within: 3) else { return }
        let ms = (uptime() - match.uptime) * 1000
        counts.popupMaxMs = max(counts.popupMaxMs, ms)
        counts.popupLastMs = ms
        schedule { flush(force: true) }
    }

    /// 조기 시작이 왔는데 키가 이미 눌린 상태였다. 같은 키를 앞 누름의 SwiftUI 뗌 처리 전에 다시
    /// 누른 경우(ㅎㅎ 연타)에도 생긴다 — 눌림 고착만 뜻하지는 않는다.
    static func earlyPressWhileAlreadyPressed() {
        guard isRecording else { return }
        counts.alreadyPressed += 1
        schedule { flush(force: true) }
    }

    static func flush(force: Bool = false) {
        // 스페이스바 · 저절로 띄기 · 오타 진단도 같은 때 쓴다(키보드 내려감 · 앱 바꿈 · 손 뗌).
        SpaceKeyDiagnostics.flush(force: force)
        AutoSpaceDiagnostics.flush(force: force)
        BackspaceHoldDiagnostics.flush()
        TypoDiagnostics.flush(force: force)
        guard isRecording, counts != Counts() || haptic != HapticCounts() else { return }
        let t = now()
        if !force, let last = lastWrite, t.timeIntervalSince(last) < writeInterval { return }
        lastWrite = t
        if haptic != HapticCounts() { writeHaptic(hapticLine()) }
        guard counts != Counts() else { return }
        let text = line()
        write(text)
        if counts.swiftUIFirstLower > 0,
           shouldReplaceDelayedRecord(stored: storedDelayedRecord(), since: since,
                                      misses: counts.swiftUIFirstLower, now: t) {
            writeDelayed(text)
        }
    }

    static func line() -> String {
        let c = counts
        func ms(_ v: Double) -> String { String(format: "%.0fms", v) }
        let sinceText: String = formatter.string(from: since)
        let arrival: String = ms(c.maxArrivalMs)
        let popupMax: String = ms(c.popupMaxMs)
        let popupLast: String = c.popupLastMs.map(ms) ?? "-"
        var parts: [String] = []
        parts.append("\(sinceText) 부터")
        parts.append("아래쪽 터치 \(c.lowerTouches) (도착 최대 \(arrival), 키 찾음 \(c.found), 틈 \(c.gap), 먼 곳 \(c.farMiss), 겹침 \(c.overlapped))")
        parts.append("SwiftUI 먼저 \(c.swiftUIFirst) (아래쪽 \(c.swiftUIFirstLower): 터치 못 받음 \(c.lowerNotSeen), 키 못 찾음 \(c.lowerMissed), 다른 키 \(c.lowerOtherKey), 같은 키 \(c.lowerSameKey))")
        parts.append("아래쪽 롱키 팝업 최대 \(popupMax) 마지막 \(popupLast)")
        parts.append("이미 눌림 \(c.alreadyPressed)")
        if c.swiftUIFirstLower > 0 {
            parts.append("아래쪽 놓침 늦음 150ms 아래 \(c.lateUnder150), 150~500ms \(c.late150to500), 500ms 넘음 \(c.lateOver500), 같은 키 중 겹침 \(c.lowerSameKeyOverlapped)")
        }
        parts.append("살아 있는 키보드 \(EarlyTouchRegistry.liveCount)개 · 남은 메모리 \(os_proc_available_memory() / 1_048_576)MB")
        if let l = c.lastLower {
            parts.append(String(format: "마지막 SwiftUI 먼저 %@ 터치부터 %@ y %.0f/%.0fpt",
                                formatter.string(from: l.at), l.ms.map(ms) ?? "?", l.y, l.height))
        }
        if let m = c.lastFarMiss {
            let offset = m.offset.map { String(format: "(%.0f, %.0f)pt", $0.dx, $0.dy) } ?? "배치된 키 없음"
            parts.append(String(format: "마지막 먼 곳 y %.0f/%.0fpt 어긋남 %@ 등록 %d개",
                                m.y, m.height, offset, m.registered))
        }
        return parts.joined(separator: " · ")
    }

    private static func matchingTouch(y: CGFloat, within seconds: TimeInterval) -> TouchRecord? {
        let t = uptime()
        return recent.last { t - $0.uptime <= seconds && abs($0.y - y) <= matchTolerance }
    }

    /// 테스트용 — 집계와 바꿔 끼운 훅을 모두 되돌린다.
    static func resetForTesting(recording: Bool) {
        isRecording = recording
        now = Date.init
        uptime = { ProcessInfo.processInfo.systemUptime }
        write = defaultWrite
        writeDelayed = defaultWriteDelayed
        storedDelayedRecord = { nil }
        writeHaptic = defaultWriteHaptic
        haptic = HapticCounts()
        lastHapticTouchUptime = nil
        stopStallWatch()
        schedule = { DispatchQueue.main.async(execute: $0) }
        keyboardHeight = 0
        counts = Counts()
        since = now()
        lastWrite = nil
        recent = []
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm:ss"
        return f
    }()
}

// MARK: - 꾹 눌러 지우기 진단 (새모아 2027-01-02)

/// 꾹 눌러 지우기가 왜 멈췄나 — 개발자 리포트 「꾹 지우기」 줄. 1초 넘게 누른 마지막 다섯 번.
/// 「끝」이 손 뗌이 아니면 키보드가 스스로 껐고, 손 뗌인데 「그대로」가 길면 지우라고 했는데 앱의 글이 안 바뀐 것이다.
/// 앞 글은 직전 번과 같은지만 메모리에서 보고 버린다 — **숫자만** 남긴다.
enum BackspaceHoldDiagnostics {
    enum Cause: String { case released = "손 뗌", keyboardReset = "키보드 정리", other = "모드 · 키보드 바꿈" }

    struct Hold {
        var start: TimeInterval
        var chars = 0, words = 0, empty = 0, emptyNotified = 0
        var same = 0, sameRun = 0, sameRunMax = 0
        var lastBefore: String?
        var endOverride: String?
        var slowed = false
    }

    static var isRecording: () -> Bool = { EarlyTouchDiagnostics.isRecording }
    static var write: (String) -> Void = defaultWrite
    static let defaultWrite: (String) -> Void = { KeyboardSettings.shared.recordBackspaceHoldDiagnostic($0) }
    static var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private static var hold: Hold?
    private(set) static var recent: [String] = []
    private static var dirty = false

    static func began() {
        hold = isRecording() ? Hold(start: uptime()) : nil
    }

    /// 반복 한 번, 지우기 **직전**.
    static func tick(before: String?, word: Bool) {
        guard var h = hold else { return }
        if word { h.words += 1 } else { h.chars += 1 }
        let text = before ?? ""
        if text.isEmpty { h.empty += 1 }
        // 첫 번은 견줄 앞 번이 없다. 빈 줄이 이어지면 빈 글끼리도 같다.
        if let last = h.lastBefore, last == text {
            h.same += 1
            h.sameRun += 1
            h.sameRunMax = max(h.sameRunMax, h.sameRun)
        } else {
            h.sameRun = 0
        }
        h.lastBefore = text
        hold = h
    }

    /// 앱의 「글 바뀜」 알림 때 앞뒤 글이 모두 비어 옴.
    static func emptyContextNotified() { hold?.emptyNotified += 1 }
    /// 2단계에서 글이 줄지 않아 1단계 간격으로 물러섬.
    static func slowedDown() { hold?.slowed = true }
    /// 누른 채 지우기 키가 화면에서 사라짐.
    static func keyDisappeared() { hold?.endOverride = "키 사라짐" }
    /// 손은 뗐는데 SwiftUI 가 처리하지 않아 뒤늦게 정리.
    static func releaseUnhandled() { hold?.endOverride = "손 뗌(늦은 정리)" }

    static func ended(_ cause: Cause) {
        guard let h = hold else { return }
        hold = nil
        let seconds = uptime() - h.start
        guard seconds >= 1 else { return }
        recent.append("\(formatter.string(from: Date())) " + String(format: "%.1f초", seconds)
            + " 글자 \(h.chars) · 빠르게 \(h.words)\(h.slowed ? "(느리게 물러섬)" : "") · 앞 글 빔 \(h.empty) · 그대로 \(h.same)(잇달아 \(h.sameRunMax), 끝 \(h.sameRun))"
            + " · 빈 알림 \(h.emptyNotified) · 끝 \(h.endOverride ?? cause.rawValue)")
        if recent.count > 5 { recent.removeFirst() }
        dirty = true
        flush()
    }

    static func flush() {
        guard isRecording(), dirty else { return }
        dirty = false
        write(recent.joined(separator: " | "))
    }

    /// 테스트용.
    static func resetForTesting(recording: Bool) {
        isRecording = { recording }
        write = defaultWrite
        uptime = { ProcessInfo.processInfo.systemUptime }
        hold = nil
        recent = []
        dirty = false
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm:ss"
        return f
    }()
}

// MARK: - 스페이스바 진단 (새모아 2026-11-30)

/// 스페이스바 누름이 공백이 되었나 — 개발자 리포트의 「스페이스」 줄. 손가락 · 펜슬을 따로 센다.
///
/// 제보(아이패드 미니, 2026-11-30): 손가락은 괜찮은데 애플펜슬로 치면 띄어쓰기가 자주 빠진다.
/// 누르면 스페이스바 색은 바뀌고(= 조기 시작이 받음) 양 끝 화살표는 못 봤다. 공백이 빠지는 길은 둘이다:
/// - 미끄러짐: 8pt 넘게 옆으로 움직여 커서 옮기기로 바뀌었는데 커서가 한 칸도 안 움직임 — 예전엔 아무 일도
///   안 일어났다. 지금은 공백으로 친다(「미끄러짐 살림」).
/// - 사라짐: 뗀 뒤 0.3초에도 SwiftUI 가 이 누름을 처리하지 않아 공백 없이 정리(`EarlyTouchTarget.unhandledReleaseDelay`).
///   그 뒤 SwiftUI 가 늦게 오면 공백이 늦게 들어간다(「그중 늦게 들어감」 — 다음 글자 뒤에 들어갈 수 있다).
/// 「뗌→처리」는 손 뗀 때(`UITouch.timestamp`)부터 SwiftUI 뗌 처리까지 — 느리다는 느낌을 잰다. 글자는 남기지 않는다.
enum SpaceKeyDiagnostics {
    enum Kind: Int, CaseIterable {
        case finger, pencil, other

        init(_ type: UITouch.TouchType) {
            switch type {
            case .direct: self = .finger
            case .pencil: self = .pencil
            default: self = .other
            }
        }

        var label: String {
            switch self {
            case .finger: return "손가락"
            case .pencil: return "펜슬"
            case .other: return "기타·모름"
            }
        }
    }

    enum Outcome: Equatable {
        /// SwiftUI 뗌 → 공백.
        case inserted
        /// 커서가 안 움직인 미끄러짐(옆으로 움직인 거리, pt) → 공백.
        case slipRescued(CGFloat)
        /// 커서를 옮김 → 공백 없음(정상).
        case cursorMoved
        /// 뗀 뒤 SwiftUI 가 안 옴 → 공백 없음.
        case dropped
        /// 사라진 누름에 SwiftUI 가 늦게 와 공백이 늦게 들어감.
        case late
        /// 조기 시작 없이 SwiftUI 만 받은 누름(터치 종류 모름). 끝 결과는 따로 센다.
        case swiftUIOnly
    }

    struct Counts: Equatable {
        var inserted = 0
        var slipRescued = 0
        var slipMaxPt: CGFloat = 0
        var cursorMoved = 0
        var dropped = 0
        var late = 0
        var swiftUIOnly = 0
        var endUnder50 = 0
        var end50to150 = 0
        var end150to300 = 0
        var endOver300 = 0
        var endMaxMs = 0.0

        var presses: Int { inserted + slipRescued + cursorMoved + dropped }
    }

    private(set) static var counts = [Counts](repeating: Counts(), count: Kind.allCases.count)
    /// 익스텐션만 센다(`EarlyTouchDiagnostics.startRecording`) — 앱 미리보기가 App Group 값을 덮지 않게.
    static var isRecording: () -> Bool = { EarlyTouchDiagnostics.isRecording }
    static var write: (String) -> Void = defaultWrite
    static let defaultWrite: (String) -> Void = { KeyboardSettings.shared.recordSpaceKeyDiagnostic($0) }
    static var now: () -> Date = Date.init
    static let writeInterval: TimeInterval = 2
    private(set) static var since: Date?
    private static var lastWrite: Date?
    private static var dirty = false

    static func record(_ kind: Kind, _ outcome: Outcome, releaseToEndMs: Double? = nil) {
        guard isRecording() else { return }
        if since == nil { since = now() }
        var c = counts[kind.rawValue]
        switch outcome {
        case .inserted: c.inserted += 1
        case .slipRescued(let dx):
            c.slipRescued += 1
            c.slipMaxPt = max(c.slipMaxPt, dx)
        case .cursorMoved: c.cursorMoved += 1
        case .dropped: c.dropped += 1
        case .late: c.late += 1
        case .swiftUIOnly: c.swiftUIOnly += 1
        }
        if let ms = releaseToEndMs, ms >= 0 {
            if ms < 50 { c.endUnder50 += 1 }
            else if ms < 150 { c.end50to150 += 1 }
            else if ms <= 300 { c.end150to300 += 1 }
            else { c.endOver300 += 1 }
            c.endMaxMs = max(c.endMaxMs, ms)
        }
        counts[kind.rawValue] = c
        dirty = true
        switch outcome {
        case .dropped, .late, .slipRescued: flush(force: true)
        default: flush()
        }
    }

    static func flush(force: Bool = false) {
        guard isRecording(), dirty else { return }
        let t = now()
        if !force, let last = lastWrite, t.timeIntervalSince(last) < writeInterval { return }
        lastWrite = t
        dirty = false
        write(line())
    }

    static func line() -> String {
        var parts: [String] = []
        if let since { parts.append("\(formatter.string(from: since)) 부터") }
        for kind in Kind.allCases {
            let c = counts[kind.rawValue]
            guard c != Counts() else { continue }
            var p = "\(kind.label) 누름 \(c.presses): 공백 \(c.inserted)"
            p += String(format: " · 미끄러짐 살림 %d (최대 %.0fpt)", c.slipRescued, c.slipMaxPt)
            p += " · 커서 이동 \(c.cursorMoved) · 사라짐 \(c.dropped) (그중 늦게 들어감 \(c.late))"
            if c.swiftUIOnly > 0 { p += " · 누름 시작 못 받음 \(c.swiftUIOnly)" }
            p += String(format: " · 뗌→처리 50ms 아래 %d, 50~150ms %d, 150~300ms %d, 300ms 넘음 %d, 최대 %.0fms",
                        c.endUnder50, c.end50to150, c.end150to300, c.endOver300, c.endMaxMs)
            parts.append(p)
        }
        return parts.joined(separator: " · ")
    }

    /// 테스트용.
    static func resetForTesting(recording: Bool) {
        isRecording = { recording }
        write = defaultWrite
        now = Date.init
        counts = [Counts](repeating: Counts(), count: Kind.allCases.count)
        since = nil
        lastWrite = nil
        dirty = false
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm:ss"
        return f
    }()
}

/// 스페이스바 누름 하나의 흐름 — 조기 시작 · SwiftUI 시작 · 뗌 · 버림을 짝지어 `SpaceKeyDiagnostics` 에 넘기고,
/// SwiftUI 뗌에서 공백을 넣을지 정한다. `SpaceKeyView` 가 `@State` 로 들고 있다(뷰 갱신 없음).
final class SpaceKeyTrace {
    private(set) var kind: SpaceKeyDiagnostics.Kind = .other
    private var releaseUptime: TimeInterval?
    private var swiftUIActive = false
    private var awaitingLate = false
    private var isLate = false
    /// 이번 누름에서 커서를 한 칸이라도 옮겼나 (거리 이동 · 양끝 연속 이동).
    var didMoveCursor = false
    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// 조기 터치가 누름을 받았다.
    func earlyPressed(touchType: UITouch.TouchType) {
        kind = SpaceKeyDiagnostics.Kind(touchType)
        releaseUptime = nil
        awaitingLate = false
        isLate = false
    }

    /// 조기 터치가 뗌을 받았다(`UITouch.timestamp`).
    func released(at uptime: TimeInterval) {
        releaseUptime = uptime
    }

    /// SwiftUI `onChanged` 마다. `wasPressed` = 그 전에 이미 눌린 상태였나(조기 시작이 먼저 받음).
    func swiftUIChanged(wasPressed: Bool) {
        guard !swiftUIActive else { return }
        swiftUIActive = true
        if awaitingLate {
            awaitingLate = false
            isLate = true
        } else if !wasPressed {
            kind = .other
            releaseUptime = nil
            SpaceKeyDiagnostics.record(.other, .swiftUIOnly)
        }
    }

    /// SwiftUI `onEnded`. 공백을 넣을지 돌려준다 — 끌었어도 커서가 한 칸도 안 움직였으면 넣는다
    /// (예전엔 8~12pt 미끄러짐에서 공백도 커서 이동도 없이 사라졌다).
    func swiftUIEnded(didDrag: Bool, translationX: CGFloat) -> Bool {
        defer {
            swiftUIActive = false
            didMoveCursor = false
            isLate = false
            releaseUptime = nil
        }
        let ms = releaseUptime.map { (uptime() - $0) * 1000 }
        let outcome: SpaceKeyDiagnostics.Outcome
        let insert: Bool
        if didDrag && didMoveCursor {
            outcome = .cursorMoved
            insert = false
        } else {
            insert = true
            if isLate { outcome = .late }
            else if didDrag { outcome = .slipRescued(abs(translationX)) }
            else { outcome = .inserted }
        }
        SpaceKeyDiagnostics.record(kind, outcome, releaseToEndMs: ms)
        return insert
    }

    /// 뗀 뒤 0.3초에도 SwiftUI 가 안 왔다 — 공백 없이 정리됐다.
    func unhandledRelease() {
        swiftUIActive = false
        didMoveCursor = false
        awaitingLate = true
        SpaceKeyDiagnostics.record(kind, .dropped)
    }
}

/// 호스팅 뷰에 붙이는 조기 터치 인식기. 인식(.began)하지 않고 터치만 관찰한다.
final class EarlyTouchRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    let registry = EarlyTouchRegistry()
    private var tracked: [ObjectIdentifier: (target: EarlyTouchTarget, start: CGPoint)] = [:]

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // Set 은 순서가 없다 — 두 엄지가 한 이벤트에 같이 오면 먼저 닿은 키부터 시작한다.
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            TouchLatencyProbe.touchBegan(touch, in: view)
            let point = touch.location(in: nil)
            let lookup = registry.lookup(atWindowPoint: point)
            if let view {
                EarlyTouchDiagnostics.touchBegan(at: touch.location(in: view), height: view.bounds.height,
                                                 timestamp: touch.timestamp, lookup: lookup)
            }
            guard let target = lookup.target else { continue }
            tracked[ObjectIdentifier(touch)] = (target, point)
            target.press(atWindowPoint: point, touchType: touch.type, timestamp: touch.timestamp)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            guard let entry = tracked[ObjectIdentifier(touch)] else { continue }
            let p = touch.location(in: nil)
            entry.target.move(translation: CGSize(width: p.x - entry.start.x, height: p.y - entry.start.y))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
    }

    private func finish(_ touches: Set<UITouch>) {
        for touch in touches {
            tracked.removeValue(forKey: ObjectIdentifier(touch))?.target.release(timestamp: touch.timestamp)
        }
        if tracked.isEmpty {
            state = .failed
            EarlyTouchDiagnostics.flush()
        }
    }

    override func reset() {
        super.reset()
        // `.failed` 로 끝난 뒤 불린다. 남은 추적(이론상 없음)도 정리해 새 터치와 섞이지 않게 한다.
        for entry in tracked.values { entry.target.release() }
        tracked.removeAll()
    }
}

// MARK: - SwiftUI 연결

private struct EarlyTouchRegistryKey: EnvironmentKey {
    static let defaultValue: EarlyTouchRegistry? = nil
}

extension EnvironmentValues {
    /// 이 키보드의 인식기가 보는 목록. 인식기가 없는 곳(메인 앱 미리보기)은 nil — 등록하지 않는다.
    var earlyTouchRegistry: EarlyTouchRegistry? {
        get { self[EarlyTouchRegistryKey.self] }
        set { self[EarlyTouchRegistryKey.self] = newValue }
    }
}

private struct EarlyPressModifier: ViewModifier {
    let onPress: (CGPoint) -> Void
    let onMove: (CGSize) -> Void
    let isStillPressed: () -> Bool
    let onUnhandledRelease: () -> Void
    let onPressTouch: ((UITouch.TouchType, TimeInterval) -> Void)?
    let onReleaseTouch: ((TimeInterval) -> Void)?
    @Environment(\.earlyTouchRegistry) private var registry
    @State private var target = EarlyTouchTarget()

    func body(content: Content) -> some View {
        // 콜백은 매 렌더 최신 값으로 — 키 내용이 바뀌어도(한/영·페이지 전환) 이전 키의
        // 클로저가 남지 않게 한다. 클래스 필드 대입이라 뷰 갱신을 일으키지 않는다.
        let _ = target.onPress = onPress
        let _ = target.onMove = onMove
        let _ = target.isStillPressed = isStillPressed
        let _ = target.onUnhandledRelease = onUnhandledRelease
        let _ = target.onPressTouch = onPressTouch
        let _ = target.onReleaseTouch = onReleaseTouch
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { target.windowFrame = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("keyboardPreview")) } action: { target.previewFrame = $0 }
            .onAppear { registry?.add(target) }
            .onDisappear { registry?.remove(target) }
    }
}

extension View {
    /// SwiftUI 제스처보다 먼저(~20ms) "누름 시작" 을 받는다. 자세한 이유는 `EarlyTouch.swift` 머리말.
    /// - Parameters:
    ///   - onPress: 누른 지점(`keyboardPreview` 좌표). SwiftUI 첫 `onChanged` 의 시작 처리를 여기서 한다.
    ///   - onMove: 누른 지점부터의 이동량(창 좌표).
    ///   - isStillPressed: 뗀 뒤 0.3초에 아직 눌린 상태인지 = SwiftUI 가 처리하지 않았는지.
    ///   - onUnhandledRelease: 그 경우의 뒷정리(입력 확정 없이).
    ///   - onPressTouch: 누른 터치의 종류 · 때 (`onPress` 바로 앞). 진단용.
    ///   - onReleaseTouch: 뗀 때. 진단용.
    func earlyPress(onPress: @escaping (CGPoint) -> Void,
                    onMove: @escaping (CGSize) -> Void = { _ in },
                    isStillPressed: @escaping () -> Bool,
                    onUnhandledRelease: @escaping () -> Void,
                    onPressTouch: ((UITouch.TouchType, TimeInterval) -> Void)? = nil,
                    onReleaseTouch: ((TimeInterval) -> Void)? = nil) -> some View {
        modifier(EarlyPressModifier(onPress: onPress, onMove: onMove,
                                    isStillPressed: isStillPressed,
                                    onUnhandledRelease: onUnhandledRelease,
                                    onPressTouch: onPressTouch,
                                    onReleaseTouch: onReleaseTouch))
    }
}

// MARK: - 계측 (개발자 리포트)

/// 누름 시작부터의 경과를 `GestureDebugLog` 에 남긴다. 실기기 판정용:
/// 하단 행도 "조기 시작"·"롱프레스 팝업"·"백스페이스" 가 위쪽 행과 같은 시각이어야 한다.
enum TouchLatencyProbe {
    /// 기본 꺼짐 — 켜면 누를 때마다 App Group 에 2~3줄을 쓴다. 지연 재조사 때만 true 로
    /// 빌드해 실기기에 올리고 개발자 리포트를 받는다(2026-09-30 판정에 쓴 계측).
    static var isEnabled = false

    /// `UITouch.timestamp` 와 같은 시계(시스템 업타임, 초).
    private static var touchTimestamp: TimeInterval?
    private static var arrivalMs: Double = 0
    private static var y: CGFloat = 0
    private static var height: CGFloat = 0
    private static var recognitionLogged = true

    static func touchBegan(_ touch: UITouch, in view: UIView?) {
        guard isEnabled else { return }
        touchTimestamp = touch.timestamp
        arrivalMs = (ProcessInfo.processInfo.systemUptime - touch.timestamp) * 1000
        y = touch.location(in: view).y
        height = view?.bounds.height ?? 0
        recognitionLogged = false
    }

    private static func elapsedMs() -> Double? {
        guard let t = touchTimestamp else { return nil }
        return (ProcessInfo.processInfo.systemUptime - t) * 1000
    }

    /// SwiftUI 첫 `onChanged` 에서 부른다. 터치당 한 번만 기록한다.
    static func recordRecognition(label: String) {
        guard !recognitionLogged, let total = elapsedMs() else { return }
        recognitionLogged = true
        GestureDebugLog.appendLine(String(
            format: "[터치지연] %@ y=%.0f/%.0f 도착 %.0fms SwiftUI %.0fms",
            label, y, height, arrivalMs, total))
    }

    /// 조기 시작·롱프레스 팝업·백스페이스 시작 등 사건 시각.
    static func event(_ name: String) {
        guard let total = elapsedMs() else { return }
        GestureDebugLog.appendLine(String(format: "[터치지연] %@ y=%.0f %.0fms", name, y, total))
    }
}
