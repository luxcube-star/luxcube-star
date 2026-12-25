import XCTest
import CoreGraphics
@testable import MoaPlusKeyboard

/// 누를 때 ㅣ · ㅜ · ㅓ 구역 보기 (새모아 개선 방안 14번). 그리는 구역이 분석기가 실제로 가르는 구역과
/// 같아야 한다 — 그린 구역의 가운데 방향으로 그으면 분석기도 그 모음 방향이라고 판정해야 한다.
final class VowelZoneGeometryTests: XCTestCase {

    private func direction(of zone: VowelZoneGeometry.Zone, settings: GestureSettings, column: Int,
                           habit: Double) -> GestureDirection? {
        let mid = (zone.start + zone.end) / 2 * .pi / 180
        // 화면 좌표: 위가 −y
        let vector = CGVector(dx: cos(mid) * 80, dy: -sin(mid) * 80)
        var sectors = settings.swipeProfile.sectors
        if column > 0 {
            sectors = sectors.applyingDiagonalDeltas(
                iDelta: settings.verticalIWidthDelta(forColumn: column),
                euDelta: settings.horizontalEuWidthDelta(forColumn: column))
        }
        return GestureDirection.from(
            vector: vector, sectors: sectors,
            rotationOffset: settings.recognizerRotationOffset(forColumn: column) + habit,
            threshold: 10, fourWay: settings.swipeProfile.fourWayMode)
    }

    /// 구역 안 여러 점(30% · 45% · 55% · 70% — 합친 구역은 가운데가 칸 경계라 그 양옆)으로 그어 분석기 + 리졸버가 내는 단독 한 획 모음.
    private func resolvedVowels(in zone: VowelZoneGeometry.Zone, settings: GestureSettings, column: Int,
                                habit: Double) -> [String?] {
        let resolver = VowelResolver()
        resolver.swipeProfile = settings.swipeProfile
        return [0.3, 0.45, 0.55, 0.7].map { fraction in
            let deg = zone.start + (zone.end - zone.start) * fraction
            let probe = VowelZoneGeometry.Zone(start: deg, end: deg, vowel: zone.vowel)
            guard let d = direction(of: probe, settings: settings, column: column, habit: habit),
                  let vowel = resolver.resolve(directions: [d]).vowel else { return nil }
            return Self.jamo[vowel]
        }
    }

    private static let jamo: [Jungseong: String] = [.ㅏ: "ㅏ", .ㅓ: "ㅓ", .ㅗ: "ㅗ", .ㅜ: "ㅜ", .ㅣ: "ㅣ", .ㅡ: "ㅡ"]
    private let allVowels = Set(VowelZoneGeometry.selectableVowels)

    func test_defaultProfile_showsEoUAndBothI_matchingRecognizer() {
        let settings = GestureSettings()
        for column in 1...5 {
            for habit in [0.0, 8.0, -6.0] {
                let zones = VowelZoneGeometry.zones(settings: settings,
                                                    info: VowelZoneInfo(columnId: column, habitRotation: habit))
                XCTAssertEqual(zones.map(\.vowel).sorted(), ["ㅓ", "ㅜ", "ㅣ", "ㅣ"], "열 \(column)")
                for zone in zones {
                    let d = direction(of: zone, settings: settings, column: column, habit: habit)
                    switch zone.vowel {
                    case "ㅓ": XCTAssertEqual(d, .left, "열 \(column) 버릇 \(habit)")
                    case "ㅜ": XCTAssertEqual(d, .down, "열 \(column) 버릇 \(habit)")
                    default: XCTAssertTrue(d == .upRight || d == .upLeft, "열 \(column) 버릇 \(habit) → \(String(describing: d))")
                    }
                }
            }
        }
    }

    /// 6방향 (↖ㅗ ↘ㅜ, 새모아 2026-11-28): 프리셋 회전 15° 가 구역 그림에도 들어가야 한다 — ㅜ 구역 가운데 ≈ 300°.
    func test_sixWayRightTilted_zonesFollowPresetRotation() {
        var settings = GestureSettings()
        settings.swipeProfile = settings.swipeProfile.applyingPreset(.sixWayRightTilted)
        for column in 1...5 {
            let zones = VowelZoneGeometry.zones(settings: settings,
                                                info: VowelZoneInfo(columnId: column, habitRotation: 0))
            XCTAssertEqual(zones.map(\.vowel).sorted(), ["ㅓ", "ㅜ", "ㅣ"], "열 \(column)")
            for zone in zones {
                let d = direction(of: zone, settings: settings, column: column, habit: 0)
                switch zone.vowel {
                case "ㅓ": XCTAssertEqual(d, .left, "열 \(column)")
                case "ㅜ":
                    XCTAssertEqual(d, .down, "열 \(column)")
                    let mid = (zone.start + zone.end) / 2
                    let rot = settings.recognizerRotationOffset(forColumn: column)
                    XCTAssertEqual(mid - rot, 285, accuracy: 0.001, "열 \(column) — 6방향 ↓ 구역 가운데 285° + 회전")
                default: XCTAssertEqual(d, .upRight, "열 \(column)")
                }
            }
        }
    }

    func test_fourWay_showsOnlyEoAndU() {
        var settings = GestureSettings()
        settings.swipeProfile.fourWayMode = true
        let zones = VowelZoneGeometry.zones(settings: settings, info: VowelZoneInfo(columnId: 3, habitRotation: 0))
        XCTAssertEqual(zones.map(\.vowel), ["ㅓ", "ㅜ"])
        XCTAssertEqual(zones[0].end - zones[0].start, 90, accuracy: 0.001)
    }

    func test_diagonalNotMappedToI_isNotShownAsI() {
        var settings = GestureSettings()
        settings.swipeProfile.upLeftMapping = .disabled
        let zones = VowelZoneGeometry.zones(settings: settings, info: VowelZoneInfo(columnId: 3, habitRotation: 0))
        XCTAssertEqual(zones.filter { $0.vowel == "ㅣ" }.count, 1)
    }

    func test_radius_scalesWithKeyWidth_andClampsToRange() {
        XCTAssertEqual(VowelZoneGeometry.radius(keyWidth: 60), 120, accuracy: 0.001)   // 기본 2칸
        XCTAssertEqual(VowelZoneGeometry.radius(keyWidth: 60, scale: 1.5), 90, accuracy: 0.001)
        XCTAssertEqual(VowelZoneGeometry.radius(keyWidth: 60, scale: 0.2), 60, accuracy: 0.001)
        XCTAssertEqual(VowelZoneGeometry.radius(keyWidth: 60, scale: 9), 180, accuracy: 0.001)
        XCTAssertEqual(VowelZoneGeometry.radius(keyWidth: 60, scale: .nan), 120, accuracy: 0.001)
        XCTAssertEqual(VowelZoneGeometry.radius(keyWidth: 10, scale: 1), 30, accuracy: 0.001)  // 아주 좁은 키 하한
    }

    // MARK: - 보일 모음 고르기 (사용자 결정 2026-12-25 11 · 21)

    /// ① 처음 값(ㅣ ㅜ ㅓ)이면 예전 그림과 같다 — 기본 인자와 처음 값을 넘긴 것이 같고, 각도도 칸 그대로.
    func test_defaultShownVowels_matchesOldPicture() {
        let settings = GestureSettings()
        let info = VowelZoneInfo(columnId: 3, habitRotation: 4)
        let zones = VowelZoneGeometry.zones(settings: settings, info: info,
                                            shownVowels: VowelZoneGeometry.defaultShownVowels)
        XCTAssertEqual(zones, VowelZoneGeometry.zones(settings: settings, info: info))
        XCTAssertEqual(zones.map(\.vowel).sorted(), ["ㅓ", "ㅜ", "ㅣ", "ㅣ"])
        var sectors = settings.swipeProfile.sectors
        sectors = sectors.applyingDiagonalDeltas(iDelta: settings.verticalIWidthDelta(forColumn: 3),
                                                 euDelta: settings.horizontalEuWidthDelta(forColumn: 3))
        let rot = settings.recognizerRotationOffset(forColumn: 3) + 4
        guard let eo = zones.first(where: { $0.vowel == "ㅓ" }) else { return XCTFail("ㅓ 구역 없음") }
        XCTAssertEqual(eo.start, sectors[4].centerAngle - sectors[4].rightHalfWidth + rot, accuracy: 0.001)
        XCTAssertEqual(eo.end, sectors[4].centerAngle + sectors[4].leftHalfWidth + rot, accuracy: 0.001)
    }

    /// ② ↖ = ㅓ 로 바꾸면 ↖ 칸이 ㅓ 로 그려진다(← 칸과 이웃이라 한 부채꼴로 합쳐짐) — 계기가 된 제보.
    func test_upLeftMappedToEo_drawsUpLeftAsEo() {
        var settings = GestureSettings()
        settings.swipeProfile.upLeftMapping = .vowelEo
        let zones = VowelZoneGeometry.zones(settings: settings, info: VowelZoneInfo(columnId: 3, habitRotation: 0))
        XCTAssertEqual(zones.map(\.vowel).sorted(), ["ㅓ", "ㅜ", "ㅣ"])
        guard let eo = zones.first(where: { $0.vowel == "ㅓ" }) else { return XCTFail("ㅓ 구역 없음") }
        let sectors = settings.swipeProfile.sectors.applyingDiagonalDeltas(
            iDelta: settings.verticalIWidthDelta(forColumn: 3), euDelta: settings.horizontalEuWidthDelta(forColumn: 3))
        let rot = settings.recognizerRotationOffset(forColumn: 3)
        XCTAssertEqual(eo.start, sectors[3].centerAngle - sectors[3].rightHalfWidth + rot, accuracy: 0.001, "↖ 칸부터")
        XCTAssertEqual(eo.end, sectors[4].centerAngle + sectors[4].leftHalfWidth + rot, accuracy: 0.001, "← 칸까지")
        XCTAssertEqual(resolvedVowels(in: eo, settings: settings, column: 3, habit: 0), ["ㅓ", "ㅓ", "ㅓ", "ㅓ"])
    }

    /// ③ ↘ = ㅏ 이고 ㅏ 를 켜면 → 칸과 ↘ 칸이 ㅏ (한 바퀴 이음으로 한 부채꼴).
    func test_downRightMappedToA_drawsRightAndDownRightAsA() {
        var settings = GestureSettings()
        settings.swipeProfile.downRightMapping = .vowelA
        let zones = VowelZoneGeometry.zones(settings: settings, info: VowelZoneInfo(columnId: 3, habitRotation: 0),
                                            shownVowels: ["ㅏ"])
        XCTAssertEqual(zones.map(\.vowel), ["ㅏ"])
        let a = zones[0]
        let sectors = settings.swipeProfile.sectors.applyingDiagonalDeltas(
            iDelta: settings.verticalIWidthDelta(forColumn: 3), euDelta: settings.horizontalEuWidthDelta(forColumn: 3))
        let rot = settings.recognizerRotationOffset(forColumn: 3)
        XCTAssertEqual(a.start, sectors[7].centerAngle - sectors[7].rightHalfWidth + rot, accuracy: 0.001, "↘ 칸부터")
        XCTAssertEqual(a.end, 360 + sectors[0].centerAngle + sectors[0].leftHalfWidth + rot, accuracy: 0.001, "→ 칸까지")
        XCTAssertEqual(resolvedVowels(in: a, settings: settings, column: 3, habit: 0), ["ㅏ", "ㅏ", "ㅏ", "ㅏ"])
    }

    /// ④ 모든 모음을 켜고 매핑을 여러 가지로 바꿔도, 그린 구역 안으로 그으면 분석기 + 리졸버가 같은 모음을 낸다.
    func test_allVowels_variousMappings_matchRecognizerAndResolver() {
        let mappings: [(DiagonalMapping, DiagonalMapping, DiagonalMapping, DiagonalMapping)] = [
            (.vowelI, .vowelI, .vowelEu, .vowelEu),
            (.vowelEo, .vowelI, .vowelEu, .vowelA),
            (.normalizeUp, .normalizeRight, .normalizeDown, .normalizeLeft),
            (.vowelO, .vowelU, .vowelA, .vowelEo),
            (.disabled, .vowelI, .vowelEu, .disabled),
        ]
        for (upLeft, upRight, downLeft, downRight) in mappings {
            var settings = GestureSettings()
            settings.swipeProfile.upLeftMapping = upLeft
            settings.swipeProfile.upRightMapping = upRight
            settings.swipeProfile.downLeftMapping = downLeft
            settings.swipeProfile.downRightMapping = downRight
            for column in 1...5 {
                let zones = VowelZoneGeometry.zones(settings: settings,
                                                    info: VowelZoneInfo(columnId: column, habitRotation: 0),
                                                    shownVowels: allVowels)
                XCTAssertFalse(zones.isEmpty)
                for zone in zones {
                    let got = resolvedVowels(in: zone, settings: settings, column: column, habit: 0)
                    XCTAssertEqual(got, Array(repeating: zone.vowel, count: got.count),
                                   "\(upLeft) \(upRight) \(downLeft) \(downRight) 열 \(column) \(zone)")
                }
            }
        }
    }

    /// 비활성 대각선은 어떤 모음을 켜도 그리지 않는다(단독 획이 무입력).
    func test_disabledDiagonal_neverDrawn() {
        var settings = GestureSettings()
        settings.swipeProfile.upLeftMapping = .disabled
        let zones = VowelZoneGeometry.zones(settings: settings, info: VowelZoneInfo(columnId: 3, habitRotation: 0),
                                            shownVowels: allVowels)
        let rot = settings.recognizerRotationOffset(forColumn: 3)
        for zone in zones {
            let covers135 = zone.start - rot < 135 && zone.end - rot > 135
            XCTAssertFalse(covers135, "↖ 칸 가운데(135°)는 비어 있어야 한다 — \(zone)")
        }
    }

    /// ⑤ 끈 모음은 안 그린다 · 하나도 안 켜면 아무것도 안 그린다.
    func test_hiddenVowels_areNotDrawn() {
        let settings = GestureSettings()
        let info = VowelZoneInfo(columnId: 3, habitRotation: 0)
        XCTAssertEqual(VowelZoneGeometry.zones(settings: settings, info: info, shownVowels: ["ㅜ"]).map(\.vowel), ["ㅜ"])
        XCTAssertTrue(VowelZoneGeometry.zones(settings: settings, info: info, shownVowels: []).isEmpty)
        XCTAssertEqual(VowelZoneGeometry.zones(settings: settings, info: info, shownVowels: allVowels).map(\.vowel).sorted(),
                       ["ㅏ", "ㅓ", "ㅗ", "ㅜ", "ㅡ", "ㅡ", "ㅣ", "ㅣ"])
    }

    func test_fourWay_showsChosenCardinalsOnly() {
        var settings = GestureSettings()
        settings.swipeProfile.fourWayMode = true
        let info = VowelZoneInfo(columnId: 3, habitRotation: 0)
        XCTAssertEqual(VowelZoneGeometry.zones(settings: settings, info: info, shownVowels: allVowels).map(\.vowel),
                       ["ㅏ", "ㅗ", "ㅓ", "ㅜ"])
        XCTAssertEqual(VowelZoneGeometry.zones(settings: settings, info: info, shownVowels: ["ㅣ", "ㅡ"]), [])
    }

    func test_storedText_roundTrip_dropsUnknown() {
        XCTAssertEqual(VowelZoneGeometry.storedText(for: ["ㅣ", "ㅜ", "ㅓ"]), "ㅓㅜㅣ")
        XCTAssertEqual(VowelZoneGeometry.shownVowels(fromStored: "ㅓㅜㅣ"), ["ㅣ", "ㅜ", "ㅓ"])
        XCTAssertEqual(VowelZoneGeometry.shownVowels(fromStored: "ㅏxㅐㅡ가"), ["ㅏ", "ㅡ"])
        XCTAssertEqual(VowelZoneGeometry.shownVowels(fromStored: ""), [])
    }
}

/// ⑥ 보일 모음 설정 저장 · 다시 읽기 (기존 KeyboardSettings 검사와 같은 방식 — App Group 저장소를 되돌려 놓음).
final class VowelZoneShownVowelsSettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var saved: Any?
    private let key = "vowelZoneShownVowels"

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: KeyboardSettings.appGroupId))
        saved = defaults.object(forKey: key)
    }

    override func tearDown() {
        if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
        KeyboardSettings.shared.loadAll()
    }

    func test_noStoredValue_defaultsToIUEo() {
        defaults.removeObject(forKey: key)
        KeyboardSettings.shared.loadAll()
        XCTAssertEqual(KeyboardSettings.shared.vowelZoneShownVowels, ["ㅣ", "ㅜ", "ㅓ"])
    }

    func test_choice_survivesReload() {
        let s = KeyboardSettings.shared
        s.vowelZoneShownVowels = ["ㅏ", "ㅓ", "ㅡ"]
        XCTAssertEqual(defaults.string(forKey: key), "ㅏㅓㅡ")
        s.loadAll()
        XCTAssertEqual(s.vowelZoneShownVowels, ["ㅏ", "ㅓ", "ㅡ"])

        s.vowelZoneShownVowels = []
        s.loadAll()
        XCTAssertEqual(s.vowelZoneShownVowels, [], "모두 끈 것도 그대로 남아야 한다")
    }

    func test_unknownStoredLetters_areDropped() {
        defaults.set("ㅗ?ㅐㅜ", forKey: key)
        KeyboardSettings.shared.loadAll()
        XCTAssertEqual(KeyboardSettings.shared.vowelZoneShownVowels, ["ㅗ", "ㅜ"])
    }

    func test_resetAll_returnsToDefault() {
        let s = KeyboardSettings.shared
        s.vowelZoneShownVowels = ["ㅏ"]
        s.resetAll()
        XCTAssertEqual(s.vowelZoneShownVowels, VowelZoneGeometry.defaultShownVowels)
    }
}
