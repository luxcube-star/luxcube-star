import SwiftUI

// MARK: - 누를 때 모음 구역 보기 (새모아 개선 방안 14번, 2026-11-27 사용자 「구현해」)
//
// 2026-12-25 사용자 결정 11 · 21: 보일 모음(ㅏ ㅓ ㅗ ㅜ ㅣ ㅡ)을 모음마다 켜고 끈다(처음 값 ㅣ · ㅜ · ㅓ).
// 칸마다 그 칸이 실제로 내는 모음으로 그린다 — 방향별 모음 매핑에서 ↖ = ㅓ 로 바꾸면 ↖ 칸도 ㅓ 구역.
//
// 자음 키를 누르는 동안 누른 자리를 가운데로 고른 모음 구역(처음 값 ㅣ · ㅜ · ㅓ)을 반투명 부채꼴로 그린다(반지름 = 키 폭 × 설정 배율).
// 셋이 헷갈려 오타가 난다는 사용자 제보에서 나왔다(2026-11-13 정함 — 기본 끔 · 원은 키 두 개 폭쯤 ·
// 손 떼면 사라짐 · 모음 키 · 영문 · 숫자 키 제외 · 4방향 전용 모드는 ㅜ · ㅓ 만).
// 구역은 분석기와 **같은 식**으로 만든다 — 방향 설정 · 전체 회전 · 세로 줄 보정 · 그 줄의 ㅣ 폭 보정 ·
// 그 키의 버릇 각도(`GestureAnalyzer.effectiveSectors` · `effectiveRotationOffset`). 앱의
// `DirectionPieChart.keySlices` 와도 같은 식이다 — 한쪽을 바꾸면 같이 바꿀 것.
// 누름 시작은 조기 터치 경로(`EarlyTouch.swift`)로 오므로 아래쪽 줄도 바로 뜬다.

/// 누른 자음 키의 구역을 그릴 재료. `KeyboardViewModel.gestureStarted` 가 설정이 켜져 있고
/// 한글 자음 키일 때만 채운다.
struct VowelZoneInfo: Equatable {
    var columnId: Int
    var habitRotation: Double
}

enum VowelZoneGeometry {
    struct Zone: Equatable {
        /// 수학 각도(0° = 오른쪽, 반시계).
        var start: Double
        var end: Double
        var vowel: String
    }

    /// 고를 수 있는 모음(단독 한 획으로 나오는 여섯) — 설정 화면 · 저장 글자 차례도 이것.
    static let selectableVowels: [String] = ["ㅏ", "ㅓ", "ㅗ", "ㅜ", "ㅣ", "ㅡ"]
    /// 처음 값 = ㅣ · ㅜ · ㅓ (개선 방안 14번 처음 모양 그대로, 사용자 결정 2026-12-25 11 · 21).
    static let defaultShownVowels: Set<String> = ["ㅣ", "ㅜ", "ㅓ"]

    /// 저장 글자("ㅓㅜㅣ") → 모음 집합. 모르는 글자는 버린다. 빈 글자 = 하나도 안 보임.
    static func shownVowels(fromStored text: String) -> Set<String> {
        Set(text.map(String.init).filter { selectableVowels.contains($0) })
    }

    /// 모음 집합 → 저장 글자(`selectableVowels` 차례, 모르는 것은 뺌).
    static func storedText(for vowels: Set<String>) -> String {
        selectableVowels.filter { vowels.contains($0) }.joined()
    }

    /// 대각선 칸이 단독 한 획으로 내는 모음 — `VowelResolver.resolve` 와 같은 규칙:
    /// vowelX 는 `resolveDirectDiagonal` 이 그 모음을, normalize* 는 `normalizeFirstStroke` 가 카디널로 접어
    /// 트라이의 단독 ↑ㅗ ↓ㅜ ←ㅓ →ㅏ 를, 비활성은 `matchExcludingDisabledDiagonal` 이 단독 획을 버려 없음.
    static func vowel(for mapping: DiagonalMapping) -> String? {
        switch mapping {
        case .vowelI: return "ㅣ"
        case .vowelEu: return "ㅡ"
        case .vowelO, .normalizeUp: return "ㅗ"
        case .vowelU, .normalizeDown: return "ㅜ"
        case .vowelA, .normalizeRight: return "ㅏ"
        case .vowelEo, .normalizeLeft: return "ㅓ"
        case .disabled: return nil
        }
    }

    /// 보여 줄 구역 — 칸마다 그 칸이 **실제로 내는 모음**(→ㅏ ↑ㅗ ←ㅓ ↓ㅜ, 대각선은 방향별 모음 매핑)을 매기고
    /// `shownVowels` 에 든 것만 돌려준다. 같은 모음 칸이 이웃하면 하나로 합친다(↘ = ㅏ 면 → 와 ↘ 가 한 부채꼴).
    /// 처음 값(ㅣ ㅜ ㅓ)과 기본 매핑이면 예전 그림(← ㅓ · ↓ ㅜ · ㅣ 로 매핑된 ↗ ↖)과 같다.
    static func zones(settings: GestureSettings, info: VowelZoneInfo,
                      shownVowels: Set<String> = defaultShownVowels) -> [Zone] {
        guard !shownVowels.isEmpty else { return [] }
        let profile = settings.swipeProfile
        let rotation = settings.recognizerRotationOffset(forColumn: info.columnId) + info.habitRotation
        if profile.fourWayMode {
            // 4방향 전용: 90° 네 칸(→ ㅏ · ↑ ㅗ · ← ㅓ · ↓ ㅜ). 대각선이 없어 ㅣ · ㅡ 는 안 그린다.
            let cardinals: [(center: Double, vowel: String)] = [(0, "ㅏ"), (90, "ㅗ"), (180, "ㅓ"), (270, "ㅜ")]
            return cardinals.filter { shownVowels.contains($0.vowel) }.map {
                Zone(start: $0.center - 45 + rotation, end: $0.center + 45 + rotation, vowel: $0.vowel)
            }
        }
        var sectors = profile.sectors
        if info.columnId > 0 {
            sectors = sectors.applyingDiagonalDeltas(
                iDelta: settings.verticalIWidthDelta(forColumn: info.columnId),
                euDelta: settings.horizontalEuWidthDelta(forColumn: info.columnId))
        }
        // DirectionSector 순서: → ↗ ↑ ↖ ← ↙ ↓ ↘
        let vowels: [String?] = [
            "ㅏ", vowel(for: profile.upRightMapping), "ㅗ", vowel(for: profile.upLeftMapping),
            "ㅓ", vowel(for: profile.downLeftMapping), "ㅜ", vowel(for: profile.downRightMapping),
        ]
        var result: [Zone] = []
        for (index, vowel) in vowels.enumerated() {
            guard let vowel, index < sectors.count else { continue }
            let s = sectors[index]
            let start = s.centerAngle - s.rightHalfWidth + rotation
            let end = s.centerAngle + s.leftHalfWidth + rotation
            guard end - start > 0.5 else { continue }   // 6방향 프리셋에서 끈 대각선(폭 0)
            // 켠 모음만 남기기 전에 합친다 — 같은 모음 칸이 이웃하면(겹치거나 0.5° 안) 한 부채꼴.
            if let last = result.last, last.vowel == vowel, start <= last.end + 0.5 {
                result[result.count - 1].end = max(last.end, end)
            } else {
                result.append(Zone(start: start, end: end, vowel: vowel))
            }
        }
        // 한 바퀴 이음: 마지막 칸(↘)과 첫 칸(→)이 같은 모음이고 이어지면 합친다.
        if result.count >= 2, let first = result.first, let last = result.last,
           first.vowel == last.vowel, first.start + 360 <= last.end + 0.5 {
            result[result.count - 1].end = max(last.end, first.end + 360)
            result.removeFirst()
        }
        return result.filter { shownVowels.contains($0.vowel) }
    }

    /// 반지름 배율(키 몇 칸) — 설정 슬라이더 범위 · 기본값. 처음엔 1칸 고정이었는데 손가락에 가려 작다는
    /// 사용자 제보로 고르게 했다(2026-11-27 1다 · 2가).
    static let radiusScaleRange: ClosedRange<Double> = 1.0...3.0
    static let radiusScaleStep: Double = 0.5
    static let defaultRadiusScale: Double = 2.0

    /// 부채꼴 반지름 = 키 한 칸 폭 × 배율(범위 밖·NaN 은 잘라 씀).
    static func radius(keyWidth: CGFloat, scale: Double = defaultRadiusScale) -> CGFloat {
        let s = scale.isFinite ? min(max(scale, radiusScaleRange.lowerBound), radiusScaleRange.upperBound)
                               : defaultRadiusScale
        return max(keyWidth, 30) * CGFloat(s)
    }
}

/// 구역 보기 진단 (새모아 2026-11-28). 실기기에서 앱 스위치는 켜짐인데 키보드는 꺼짐을 들고 있어 구역이 안 뜨다가,
/// 앱에서 껐다 켜자 돌아왔다. 키보드가 **들고 있던 값**과 누른 순간 **저장소에서 바로 읽은 값**을 견준다 —
/// 어긋나면 다시 읽기를 놓친 것, 둘 다 꺼짐이면 저장소가 낡은 값을 준 것. 글자는 담지 않는다.
struct VowelZoneDiagnostics {
    let since: Date
    private(set) var presses = 0
    private(set) var shown = 0
    private(set) var mismatches = 0
    private(set) var lastMismatchAt: Date?
    private(set) var lastHeld: Bool?
    /// 마지막 누름 때 저장소 값. 값이 없으면 nil(기본 꺼짐으로 침).
    private(set) var lastStored: Bool?

    init(since: Date = Date()) { self.since = since }

    /// 한글 자음 키 누름 하나. 어긋났으면 true.
    @discardableResult
    mutating func recordPress(held: Bool, stored: Bool?, at date: Date = Date()) -> Bool {
        presses += 1
        if held { shown += 1 }
        lastHeld = held
        lastStored = stored
        let mismatch = (stored ?? false) != held
        if mismatch {
            mismatches += 1
            lastMismatchAt = date
        }
        return mismatch
    }

    func line(lastLoad: (at: Date, reason: String, vowelZone: Bool)?, notices: Int, dropped: Int) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm:ss"
        let t = DateFormatter()
        t.dateFormat = "HH:mm:ss"
        func onOff(_ v: Bool?) -> String { v.map { $0 ? "켜짐" : "꺼짐" } ?? "-" }
        var parts = ["\(f.string(from: since)) 부터", "자음 누름 \(presses)", "구역 띄움 \(shown)"]
        // 타입을 단계마다 드러낸다 — 한 식으로 묶으면 CI 컴파일러가 타입 추론 시간 초과(EarlyTouch.swift 와 같은 까닭).
        let storedText: String = presses == 0 ? "-" : (lastStored == nil ? "없음" : onOff(lastStored))
        parts.append("마지막 누름 때 키보드 값 \(onOff(lastHeld)) · 저장소 값 \(storedText)")
        var mismatchText = "어긋남 \(mismatches)"
        if let lastMismatchAt { mismatchText += " (마지막 \(t.string(from: lastMismatchAt)))" }
        parts.append(mismatchText)
        if let lastLoad {
            parts.append("설정 다시 읽음 \(f.string(from: lastLoad.at)) \(lastLoad.reason) · 그때 읽은 값 \(onOff(lastLoad.vowelZone))")
        } else {
            parts.append("설정 다시 읽음 -")
        }
        parts.append("앱 알림 받음 \(notices) · 겹쳐 버림 \(dropped)")
        return parts.joined(separator: " · ")
    }
}

struct VowelZoneOverlayView: View {
    let center: CGPoint
    let zones: [VowelZoneGeometry.Zone]
    let radius: CGFloat

    /// 앱 긋기 테스트 원그림(`DirectionPieChart.vowelColors`)과 같은 색.
    private static let colors: [String: Color] = [
        "ㅏ": Color(red: 0.70, green: 0.82, blue: 1.0),
        "ㅓ": Color(red: 1.0, green: 0.75, blue: 0.75),
        "ㅗ": Color(red: 1.0, green: 0.85, blue: 0.65),
        "ㅜ": Color(red: 0.70, green: 0.92, blue: 0.78),
        "ㅣ": Color(red: 0.72, green: 0.92, blue: 0.98),
        "ㅡ": Color(red: 0.85, green: 0.78, blue: 0.95),
    ]

    var body: some View {
        ZStack {
            // 부채꼴은 Canvas 가 아니라 도형(Shape)으로 그린다 — 아이패드 미니 키보드(iPadOS 27.2.1)에서
            // Canvas 칠하기만 안 그려지고 같은 뷰의 글자는 그려졌다(2026-11-28 사진 판독, 까닭 모름).
            // 키 바탕(RoundedRectangle)과 같은 길이다.
            ForEach(Array(zones.enumerated()), id: \.offset) { _, zone in
                let color = Self.colors[zone.vowel] ?? .gray
                let sector = VowelZoneSector(center: center, radius: radius,
                                             startDeg: zone.start, endDeg: zone.end)
                sector.fill(color.opacity(0.45))
                sector.stroke(color.opacity(0.9), lineWidth: 1)
            }
            ForEach(Array(zones.enumerated()), id: \.offset) { _, zone in
                let mid = (zone.start + zone.end) / 2 * .pi / 180
                Text(zone.vowel)
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundColor(.black.opacity(0.75))
                    .position(x: center.x + radius * 0.68 * CGFloat(cos(mid)),
                              y: center.y - radius * 0.68 * CGFloat(sin(mid)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// 누른 자리를 가운데로 한 부채꼴 하나. 각도는 수학 방향(도) — 화면은 y 를 뒤집는다.
struct VowelZoneSector: Shape {
    let center: CGPoint
    let radius: CGFloat
    let startDeg: Double
    let endDeg: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: center)
        let steps = 24
        for step in 0...steps {
            let deg = startDeg + (endDeg - startDeg) * Double(step) / Double(steps)
            let rad = deg * .pi / 180
            path.addLine(to: CGPoint(x: center.x + radius * CGFloat(cos(rad)),
                                     y: center.y - radius * CGFloat(sin(rad))))
        }
        path.closeSubpath()
        return path
    }
}
