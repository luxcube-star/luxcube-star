import Foundation

/// 「멈추면 저절로 띄기」 가 왜 됐다 안 됐다 하는지 숫자로 본다 — 개발자 리포트 「저절로 띄기」 줄
/// (새모아 2026-12-23, 사용자 결정 112 · 제보 「됐다 안 됐다 한다」).
///
/// 예약 시도마다 안 한 까닭 · 예약됨 · 키 눌러 취소 · 그 밖에 취소(다른 입력 · 키보드 내려감) · 실제로 띄움을 센다.
/// 까닭은 `KeyboardViewModel` 의 가드를 그 차례 그대로 나눈 것 — 예약할 때(`scheduleAutoSpace`)와 1초 뒤 띄울 때
/// (`insertAutoSpaceIfAppropriate`) 따로 센다. **친 글자는 담지 않는다 — 숫자만.**
/// 쓰기는 `SpaceKeyDiagnostics` 와 같다: 익스텐션만 세고(앱 미리보기 · 테스트가 App Group 값을 덮지 않게), 2초 간격.
enum AutoSpaceDiagnostics {
    /// 안 한 까닭 — 가드 차례 그대로.
    enum Reason: Int, CaseIterable {
        case preview, notKorean, pausedByBackspace, settingOff, hostBlocked, dotComposing, lastNotHangul, textAfterCursor

        var label: String {
            switch self {
            case .preview: return "미리보기"
            case .notKorean: return "한글 모드 아님"
            case .pausedByBackspace: return "백스페이스 뒤 멈춤"
            case .settingOff: return "설정 꺼짐"
            case .hostBlocked: return "입력란 막음"
            case .dotComposing: return "ㆍ 조합 중"
            case .lastNotHangul: return "맨 끝 한글 아님"
            case .textAfterCursor: return "커서 뒤 같은 줄 글"
            }
        }
    }

    enum Stage { case schedule, fire }

    enum CancelCause {
        /// 키를 누르는 순간(`keyPressFeedback` · `layerSwitchPressFeedback`).
        case keyPress
        /// 다른 입력 · 키보드 내려감 등.
        case other
        /// 새 글자로 다시 예약하며 앞 예약을 버림(키 누름 없이 온 입력).
        case rescheduled
    }

    struct Counts: Equatable {
        var scheduled = 0
        var inserted = 0
        var cancelledByKey = 0
        var cancelledOther = 0
        var rescheduled = 0
        var skippedAtSchedule = [Int](repeating: 0, count: Reason.allCases.count)
        var skippedAtFire = [Int](repeating: 0, count: Reason.allCases.count)

        var attempts: Int { scheduled + skippedAtSchedule.reduce(0, +) }
    }

    private(set) static var counts = Counts()
    /// 익스텐션만 센다(`EarlyTouchDiagnostics.startRecording`) — 앱 미리보기가 App Group 값을 덮지 않게.
    static var isRecording: () -> Bool = { EarlyTouchDiagnostics.isRecording }
    static var write: (String) -> Void = defaultWrite
    static let defaultWrite: (String) -> Void = { KeyboardSettings.shared.recordAutoSpaceDiagnostic($0) }
    static var now: () -> Date = Date.init
    static let writeInterval: TimeInterval = 2
    private(set) static var since: Date?
    private static var lastWrite: Date?
    private static var dirty = false

    static func skipped(_ reason: Reason, at stage: Stage) {
        guard begin() else { return }
        switch stage {
        case .schedule: counts.skippedAtSchedule[reason.rawValue] += 1
        case .fire: counts.skippedAtFire[reason.rawValue] += 1
        }
        finish(force: stage == .fire)
    }

    static func scheduled() {
        guard begin() else { return }
        counts.scheduled += 1
        finish(force: false)
    }

    static func cancelled(_ cause: CancelCause) {
        guard begin() else { return }
        switch cause {
        case .keyPress: counts.cancelledByKey += 1
        case .other: counts.cancelledOther += 1
        case .rescheduled: counts.rescheduled += 1
        }
        finish(force: false)
    }

    static func inserted() {
        guard begin() else { return }
        counts.inserted += 1
        finish(force: true)
    }

    private static func begin() -> Bool {
        guard isRecording() else { return false }
        if since == nil { since = now() }
        return true
    }

    private static func finish(force: Bool) {
        dirty = true
        flush(force: force)
    }

    static func flush(force: Bool = false) {
        guard isRecording(), dirty else { return }
        let t = now()
        if !force, let last = lastWrite, t.timeIntervalSince(last) < writeInterval { return }
        lastWrite = t
        dirty = false
        write(line())
    }

    /// 예: `12/23 10:00:00 부터 · 시도 120 · 예약 90 · 띄움 40 · 키 눌러 취소 45 · 그 밖에 취소 5 · 다시 예약 0 ·
    /// 안 함: 미리보기 0, 한글 모드 아님 3, 백스페이스 뒤 멈춤 25 (띄울 때 0), …` — 까닭 뒤 괄호는 1초 뒤 띄울 때 막힌 수.
    static func line() -> String {
        let c = counts
        var parts: [String] = []
        if let since { parts.append("\(formatter.string(from: since)) 부터") }
        parts.append("시도 \(c.attempts) · 예약 \(c.scheduled) · 띄움 \(c.inserted)")
        parts.append("키 눌러 취소 \(c.cancelledByKey) · 그 밖에 취소 \(c.cancelledOther) · 다시 예약 \(c.rescheduled)")
        let reasons: [String] = Reason.allCases.map { reason in
            let atSchedule: Int = c.skippedAtSchedule[reason.rawValue]
            let atFire: Int = c.skippedAtFire[reason.rawValue]
            var text = "\(reason.label) \(atSchedule + atFire)"
            if atFire > 0 { text += " (띄울 때 \(atFire))" }
            return text
        }
        parts.append("안 함: " + reasons.joined(separator: ", "))
        return parts.joined(separator: " · ")
    }

    /// 테스트용.
    static func resetForTesting(recording: Bool) {
        isRecording = { recording }
        write = defaultWrite
        now = Date.init
        counts = Counts()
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
