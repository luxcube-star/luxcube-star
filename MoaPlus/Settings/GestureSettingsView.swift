import SwiftUI

/// Unified screen for all swipe-gesture related settings.
/// Aggregates the previously scattered sections of InputSettingsView:
///   - swipe angle preset
///   - swipe length
///   - direction mapping
///   - per-column correction
/// Plus a live "real-time test" entry point.
struct GestureSettingsView: View {
    @ObservedObject private var settings = KeyboardSettings.shared

    private func profileBinding<T>(_ keyPath: WritableKeyPath<SwipeProfile, T>) -> Binding<T> {
        Binding(
            get: { settings.gestureSettings.swipeProfile[keyPath: keyPath] },
            set: { newValue in
                var gs = settings.gestureSettings
                gs.swipeProfile[keyPath: keyPath] = newValue
                settings.gestureSettings = gs
            }
        )
    }

    /// 프리셋 선택은 라벨만이 아니라 섹터 배치까지 바꾼다(`SwipeProfile.applyingPreset`).
    /// "직접 설정" 은 현재 섹터를 그대로 둔다.
    private var presetBinding: Binding<SwipeMode> {
        Binding(
            get: { settings.gestureSettings.swipeProfile.mode },
            set: { newValue in
                var gs = settings.gestureSettings
                gs.swipeProfile = gs.swipeProfile.applyingPreset(newValue)
                settings.gestureSettings = gs
            }
        )
    }

    /// ㅘ·ㅝ 복합모음 경로(GestureSettings 직속) 바인딩 — 이슈 #29.
    private var compoundVowelPathBinding: Binding<CompoundVowelPath> {
        Binding(
            get: { settings.gestureSettings.compoundVowelPath },
            set: { newValue in
                var gs = settings.gestureSettings
                gs.compoundVowelPath = newValue
                settings.gestureSettings = gs
            }
        )
    }

    /// 멀티스트로크 모음 turn 민감도(GestureSettings 직속, 0~2) 바인딩.
    private var sensitivityBinding: Binding<Int> {
        Binding(
            get: { settings.gestureSettings.multiStrokeTurnSensitivity },
            set: { newValue in
                var gs = settings.gestureSettings
                gs.multiStrokeTurnSensitivity = newValue
                settings.gestureSettings = gs
            }
        )
    }

    var body: some View {
        List {
            // Real-time gesture test (placed first for discoverability)
            Section {
                NavigationLink(destination: GestureTestView()) {
                    Label("긋기 실시간 테스트", systemImage: "scribble.variable")
                }
            } header: {
                Text("실시간 테스트")
            } footer: {
                Text("실제 긋기가 어떤 방향/모음으로 인식되는지 손가락으로 직접 그어 확인할 수 있습니다.")
            }

            // 자음 대각선 진입 파생 (순정 모아키 vs 확장)
            Section {
                // 실기기 실측 D4: .inline 피커의 라벨 행("복합모음 입력")이 옵션
                // 행과 같은 모양으로 렌더돼 세 번째 선택지처럼 오인됐다 — 라벨을
                // 숨기고 섹션 헤더가 그 역할을 대신한다.
                Picker("복합모음 입력 방식", selection: $settings.consonantDiagonalDerivationEnabled) {
                    Text("순정 모아키").tag(false)
                    Text("확장 (대각선 진입)").tag(true)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("복합모음 입력 방식")
            } footer: {
                Text(settings.consonantDiagonalDerivationEnabled
                     ? "자음을 대각선(↗↖ = ㅣ / ↙↘ = ㅡ)으로 그은 뒤 이어서 그으면 천지인 방식으로 복합모음이 만들어집니다. 순정에 없는 확장 기능이라, 긋기 끝의 작은 흔들림이 '으'를 '워'로 바꾸는 오타가 생길 수 있습니다."
                     : "순정 모아키와 동일하게 동작합니다. 대각선은 ㅣ/ㅡ 그 자체이고, 복합모음은 방향 조합으로 만듭니다 (ㅘ = 위→오른쪽, ㅝ = 아래→왼쪽). 대각선 왕복도 순정처럼 지원합니다 (↗↙ = ㅐ, ↖↘ = ㅔ, ↙↗ = ㅢ).")
            }

            // 복합모음 경로 — ㅘ·ㅝ 직각 꺾기 허용 여부 (이슈 #29). 자음 키·모음 키·
            // ㅡ 키 공통. 기본값은 현재 동작(직각 + 세로 왕복)이라 기존 사용자는 무변화.
            Section {
                Picker("복합모음 경로", selection: compoundVowelPathBinding) {
                    Text("직각 꺾기 + 세로 왕복").tag(CompoundVowelPath.rightAngleAndVertical)
                    Text("세로 왕복만").tag(CompoundVowelPath.verticalOnly)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("복합모음 경로 (ㅘ · ㅝ)")
            } footer: {
                Text(settings.gestureSettings.compoundVowelPath == .verticalOnly
                     ? "위 → 아래 → 오른쪽처럼 세로로 왕복한 뒤 꺾을 때만 ㅘ 가 됩니다(ㅝ 는 아래 → 위 → 왼쪽). 위로 긋고 바로 오른쪽으로 꺾는 직각 경로는 ㅗ 로 남습니다. 위로 긋는 끝이 오른쪽 위로 흘러 '모'가 '뫄'로 찍힐 때 켜 보세요."
                     : "기본값. ㅘ 는 위 → 오른쪽(직각)과 위 → 아래 → 오른쪽(세로 왕복) 어느 쪽으로도 만들어지고, ㅝ 도 같습니다. 순정 모아키와 같은 동작입니다.")
            }

            // Swipe Angle preset
            Section {
                Picker("프리셋", selection: presetBinding) {
                    Text("오른손용").tag(SwipeMode.right)
                    Text("왼손용").tag(SwipeMode.left)
                    Text("양손용").tag(SwipeMode.both)
                    Text("6방향 (↗ㅣ ↙ㅡ)").tag(SwipeMode.sixWayRight)
                    Text("6방향 (↖ㅣ ↘ㅡ)").tag(SwipeMode.sixWayLeft)
                    Text("6방향 (↖ㅗ ↘ㅜ)").tag(SwipeMode.sixWayRightTilted)
                    Text("직접 설정").tag(SwipeMode.custom)
                }
                .pickerStyle(.inline)
                .disabled(isFourWay)
            } header: {
                Text("긋기 각도")
            } footer: {
                Text(swipeModeDescription)
            }

            // Swipe Length
            Section {
                Picker("길이", selection: profileBinding(\.swipeLength)) {
                    ForEach(SwipeLength.allCases, id: \.self) { length in
                        Text(length.displayName).tag(length)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("긋기 길이")
            } footer: {
                Text(swipeLengthDescription)
            }

            // Multi-stroke turn sensitivity (T4)
            Section {
                Picker("민감도", selection: sensitivityBinding) {
                    Text("끔").tag(0)
                    Text("보통").tag(1)
                    Text("민감").tag(2)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("멀티스트로크 모음 (ㅛ ㅑ ㅕ 등)")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("ㅛ·ㅑ·ㅕ 같은 모음은 자음 키에서 방향을 두 번 꺾어 입력합니다. 예: ㅛ = 위 → 아래 → 위")
                        .fixedSize(horizontal: false, vertical: true)
                    Label {
                        Text("**끔** — 처음 위치로 정확히 되돌아와야 인식 (오인식 적음, 기존 방식)")
                    } icon: { Image(systemName: "lock.fill").foregroundColor(.secondary) }
                    Label {
                        Text("**보통 / 민감** — 끝까지 돌아오지 않고 방향만 살짝 바꿔도 인식. 빠르지만 ㅗ·ㅜ·ㅏ·ㅓ를 그을 때 손이 떨리면 ㅚ·ㅛ·ㅐ·ㅑ로 잘못 입력될 수 있음")
                    } icon: { Image(systemName: "bolt.fill").foregroundColor(.secondary) }
                }
                .font(.footnote)
            }

            // Direction mapping
            Section {
                NavigationLink(destination: DirectionMappingView()) {
                    HStack {
                        Text("방향별 모음 매핑")
                        Spacer()
                        Text(mappingSummary)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                NavigationLink(destination: SectorAngleHybridView()) {
                    HStack {
                        Text("방향별 좌/우 각도")
                        Spacer()
                        Text(settings.gestureSettings.swipeProfile.mode == .custom ? "커스텀" : "프리셋")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("방향 설정")
            } footer: {
                Text("각 방향이 어떤 모음을 입력하는지, 인식 범위를 얼마나 넓힐지 조정합니다.")
            }
            .disabled(isFourWay)

            // Column correction (advanced)
            Section {
                Toggle("세로 라인별 보정 사용", isOn: $settings.gestureSettings.columnCorrectionEnabled)
                ForEach(0..<5, id: \.self) { index in
                    let columnId = index + 1
                    NavigationLink(destination: ColumnCorrectionDetailView(columnId: columnId)) {
                        HStack {
                            Text("\(columnId)열")
                                .font(.headline)
                            Spacer()
                            Text(columnKeysLabel(for: columnId))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .disabled(!settings.gestureSettings.columnCorrectionEnabled)
                }
            } header: {
                Text("세로 라인별 제스처 보정")
            } footer: {
                Text("기본으로 가운데 열을 뺀 나머지 열은 긋기 각도를 바깥쪽 기준으로 2~3° 회전해 판정합니다. 순정(갤럭시) 모아키처럼 모든 열을 똑같이 판정하려면 끄세요. 켠 상태에서는 열마다 보정값을 조정할 수 있습니다.")
            }
            // Gesture preview toggle
            Section {
                Toggle("제스처 미리보기", isOn: $settings.showGesturePreview)
                if settings.showGesturePreview {
                    Picker("미리보기 위치", selection: $settings.gesturePreviewPosition) {
                        ForEach(GesturePreviewPosition.allCases) { position in
                            Text(position.displayName).tag(position)
                        }
                    }
                }
            } footer: {
                Text("긋는 동안 입력될 글자(예: ㅈ 키에서 ↑ → 조)와 긋기 방향을 크게 보여 줍니다. 오른손으로 칠 때는 \"오른손 (왼쪽 위)\"를 고르면 손에 가려지지 않습니다. \"자동\"은 누른 키의 반대편에 띄웁니다(두 손 입력 기준).")
            }
            Section {
                Toggle("누를 때 모음 구역 보기", isOn: $settings.showVowelZoneOnPress)
                if settings.showVowelZoneOnPress {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("구역 크기")
                            Spacer()
                            Text(String(format: "키 %.1f칸", settings.vowelZoneRadiusScale))
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.vowelZoneRadiusScale,
                               in: VowelZoneGeometry.radiusScaleRange,
                               step: VowelZoneGeometry.radiusScaleStep)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("보일 모음")
                        HStack(spacing: 6) {
                            ForEach(VowelZoneGeometry.selectableVowels, id: \.self) { vowel in
                                vowelZoneChip(vowel)
                            }
                        }
                        Text("방향별 모음 매핑에서 바꾼 대각선도 그 모음 구역으로 그립니다.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            } footer: {
                Text("자음 키를 누르는 동안 누른 자리를 가운데로 고른 모음(처음엔 ㅣ · ㅜ · ㅓ)의 구역을 반투명 부채꼴로 보여 줍니다. 경계는 방향 설정 · 세로 줄 보정 · 새모아가 맞춘 각도를 그대로 따릅니다. 손을 떼면 사라집니다. 4방향 전용이면 ㅏ · ㅗ · ㅓ · ㅜ 만 보입니다. 구역 크기는 누른 자리에서 부채꼴 끝까지의 길이(키 몇 칸)입니다 — 손가락에 가리면 키우세요. 키보드 밖으로는 그려지지 않아 맨 윗줄은 위쪽이 잘립니다.")
            }
        }
        .navigationTitle("제스처 (긋기)")
    }

    /// 보일 모음 하나를 켜고 끄는 단추(켜면 색 칠함).
    private func vowelZoneChip(_ vowel: String) -> some View {
        let isOn = settings.vowelZoneShownVowels.contains(vowel)
        return Button {
            if isOn {
                settings.vowelZoneShownVowels.remove(vowel)
            } else {
                settings.vowelZoneShownVowels.insert(vowel)
            }
        } label: {
            Text(vowel)
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 34)
                .foregroundColor(isOn ? Color.black.opacity(0.8) : Color.secondary)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isOn ? (DirectionPieChart.vowelColors[vowel] ?? Color(.systemGray4)) : Color(.systemGray6))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isOn ? Color.clear : Color(.systemGray3), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(vowel) 구역"))
        .accessibilityValue(Text(isOn ? "보임" : "안 보임"))
    }

    private var isFourWay: Bool {
        settings.gestureSettings.swipeProfile.fourWayMode
    }

    private var mappingSummary: String {
        let p = settings.gestureSettings.swipeProfile
        // 6방향 프리셋은 쓰는 대각선 한 쌍만 — 꺼진 ↖ 를 「↖ㅣ」 로 적으면 설명(↖는 ㅗ)과 어긋난다.
        switch p.mode {
        case .sixWayRight, .sixWayRightTilted:
            return "↗\(p.upRightMapping.displayName) ↙\(p.downLeftMapping.displayName)"
        case .sixWayLeft:
            return "↖\(p.upLeftMapping.displayName) ↘\(p.downRightMapping.displayName)"
        case .right, .left, .both, .custom:
            return "↖\(p.upLeftMapping.displayName) ↗\(p.upRightMapping.displayName)"
        }
    }

    private var swipeModeDescription: String {
        if isFourWay {
            return "4방향 전용 모드가 켜져 있어 각도·방향 설정은 적용되지 않습니다. (레이아웃 설정 ‘모던’에서 변경)"
        }
        switch settings.gestureSettings.swipeProfile.mode {
        case .right: return "오른손 위주 사용 습관에 맞는 프리셋"
        case .left: return "왼손 위주 사용 습관에 맞는 프리셋"
        case .both: return "좌우 균형형 45도 프리셋"
        case .sixWayRight: return "6방향 60° 균등 배치. ↗는 ㅣ, ↙는 ㅡ로 입력하고 ↖·↘는 쓰지 않아 방향마다 인식 범위가 넓어집니다. 복합모음 조합은 그대로입니다."
        case .sixWayLeft: return "6방향 60° 균등 배치. ↖는 ㅣ, ↘는 ㅡ로 입력하고 ↗·↙는 쓰지 않아 방향마다 인식 범위가 넓어집니다. 복합모음 조합은 그대로입니다."
        case .sixWayRightTilted: return "6방향 60° 균등 배치를 15° 돌린 것. ↖는 ㅗ, ↗는 ㅣ, ←는 ㅓ, →는 ㅏ, ↙는 ㅡ, ↘는 ㅜ입니다. 복합모음 조합은 그대로입니다(ㅘ ↖→ · ㅝ ↘←)."
        case .custom: return "세부 각도를 직접 조정합니다. 프리셋을 골랐다가 다시 「직접 설정」을 고르면 그 전 각도로 돌아갑니다. 프리셋 상태에서 각도를 손으로 고치면 그 각도가 새 직접 설정이 됩니다."
        }
    }

    private var swipeLengthDescription: String {
        switch settings.gestureSettings.swipeProfile.swipeLength {
        case .short: return "조금만 움직여도 긋기로 인식됩니다. 빠르지만 오입력이 있을 수 있습니다."
        case .normal: return "기본 설정입니다."
        case .long: return "더 크게 움직여야 긋기로 인식됩니다. 안정적이지만 다소 둔할 수 있습니다."
        }
    }

    private func columnKeysLabel(for columnId: Int) -> String {
        switch columnId {
        case 1: return "ㅃ / ㅂ / ㅁ / ㅋ"
        case 2: return "ㅉ / ㅈ / ㄴ / ㅌ"
        case 3: return "ㄸ / ㄷ / ㅇ / ㅊ"
        case 4: return "ㄲ / ㄱ / ㄹ / ㅍ"
        case 5: return "ㅆ / ㅅ / ㅎ"
        default: return ""
        }
    }
}
