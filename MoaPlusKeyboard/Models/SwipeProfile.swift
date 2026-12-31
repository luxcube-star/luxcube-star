import Foundation
import CoreGraphics

/// Swipe angle preset mode
enum SwipeMode: String, Codable, CaseIterable {
    case right    // Right-hand optimized
    case left     // Left-hand optimized
    case both     // Bimanual (symmetric 45° sectors)
    case custom   // User-defined angles
    /// 6방향 60° 균등 (사용자 메일 제안). ↗ㅣ ↙ㅡ 만 남기고 ↖ ↘ 를 끈다.
    /// ⚠️ 새 rawValue 는 이전 빌드에서 디코딩되지 않는다 — 다운그레이드 시
    /// `SwipeProfile` 디코딩이 실패해 긋기 설정이 기본값으로 돌아간다.
    case sixWayRight
    /// 6방향 60° 균등, 좌우 거울상. ↖ㅣ ↘ㅡ 만 남기고 ↗ ↙ 를 끈다.
    case sixWayLeft
    /// 6방향 (↖ㅗ ↘ㅜ) — 새모아 2026-11-28 사용자 결정. 구역은 `sixWayRight` 그대로에
    /// 프리셋 회전 15°(`presetRotation`)를 더해 ㅏ 330~30 · ㅣ 30~90 · ㅗ 90~150 · ㅓ 150~210 ·
    /// ㅡ 210~270 · ㅜ 270~330. 섹터 중심을 45° 격자 밖으로 옮기면 분류기 STEP1/2 가 깨지므로 회전으로 만든다.
    case sixWayRightTilted
}

/// Swipe length threshold
enum SwipeLength: String, Codable, CaseIterable {
    case short
    case normal
    case long

    /// Fraction of the current center-key width that the finger must
    /// travel before a swipe direction is recorded. Calibrated so that
    /// on a 50pt center-key (≈ iPhone 17 Pro Korean layout) the values
    /// reproduce the legacy absolute thresholds 12 / 20 / 30 pt; on a
    /// smaller iPhone SE (~38pt center key) the thresholds shrink
    /// proportionally, and on iPhone Pro Max (~60pt) they grow.
    private var keyWidthRatio: CGFloat {
        switch self {
        case .short:  return 0.24
        case .normal: return 0.40
        case .long:   return 0.60
        }
    }

    /// Effective swipe threshold for the current device's keyboard
    /// geometry. Pass the live center-key width — the GestureAnalyzer
    /// already owns this value via `keyWidth`.
    func threshold(keyWidth: CGFloat) -> CGFloat {
        // Guard against zero / negative widths from view layout that
        // hasn't run yet. Falls back to the legacy 50pt-equivalent so
        // unit tests and pre-layout invocations stay deterministic.
        let width = keyWidth > 0 ? keyWidth : 50
        return width * keyWidthRatio
    }

    var displayName: String {
        switch self {
        case .short:  return "짧게"
        case .normal: return "보통"
        case .long:   return "길게"
        }
    }
}

/// What a diagonal direction should resolve to
enum DiagonalMapping: String, Codable, CaseIterable {
    case normalizeUp    // ↖/↗ → treated as ↑
    case normalizeDown  // ↙/↘ → treated as ↓
    case normalizeLeft  // ↖/↙ → treated as ←
    case normalizeRight // ↗/↘ → treated as →
    case vowelI         // ↗ → ㅣ (default for upRight)
    case vowelEu        // ↘ → ㅡ (default for downRight)
    case vowelO         // → ㅗ
    case vowelU         // → ㅜ
    case vowelA         // → ㅏ
    case vowelEo        // → ㅓ
    case disabled       // No vowel output

    var displayName: String {
        switch self {
        case .normalizeUp:    return "↑ 정규화 (ㅗ)"
        case .normalizeDown:  return "↓ 정규화 (ㅜ)"
        case .normalizeLeft:  return "← 정규화 (ㅓ)"
        case .normalizeRight: return "→ 정규화 (ㅏ)"
        case .vowelI:         return "ㅣ"
        case .vowelEu:        return "ㅡ"
        case .vowelO:         return "ㅗ"
        case .vowelU:         return "ㅜ"
        case .vowelA:         return "ㅏ"
        case .vowelEo:        return "ㅓ"
        case .disabled:       return "비활성"
        }
    }
}

/// Per-direction sector configuration
struct DirectionSector: Codable, Equatable {
    /// Center angle of this sector in degrees (0=right, 90=up, 180=left, 270=down)
    var centerAngle: Double
    /// Half-width of sector in degrees (sector spans centerAngle ± halfWidth).
    /// Retained as the symmetric base used by the four-way path and the
    /// legacy visualisation; per-side recognition reads `leftHalfWidth` /
    /// `rightHalfWidth`.
    ///
    /// Assigning `halfWidth` resets both sides to that symmetric value (so any
    /// existing `sector.halfWidth = x` call site keeps recognising the same
    /// way it always did). To make a side independent, assign the side
    /// *after* `halfWidth`.
    var halfWidth: Double = 22.5 { // Default: 45° total
        didSet {
            leftHalfWidth = halfWidth
            rightHalfWidth = halfWidth
        }
    }

    /// Independent half-width on the CCW (left, increasing-angle) side of the
    /// center. Default equals `halfWidth` → symmetric, identical to legacy.
    var leftHalfWidth: Double = 22.5
    /// Independent half-width on the CW (right, decreasing-angle) side of the
    /// center. Default equals `halfWidth` → symmetric, identical to legacy.
    var rightHalfWidth: Double = 22.5

    var startAngle: Double { centerAngle - halfWidth }
    var endAngle: Double { centerAngle + halfWidth }

    /// Memberwise initialiser is preserved (a custom `init(from:)` is provided
    /// in an extension so older JSON without per-side fields stays decodable).
    init(centerAngle: Double,
         halfWidth: Double = 22.5,
         leftHalfWidth: Double? = nil,
         rightHalfWidth: Double? = nil) {
        self.centerAngle = centerAngle
        self.halfWidth = halfWidth
        self.leftHalfWidth = leftHalfWidth ?? halfWidth
        self.rightHalfWidth = rightHalfWidth ?? halfWidth
    }
}

// MARK: - Forward-compatible decoding (DirectionSector)
//
// `leftHalfWidth` / `rightHalfWidth` are decoded with `decodeIfPresent` and
// fall back to `halfWidth`, so older persisted JSON (which only has
// `centerAngle` + `halfWidth`) decodes as a symmetric sector — bit-for-bit the
// same recognition as before per-side widths existed.
extension DirectionSector {
    private enum CodingKeys: String, CodingKey {
        case centerAngle, halfWidth, leftHalfWidth, rightHalfWidth
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let center = try c.decode(Double.self, forKey: .centerAngle)
        let half = try c.decodeIfPresent(Double.self, forKey: .halfWidth) ?? 22.5
        let left = try c.decodeIfPresent(Double.self, forKey: .leftHalfWidth) ?? half
        let right = try c.decodeIfPresent(Double.self, forKey: .rightHalfWidth) ?? half
        self.init(centerAngle: center, halfWidth: half,
                  leftHalfWidth: left, rightHalfWidth: right)
    }
}

/// Swipe profile containing angle and length settings
struct SwipeProfile: Codable, Equatable {
    var mode: SwipeMode = .both
    var swipeLength: SwipeLength = .normal

    /// 8 direction sectors (order: →, ↗, ↑, ↖, ←, ↙, ↓, ↘)
    var sectors: [DirectionSector] = DirectionSector.defaultSectors

    /// Diagonal direction mappings (default: both diagonals → ㅣ/ㅡ)
    var upLeftMapping: DiagonalMapping = .vowelI            // ↖ → ㅣ
    var upRightMapping: DiagonalMapping = .vowelI           // ↗ → ㅣ
    var downLeftMapping: DiagonalMapping = .vowelEu          // ↙ → ㅡ
    var downRightMapping: DiagonalMapping = .vowelEu         // ↘ → ㅡ

    /// When `true`, only the four cardinal directions (↑↓←→) are recognised.
    /// Each cardinal claims a full 90° quadrant (±45°) and the diagonals are
    /// disabled entirely. Resolves the "ㅗ/ㅜ 각도를 넓혀도 적용 안 됨" report:
    /// in 8-way mode the diagonal-first priority in `GestureDirection.from`
    /// caps how far a cardinal can effectively widen, so users who want a
    /// diagonal-free layout get cardinals auto-balanced to 90° here instead
    /// of fighting per-sector sliders. Default `false` keeps 8-way behaviour.
    var fourWayMode: Bool = false

    /// Global axis rotation in degrees applied to the entire sector ring
    /// (math convention: positive rotates sectors counter-clockwise). This is
    /// a separate axis from per-column `rotationOffsetDeg`; the two are summed
    /// when computing the effective rotation. Default `0` keeps legacy
    /// behaviour. Range ±20° is enforced by the UI.
    var axisRotation: Double = 0

    /// 인식기가 실제로 쓰는 전체 회전 (이슈 #42). 4방향 전용 모드는 설정 화면이
    /// "각도·방향 설정은 적용되지 않습니다" 라고 안내하고 전체 회전 슬라이더를 끄므로,
    /// 저장된 `axisRotation` 과 무관하게 0 이다 — 슬라이더를 돌려 둔 채 4방향을
    /// 켠 사용자의 사분면이 보이지 않는 값만큼 기울어 있던 문제. 열별 회전(세로
    /// 라인별 보정)은 4방향에서도 켜진 채 남는 별도 설정이라 여기 들어가지 않는다.
    /// 인식기와 긋기 실시간 테스트는 열별 회전까지 더한
    /// `GestureSettings.recognizerRotationOffset(forColumn:)` 로, 열별 보정 미리보기는
    /// 편집 중인 열 회전에 이 값을 더해 읽는다 — 그래야 그림과 판정이 어긋나지 않는다.
    ///
    /// 프리셋에 붙은 회전(`presetRotation`, 6방향 ↖ㅗ ↘ㅜ = 15°)도 여기서 더한다 — 인식기 · 첫 획 다시 읽기 ·
    /// 구역 보기 · 앱 원그림이 모두 이 값을 거치므로 한 곳이면 된다. 저장값 `axisRotation` 은 사용자 몫만 든다.
    var effectiveAxisRotation: Double { fourWayMode ? 0 : axisRotation + Self.presetRotation(for: mode) }

    /// 프리셋이 섹터 배치와 함께 정하는 회전(도, 수학 방향 — 양수 = 시계 반대).
    static func presetRotation(for mode: SwipeMode) -> Double {
        mode == .sixWayRightTilted ? 15 : 0
    }

    /// When `true` (default), an angle that no sector claims (a gap opened by
    /// per-side narrowing) is recognised as the nearest-center direction —
    /// `GestureDirection.from`'s STEP3 fallback — so narrowing never leaves a
    /// dead zone. When `false`, an unclaimed angle returns nil (the swipe is
    /// dropped), so narrowing a side turns it into an intentionally inactive
    /// zone. Default `true` keeps the dead-zone-free behaviour.
    var gapFillNearest: Bool = true

    /// 「직접 설정」에서 프리셋으로 바꿀 때 보관한 방향별 각도 (새모아 2026-11-28 사용자 결정 「나」).
    /// 프리셋 목록에서 「직접 설정」을 다시 고르면 이것으로 되살린다. 편집기에서 손대 새 직접 설정이 되거나
    /// 전체 초기화하면 버린다. 매핑 · 길이 · 회전 · 4방향은 원래 프리셋과 무관하게 남으므로 각도만 보관한다.
    var savedCustomSectors: [DirectionSector]? = nil

    /// Predefined profiles
    static let bothHands = SwipeProfile(mode: .both)

    static let rightHand: SwipeProfile = {
        var profile = SwipeProfile(mode: .right)
        // Widen right sector (ㅏ direction)
        profile.sectors[0].halfWidth = 27.5
        profile.sectors[1].halfWidth = 20.0
        profile.sectors[7].halfWidth = 20.0
        return profile
    }()

    static let leftHand: SwipeProfile = {
        var profile = SwipeProfile(mode: .left)
        // Widen left sector (ㅓ direction)
        profile.sectors[4].halfWidth = 27.5
        profile.sectors[3].halfWidth = 20.0
        profile.sectors[5].halfWidth = 20.0
        return profile
    }()
}

// MARK: - Preset sectors

extension SwipeProfile {
    /// 프리셋이 정하는 섹터 배치. `.custom` 은 사용자가 편집한 값을 그대로 두므로 nil.
    ///
    /// 프리셋 피커는 v2.2.2 까지 `mode` 라벨만 바꾸고 섹터는 건드리지 않았다
    /// (오른손/왼손 프리셋이 정의만 있고 적용되지 않던 문제). 피커는 이제 이 값을
    /// 섹터에 써 넣는다. 매핑·길이·4방향·회전·빈 각도 설정은 프리셋과 무관하게 유지한다.
    static func presetSectors(for mode: SwipeMode) -> [DirectionSector]? {
        switch mode {
        case .right:       return rightHand.sectors
        case .left:        return leftHand.sectors
        case .both:        return DirectionSector.defaultSectors
        case .sixWayRight: return DirectionSector.sixWayRightSectors
        case .sixWayLeft:  return DirectionSector.sixWayLeftSectors
        case .sixWayRightTilted: return DirectionSector.sixWayRightSectors
        case .custom:      return nil
        }
    }

    /// `mode` 를 바꾸고, 프리셋이면 섹터도 그 배치로 바꾼 사본.
    ///
    /// 6방향 프리셋은 이름이 "↗ㅣ ↙ㅡ" / "↖ㅣ ↘ㅡ" 를 약속하므로 **살아 있는 대각선
    /// 한 쌍의 매핑**도 ㅣ/ㅡ 로 맞춘다. 대각선을 ㅗ/ㅜ 로 바꿔 둔 사용자(메일 제보
    /// 스크린샷: ↖ㅗ ↘ㅜ)가 왼손형을 고르면 60° 섹터가 통째로 ㅗ 가 되고 ㅣ 가
    /// 사라지기 때문이다. 폭 0 으로 끈 쪽의 매핑은 건드리지 않는다.
    ///
    /// 프리셋 목록에서 고를 때 쓴다. 「직접 설정」에서 프리셋으로 가면 그때 각도를 `savedCustomSectors` 에
    /// 보관하고, 다시 「직접 설정」을 고르면 보관한 각도로 되살린다. 보관한 것이 없으면 지금 각도를 그대로
    /// 직접 설정으로 이어받는다(`convertingToCustom` — 프리셋 회전은 저장값으로 옮김).
    func applyingPreset(_ mode: SwipeMode) -> SwipeProfile {
        if mode == .custom {
            guard self.mode != .custom else { return self }
            if let saved = savedCustomSectors {
                var restored = self
                restored.mode = .custom
                restored.sectors = saved
                restored.savedCustomSectors = nil
                return restored
            }
            return convertingToCustom()
        }
        var copy = self
        if self.mode == .custom {
            copy.savedCustomSectors = self.sectors
        }
        copy.mode = mode
        if let sectors = Self.presetSectors(for: mode) {
            copy.sectors = sectors
        }
        switch mode {
        case .sixWayRight, .sixWayRightTilted:
            copy.upRightMapping = .vowelI
            copy.downLeftMapping = .vowelEu
        case .sixWayLeft:
            copy.upLeftMapping = .vowelI
            copy.downRightMapping = .vowelEu
        case .right, .left, .both, .custom:
            break
        }
        return copy
    }

    /// 지금 각도를 그대로 「직접 설정」으로 — 각도 편집기에서 손댈 때. 지금 프리셋의 회전은 저장값
    /// `axisRotation` 에 옮겨 담는다(안 그러면 6방향 ↖ㅗ ↘ㅜ 에서 폭 하나만 만져도 구역 전체가 15° 돌아간다).
    /// 이 각도가 새 직접 설정이 되므로 보관해 둔 예전 직접 설정은 버린다.
    func convertingToCustom() -> SwipeProfile {
        var copy = self
        if mode != .custom {
            copy.axisRotation += Self.presetRotation(for: mode)
        }
        copy.mode = .custom
        copy.savedCustomSectors = nil
        return copy
    }
}

// MARK: - Forward-compatible decoding
//
// Defined in an extension so the memberwise initialiser (used by the static
// presets above and `SwipeProfile(mode:)` call sites) is preserved. Every
// field is decoded with `decodeIfPresent` and falls back to its default, so
// older persisted JSON that predates a field (e.g. `fourWayMode`) still
// decodes cleanly instead of throwing `keyNotFound` and wiping the user's
// entire gesture configuration via `load(...) ?? .default`.
extension SwipeProfile {
    private enum CodingKeys: String, CodingKey {
        case mode, swipeLength, sectors
        case upLeftMapping, upRightMapping, downLeftMapping, downRightMapping
        case fourWayMode, axisRotation, gapFillNearest
        case savedCustomSectors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        mode = try c.decodeIfPresent(SwipeMode.self, forKey: .mode) ?? .both
        swipeLength = try c.decodeIfPresent(SwipeLength.self, forKey: .swipeLength) ?? .normal
        sectors = try c.decodeIfPresent([DirectionSector].self, forKey: .sectors) ?? DirectionSector.defaultSectors
        upLeftMapping = try c.decodeIfPresent(DiagonalMapping.self, forKey: .upLeftMapping) ?? .vowelI
        upRightMapping = try c.decodeIfPresent(DiagonalMapping.self, forKey: .upRightMapping) ?? .vowelI
        downLeftMapping = try c.decodeIfPresent(DiagonalMapping.self, forKey: .downLeftMapping) ?? .vowelEu
        downRightMapping = try c.decodeIfPresent(DiagonalMapping.self, forKey: .downRightMapping) ?? .vowelEu
        fourWayMode = try c.decodeIfPresent(Bool.self, forKey: .fourWayMode) ?? false
        axisRotation = try c.decodeIfPresent(Double.self, forKey: .axisRotation) ?? 0
        gapFillNearest = try c.decodeIfPresent(Bool.self, forKey: .gapFillNearest) ?? true
        savedCustomSectors = try c.decodeIfPresent([DirectionSector].self, forKey: .savedCustomSectors)
    }
}

extension DirectionSector {
    /// Default 8 sectors at 45° intervals
    /// Order: → (0°), ↗ (45°), ↑ (90°), ↖ (135°), ← (180°), ↙ (225°), ↓ (270°), ↘ (315°)
    static let defaultSectors: [DirectionSector] = [
        DirectionSector(centerAngle: 0),      // → ㅏ
        DirectionSector(centerAngle: 45),     // ↗ ㅣ
        DirectionSector(centerAngle: 90),     // ↑ ㅗ
        DirectionSector(centerAngle: 135),    // ↖ → ↑ 정규화
        DirectionSector(centerAngle: 180),    // ← ㅓ
        DirectionSector(centerAngle: 225),    // ↙ → ↓ 정규화
        DirectionSector(centerAngle: 270),    // ↓ ㅜ
        DirectionSector(centerAngle: 315),    // ↘ ㅡ
    ]

    /// 6방향 60° 균등 배치 (오른손형: ↗ㅣ ↙ㅡ). 사용자 메일 제안 — 대각선이 네 개일 때
    /// 방향 간 간격이 좁아 생기는 오타를 줄인다.
    ///
    /// 네 카디널 + 두 대각선을 60° 씩 나누면 경계가 45° 격자에서 15° 벗어난다:
    /// → 315~15° · ↗ 15~75° · ↑ 75~135° · ← 135~195° · ↙ 195~255° · ↓ 255~315°.
    /// 섹터 중심은 45° 격자에 그대로 두고 **좌우 폭만 비대칭**으로 준다
    /// (45°/15°). 분류기(`GestureDirection.from`)는 한 줄도 바꾸지 않는다:
    /// - 카디널의 `halfWidth` 는 기본 22.5 로 둔다. STEP1(넓힌 카디널 우선)이
    ///   `side > halfWidth` 로 넓힌 쪽을 알아보기 때문이다. `halfWidth` 에 대입하면
    ///   didSet 이 양쪽 폭을 리셋하므로 초기화 인자로만 준다.
    /// - 끈 대각선(↖ ↘)은 폭 0. 열별 ㅣ/ㅡ 보정이 폭을 조금 되살려도 인접 카디널의
    ///   STEP1 이 먼저 가져가므로 22.5° 이하 보정에서는 여전히 인식되지 않는다.
    /// 가드: `SixWaySectorTests` (1° 간격 전수 스윕).
    static let sixWayRightSectors: [DirectionSector] = [
        DirectionSector(centerAngle: 0,   halfWidth: 22.5, leftHalfWidth: 15, rightHalfWidth: 45), // → 315~15
        DirectionSector(centerAngle: 45,  halfWidth: 30),                                          // ↗ 15~75
        DirectionSector(centerAngle: 90,  halfWidth: 22.5, leftHalfWidth: 45, rightHalfWidth: 15), // ↑ 75~135
        DirectionSector(centerAngle: 135, halfWidth: 0),                                           // ↖ 꺼짐
        DirectionSector(centerAngle: 180, halfWidth: 22.5, leftHalfWidth: 15, rightHalfWidth: 45), // ← 135~195
        DirectionSector(centerAngle: 225, halfWidth: 30),                                          // ↙ 195~255
        DirectionSector(centerAngle: 270, halfWidth: 22.5, leftHalfWidth: 45, rightHalfWidth: 15), // ↓ 255~315
        DirectionSector(centerAngle: 315, halfWidth: 0),                                           // ↘ 꺼짐
    ]

    /// 6방향 60° 균등 배치 (왼손형: ↖ㅣ ↘ㅡ). `sixWayRightSectors` 의 좌우 거울상:
    /// → 345~45° · ↑ 45~105° · ↖ 105~165° · ← 165~225° · ↓ 225~285° · ↘ 285~345°.
    static let sixWayLeftSectors: [DirectionSector] = [
        DirectionSector(centerAngle: 0,   halfWidth: 22.5, leftHalfWidth: 45, rightHalfWidth: 15), // → 345~45
        DirectionSector(centerAngle: 45,  halfWidth: 0),                                           // ↗ 꺼짐
        DirectionSector(centerAngle: 90,  halfWidth: 22.5, leftHalfWidth: 15, rightHalfWidth: 45), // ↑ 45~105
        DirectionSector(centerAngle: 135, halfWidth: 30),                                          // ↖ 105~165
        DirectionSector(centerAngle: 180, halfWidth: 22.5, leftHalfWidth: 45, rightHalfWidth: 15), // ← 165~225
        DirectionSector(centerAngle: 225, halfWidth: 0),                                           // ↙ 꺼짐
        DirectionSector(centerAngle: 270, halfWidth: 22.5, leftHalfWidth: 15, rightHalfWidth: 45), // ↓ 225~285
        DirectionSector(centerAngle: 315, halfWidth: 30),                                          // ↘ 285~345
    ]

    /// Direction labels for display
    static let directionLabels = ["→ ㅏ", "↗ ㅣ", "↑ ㅗ", "↖", "← ㅓ", "↙", "↓ ㅜ", "↘ ㅡ"]
    static let directionSymbols = ["→", "↗", "↑", "↖", "←", "↙", "↓", "↘"]
}

extension DirectionSector {
    /// 폭 0 으로 끈 칸(6방향 프리셋의 쓰지 않는 대각선) — 인식기가 내지 않으므로 그림에도 모음을 적지 않는다.
    var isOff: Bool { leftHalfWidth + rightHalfWidth <= 0 }

    /// 전체 회전까지 더해 실제로 인식하는 칸의 시작 · 끝 각도(수학 방향). 설정 화면 원그림이 쓴다 —
    /// 회전을 빼고 그리면 6방향 ↖ㅗ ↘ㅜ(프리셋 회전 15°)의 그림이 인식과 15° 어긋난다 (제보 2026-12-31).
    func recognizedRange(rotation: Double) -> (start: Double, end: Double) {
        (centerAngle - rightHalfWidth + rotation, centerAngle + leftHalfWidth + rotation)
    }
}

extension Array where Element == DirectionSector {
    /// Applies per-column diagonal width deltas the way the recogniser does
    /// (`GestureAnalyzer.effectiveSectors`): the ㅣ delta widens ↗(1)/↖(3) and
    /// the ㅡ delta widens ↙(5)/↘(7). The delta is added to **both** per-side
    /// widths so a user's left/right asymmetry survives — it never assigns
    /// `halfWidth`, whose `didSet` would mirror-reset the two sides and wipe
    /// that asymmetry. With both deltas 0 this is a no-op, so the mapping /
    /// editor pies (which pass 0) render the exact per-side widths the user set.
    ///
    /// Shared by the recogniser and every settings pie chart so the visual and
    /// the actual recognition can never drift apart.
    ///
    /// 폭 0 인 대각선(6방향 프리셋이 끈 쪽)은 넓히지 않는다 — 새모아 2026-11-28. 분석기는 인접 카디널이 먼저
    /// 가져가 어차피 그 대각선을 내지 않는데(`SixWaySectorTests`), 넓혀 두면 구역 보기 · 앱 원그림이 그 자리에
    /// 없는 「ㅣ」 조각을 그렸다(6방향 ↖ㅗ ↘ㅜ 에서는 ㅗ 구역 한가운데).
    func applyingDiagonalDeltas(iDelta: Double, euDelta: Double) -> [DirectionSector] {
        var copy = self
        func isOff(_ idx: Int) -> Bool { self[idx].isOff }
        for idx in [1, 3] where idx < copy.count && !isOff(idx) {
            copy[idx].leftHalfWidth += iDelta
            copy[idx].rightHalfWidth += iDelta
        }
        for idx in [5, 7] where idx < copy.count && !isOff(idx) {
            copy[idx].leftHalfWidth += euDelta
            copy[idx].rightHalfWidth += euDelta
        }
        return copy
    }
}
