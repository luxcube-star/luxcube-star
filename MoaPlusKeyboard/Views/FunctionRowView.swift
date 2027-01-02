import SwiftUI

struct FunctionRowView: View {
    let totalWidth: CGFloat
    let mode: KeyboardMode
    let onToggleSymbolPressed: () -> Void
    let onToggleLetterPressed: () -> Void
    let onSpacePressed: () -> Void
    let onPunctuation: (String) -> Void
    let onReturnPressed: () -> Void
    var onCursorMoveDelta: ((Int) -> Void)? = nil
    /// 스페이스 위아래 끌기 — (줄 수, 이번 끌기의 첫 이동인가) → 커서가 움직였나.
    /// (줄 수, 이번 끌기의 첫 이동인가, 움직이면 부를 것)
    var onCursorMoveLines: ((Int, Bool, @escaping () -> Void) -> Void)? = nil
    /// Active symbol-keypad page. Drives the page-toggle key label (#+= / 123).
    var symbolPage: Int = 0
    /// Fired by the symbol-mode page-toggle key (slot B position). nil outside
    /// symbol mode / when the host doesn't wire it.
    var onSymbolPagePressed: (() -> Void)? = nil
    var onLanguageSwitchPressed: (() -> Void)? = nil
    /// Render the system keyboard-switch (globe) key at the head of the row.
    /// The host resolves this from `showGlobeKey` **and** iOS's
    /// `needsInputModeSwitchKey`, so this view never has to guess whether a
    /// switch target exists. Defaults to `false` so previews and any caller
    /// that predates the key keep the original 5-key geometry.
    var showGlobeKey: Bool = false
    /// 행 맨 오른쪽(⏎ 옆)의 키보드 내림 키 (이슈 #51). 폭은 자음 키 한 칸 — `dismissWidth` 참조.
    var showDismissKey: Bool = false
    /// 위 그리드의 자음 키 한 칸 폭. 아이패드 분리 배치는 그리드가 화면의 69% 라
    /// `KeyboardMetrics.centerKeyWidth(for: totalWidth)` 보다 좁다 — 그때 `KeyboardView` 가 넘긴다. nil 이면 그 식.
    var gridKeyWidth: CGFloat? = nil
    /// ⏎ 를 키 한 칸 폭으로 (설정 `compactReturnKeyEnabled`). 남는 폭은 스페이스바가 가져간다.
    var compactReturnKey: Bool = false
    var onDismissKeyboardPressed: (() -> Void)? = nil
    var useBimanualLayout: Bool = false
    /// 엔터 왼쪽 끝을 맞출 행 안 x (아이패드 숫자패드 왼쪽 배치 — `KeyboardMetrics.iPadSplitReturnLeadingX`).
    /// nil 이면 예전 폭. 엔터가 줄어든 만큼은 스페이스바가 가져간다(`spaceWidth` 가 나머지를 받음).
    var returnLeadingX: CGFloat? = nil
    var layoutCustomization: LayoutCustomization = LayoutCustomization()
    var onSlotBVowelGestureStart: ((CGPoint) -> Void)? = nil
    var onSlotBVowelGestureMove: ((CGPoint) -> Void)? = nil
    var onSlotBVowelGestureEnd: (() -> Void)? = nil
    /// 줄 높이 — 키보드는 자음 키와 같은 높이(`KeyboardMetrics.keyHeight(for:)`)를 넘긴다.
    var height: CGFloat = KeyboardMetrics.functionRowHeight

    private let spacing: CGFloat = KeyboardMetrics.keySpacing

    /// Label for the 한글-or-ABC / !#1 toggle.
    /// In symbol mode, shows the target letter mode (한글/ABC) the user will return to.
    private var symbolToggleLabel: String {
        if mode.isSymbol {
            return mode.letterMode == .korean ? "한글" : "ABC"
        }
        return "!#1"
    }

    /// Label for the 한/영 toggle (shows the *target* letter mode).
    private var letterToggleLabel: String {
        mode.letterMode == .korean ? "ABC" : "한"
    }

    /// Label for the symbol-page toggle — shows the *target* page (iOS 관례).
    /// Page 0 (숫자판) → "#+=", page 1 (기호판) → "123".
    private var symbolPageToggleLabel: String {
        symbolPage == 0 ? "#+=" : "123"
    }

    /// 현재 모드에서 긋기 펑크 키를 표시할지. 심볼 모드는 항상 OFF (스코프 밖).
    var punctuationEnabledForMode: Bool {
        if mode.isSymbol { return false }
        return mode == .korean
            ? layoutCustomization.koreanPunctuationEnabled
            : layoutCustomization.englishPunctuationEnabled
    }

    enum BodyKind { case bimanual, symbol, longSpace, `default` }

    /// Single source of truth for which body renders. `body` and the
    /// `occupiedWidth` width-invariant seam both read it, so a change to the
    /// branch conditions can't leave the test agreeing with a stale copy of
    /// the rules while the real layout clips.
    var activeBodyKind: BodyKind {
        if useBimanualLayout { return .bimanual }
        // 심볼 모드: 비어있던 슬롯 B 자리에 페이지 토글(#+= / 123) 배치.
        if mode.isSymbol { return .symbol }
        // 펑크 키 OFF이거나 A3 한글 모드(그리드에 임베드 펑크 있음)면 긴 스페이스.
        // 영문 모드는 A3여도 그리드 임베드 없으므로 기본 레이아웃 사용.
        if !punctuationEnabledForMode || (layoutCustomization.slotA == .fullPackage && mode == .korean) {
            return .longSpace
        }
        return .default
    }

    var body: some View {
        switch activeBodyKind {
        case .bimanual:  bimanualLayoutBody
        case .symbol:    symbolLayoutBody
        case .longSpace: longSpaceLayoutBody
        case .default:   defaultLayoutBody
        }
    }

    // MARK: - Symbol layout
    // Same geometry as the default layout, but the slot B position (now placed
    // to the LEFT of the space bar, iOS-style) holds the symbol-page toggle
    // (#+= / 123) instead of the punctuation swipe key.
    // [한글/ABC] [한/영] [#+=/123] [   space   ] [return]

    private var symbolLayoutBody: some View {
        HStack(spacing: spacing) {
            globeKeyIfEnabled

            symbolToggleKey(width: symbolToggleWidth)

            letterToggleKey(width: letterToggleWidth)

            symbolPageToggleKey(width: punctuationWidth)

            SpaceKeyView(
                width: spaceWidth,
                height: height,
                onTap: onSpacePressed,
                onCursorMove: onCursorMoveDelta ?? { _ in },
                onCursorMoveLines: onCursorMoveLines ?? { _, _, _ in }
            )

            FunctionKeyView(
                content: AnyView(
                    Image(systemName: "return")
                        .font(.system(size: 20))
                ),
                width: returnWidth,
                height: height,
                clickKey: .return,
                action: onReturnPressed
            )

            dismissKeyIfEnabled
        }
    }

    // MARK: - Globe key (system keyboard switch)

    /// Head-of-row globe key, present in every non-bimanual body. Emits nothing
    /// when disabled so the surrounding `HStack` keeps its original child and
    /// gap count (`globeChildCount` mirrors this for the width math).
    @ViewBuilder
    private var globeKeyIfEnabled: some View {
        if showGlobeKey {
            FunctionKeyView(
                content: AnyView(
                    Image(systemName: "globe")
                        .font(.system(size: 18))
                ),
                width: globeWidth,
                height: height,
                action: onLanguageSwitchPressed ?? {}
            )
        }
    }

    /// Same narrow width the bimanual layout already uses for its globe.
    var globeWidth: CGFloat {
        KeyboardMetrics.centerKeyWidth(for: totalWidth) * KeyboardMetrics.symbolWidthRatio
    }

    /// Width the globe key removes from the space bar, including its trailing
    /// gap. Zero when hidden, so every width formula below stays correct for
    /// both states without branching.
    var globeReservedWidth: CGFloat {
        showGlobeKey ? globeWidth + spacing : 0
    }

    // MARK: - Dismiss key (키보드 내림, 이슈 #51)

    /// 행 맨 끝의 키보드 내림 키.
    @ViewBuilder
    private var dismissKeyIfEnabled: some View {
        if showDismissKey {
            FunctionKeyView(
                content: AnyView(
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 17))
                ),
                width: dismissWidth,
                height: height,
                action: onDismissKeyboardPressed ?? {}
            )
            .accessibilityLabel("키보드 내리기")
        }
    }

    /// 자음 키 한 칸 폭 (사용자 결정 2026-11-24 1가 · 2가 · 3가 — 예전엔 지구본의 0.8배라 다른 키보다 작았다).
    /// 스페이스바는 예전 몫(`legacyDismissWidth`)만 내고, 늘어난 몫(`dismissGrowth`)은 엔터가 낸다 —
    /// 홈 버튼 아이폰(375pt, 지구본 표시)에서 스페이스바가 한/영 키보다 좁아지지 않게.
    /// `FunctionRowWidthTests.test_dismissKeyGrowthComesFromReturn`
    var dismissWidth: CGFloat {
        gridKeyWidth ?? KeyboardMetrics.centerKeyWidth(for: totalWidth)
    }

    /// 예전 내림 키 폭(지구본의 0.8배) — 스페이스바가 내림 키에 내는 몫.
    var legacyDismissWidth: CGFloat {
        globeWidth * 0.8
    }

    /// 내림 키가 예전보다 늘어난 폭 — 엔터가 낸다. 숨기면 0.
    var dismissGrowth: CGFloat {
        showDismissKey ? max(0, dismissWidth - legacyDismissWidth) : 0
    }

    /// 내림 키가 행에서 차지하는 폭(앞 간격 포함). 숨기면 0.
    var dismissReservedWidth: CGFloat {
        showDismissKey ? dismissWidth + spacing : 0
    }

    // MARK: - Layer keys (레이어 전환 키)
    // 123/한글 · 한/영 · #+=/123 은 누르는 순간 탭 햅틱 대신 레이어 전환 햅틱을 낸다 (이슈 #41).
    // 네 바디가 모두 아래 셋으로만 만들어 `pressFeedback: .layerSwitch` 를 빠뜨릴 자리가 없게 한다.

    /// 123 ↔ 한글/ABC 토글.
    private func symbolToggleKey(width: CGFloat) -> some View {
        FunctionKeyView(
            content: AnyView(
                Text(symbolToggleLabel)
                    .font(KeyboardSettings.shared.keyFont(size: 16, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            ),
            width: width,
            height: height,
            pressFeedback: .layerSwitch,
            action: onToggleSymbolPressed
        )
    }

    /// 한/영 토글.
    private func letterToggleKey(width: CGFloat) -> some View {
        FunctionKeyView(
            content: AnyView(
                Text(letterToggleLabel)
                    .font(KeyboardSettings.shared.keyFont(size: 16, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            ),
            width: width,
            height: height,
            pressFeedback: .layerSwitch,
            action: onToggleLetterPressed
        )
    }

    /// Symbol-page toggle key (#+= / 123). Narrow slot-B width, so the label
    /// uses a slightly smaller font to fit the 3-character labels.
    private func symbolPageToggleKey(width: CGFloat) -> some View {
        FunctionKeyView(
            content: AnyView(
                Text(symbolPageToggleLabel)
                    .font(KeyboardSettings.shared.keyFont(size: 15, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            ),
            width: width,
            height: height,
            pressFeedback: .layerSwitch,
            action: onSymbolPagePressed ?? {}
        )
    }

    // MARK: - Long-space layout (A3 .fullPackage + non-Korean modes)
    // Slot B is dropped and the space bar absorbs the freed width.
    // [123/한글] [한/영] [        space        ] [return]

    private var longSpaceLayoutBody: some View {
        HStack(spacing: spacing) {
            globeKeyIfEnabled

            symbolToggleKey(width: symbolToggleWidth)

            letterToggleKey(width: letterToggleWidth)

            SpaceKeyView(
                width: longSpaceWidth,
                height: height,
                onTap: onSpacePressed,
                onCursorMove: onCursorMoveDelta ?? { _ in },
                onCursorMoveLines: onCursorMoveLines ?? { _, _, _ in }
            )

            FunctionKeyView(
                content: AnyView(
                    Image(systemName: "return")
                        .font(.system(size: 20))
                ),
                width: returnWidth,
                height: height,
                clickKey: .return,
                action: onReturnPressed
            )

            dismissKeyIfEnabled
        }
    }

    /// Space bar absorbs the slot B punctuation key + 1 internal gap.
    var longSpaceWidth: CGFloat {
        spaceWidth + punctuationWidth + spacing
    }

    // MARK: - Default layout
    // [123/한글] [한/영] [   space   ] [긋기 .] [return]

    private var defaultLayoutBody: some View {
        HStack(spacing: spacing) {
            globeKeyIfEnabled

            // Symbol toggle (123/한글)
            symbolToggleKey(width: symbolToggleWidth)

            // Letter toggle (한/영)
            letterToggleKey(width: letterToggleWidth)

            // Space bar
            SpaceKeyView(
                width: spaceWidth,
                height: height,
                onTap: onSpacePressed,
                onCursorMove: onCursorMoveDelta ?? { _ in },
                onCursorMoveLines: onCursorMoveLines ?? { _, _, _ in }
            )

            // Slot B — punctuation (B2) or vowel key (B1) per layout customization.
            slotBKey(width: punctuationWidth)

            // Return button
            FunctionKeyView(
                content: AnyView(
                    Image(systemName: "return")
                        .font(.system(size: 20))
                ),
                width: returnWidth,
                height: height,
                clickKey: .return,
                action: onReturnPressed
            )

            dismissKeyIfEnabled
        }
    }

    /// Renders the slot B key based on layoutCustomization.slotB.
    /// `.punctuation` → tap=. swipe ←=? →=! ↑=, ↓=.
    /// `.vowelKey` → tap=ㆍ + 8-direction single-stroke vowels.
    /// 영문 모드는 자음드래그 모음 입력 흐름이 없으므로 slotB == .vowelKey 무시하고
    /// 강제로 punctuation 사용. 한글 모드는 사용자 설정 그대로.
    @ViewBuilder
    private func slotBKey(width: CGFloat) -> some View {
        let effectiveSlotB: SlotBPreset = mode == .korean ? layoutCustomization.slotB : .punctuation
        switch effectiveSlotB {
        case .punctuation:
            let slots = mode == .korean
                ? layoutCustomization.koreanPunctuationSlots
                : layoutCustomization.englishPunctuationSlots
            PunctuationSwipeKey(
                width: width,
                height: height,
                slots: slots,
                onPunctuation: onPunctuation
            )
        case .vowelKey:
            SlotBVowelKey(
                width: width,
                height: height,
                onGestureStart: onSlotBVowelGestureStart ?? { _ in },
                onGestureMove: onSlotBVowelGestureMove ?? { _ in },
                onGestureEnd: onSlotBVowelGestureEnd ?? {}
            )
        }
    }

    // MARK: - Bimanual layout
    // Layout: [🌐] [한글/123] [한/영] [   space   ] [긋기 .] [return]

    private var bimanualLayoutBody: some View {
        HStack(spacing: spacing) {
            // Language switch key (globe)
            if showGlobeKey {
                FunctionKeyView(
                    content: AnyView(
                        Image(systemName: "globe")
                            .font(.system(size: 18))
                    ),
                    width: bimanualGlobeWidth,
                    height: height,
                    action: onLanguageSwitchPressed ?? {}
                )
            }

            // Mode toggle (한글/123)
            symbolToggleKey(width: bimanualToggleWidth)

            // Letter toggle (한/영)
            letterToggleKey(width: bimanualPunctuationWidth)

            // Space bar (takes remaining width)
            SpaceKeyView(
                width: bimanualSpaceWidth,
                height: height,
                onTap: onSpacePressed,
                onCursorMove: onCursorMoveDelta ?? { _ in },
                onCursorMoveLines: onCursorMoveLines ?? { _, _, _ in }
            )

            // Slot B — symbol-page toggle in symbol mode, else punctuation/vowel per customization.
            if mode.isSymbol {
                symbolPageToggleKey(width: bimanualPunctuationWidth)
            } else {
                slotBKey(width: bimanualPunctuationWidth)
            }

            // Return key
            FunctionKeyView(
                content: AnyView(
                    Image(systemName: "return")
                        .font(.system(size: 20))
                ),
                width: returnWidth,
                height: height,
                clickKey: .return,
                action: onReturnPressed
            )

            dismissKeyIfEnabled
        }
    }

    // MARK: - Width invariant (test seam)

    /// Total width the active body's children + inter-key gaps occupy.
    /// Every body sizes its children to sum *exactly* to `effectiveTotalWidth`;
    /// if this drifts, the rightmost key (return) overflows and is clipped —
    /// see the `effectiveTotalWidth` comment below. Adding a child to a body
    /// changes its gap count, which is the easy way to break this, so
    /// `FunctionRowWidthTests` locks it for every body × globe on/off.
    var occupiedWidth: CGFloat {
        let globeChild: CGFloat = showGlobeKey ? 1 : 0
        let dismissChild: CGFloat = showDismissKey ? 1 : 0
        let dismissContent: CGFloat = showDismissKey ? dismissWidth : 0
        let children: CGFloat
        let content: CGFloat
        switch activeBodyKind {
        case .bimanual:
            children = 5 + globeChild
            content = (showGlobeKey ? bimanualGlobeWidth : 0)
                + bimanualToggleWidth + bimanualPunctuationWidth
                + bimanualSpaceWidth + bimanualPunctuationWidth + returnWidth
        case .symbol:
            children = 5 + globeChild
            content = (showGlobeKey ? globeWidth : 0)
                + symbolToggleWidth + letterToggleWidth
                + punctuationWidth + spaceWidth + returnWidth
        case .longSpace:
            children = 4 + globeChild
            content = (showGlobeKey ? globeWidth : 0)
                + symbolToggleWidth + letterToggleWidth + longSpaceWidth + returnWidth
        case .default:
            children = 5 + globeChild
            content = (showGlobeKey ? globeWidth : 0)
                + symbolToggleWidth + letterToggleWidth
                + spaceWidth + punctuationWidth + returnWidth
        }
        let allChildren = children + dismissChild
        return content + dismissContent + spacing * (allChildren - 1)
    }

    /// Exposed alongside `occupiedWidth` so tests can assert the two match.
    var availableWidth: CGFloat { effectiveTotalWidth }

    // MARK: - Default layout widths

    /// The KeyboardView wraps its VStack in `.padding(KeyboardMetrics.keySpacing)`,
    /// which steals `2 * spacing` from the horizontal axis. The grid above us
    /// absorbs that slack via its center-key formula (8 internal gaps), but the
    /// function row's child widths sum *exactly* to `totalWidth`, so without
    /// compensating here the rightmost child (return key) overflows and gets
    /// clipped. Subtract the outer padding once so all downstream math fits.
    var effectiveTotalWidth: CGFloat {
        max(0, totalWidth - spacing * 2)
    }

    var returnWidth: CGFloat {
        let standard = compactReturnKey
            ? min(baseReturnWidth, KeyboardMetrics.centerKeyWidth(for: totalWidth))
            : baseReturnWidth
        // 아이패드 숫자패드 왼쪽 배치 맞춤은 줄이기만 한다 — 「엔터 키 좁게」가 더 좁으면 그것.
        // 맞춘 엔터는 내림 키 앞에서 끝나므로 내림 키가 커진 만큼 이미 줄어 있다.
        if let aligned = alignedReturnWidth { return min(aligned, standard) }
        // 내림 키가 커진 몫은 엔터가 낸다. 다만 키 한 칸보다는 안 줄이고, 모자란 몫은 스페이스바가 낸다
        // (「엔터 키 좁게」를 켜면 엔터가 이미 한 칸이라 그 몫은 모두 스페이스바).
        let oneKey = min(standard, KeyboardMetrics.centerKeyWidth(for: totalWidth))
        return max(standard - dismissGrowth, oneKey)
    }

    /// 아이패드 분리 배치에서 엔터를 그리드 ㅍ 키 왼쪽 끝 ~ 내림 키 앞으로 (사용자 결정 2026-11-21).
    /// 그리드는 화면 폭의 69% 인데 `baseReturnWidth` 는 화면 전체를 그리드로 친 키 크기라 엔터가 넓었다.
    /// 양손 · 심볼 행은 다른 배치라 쓰지 않고, 예전보다 넓어지거나 0 이하가 되면 예전 폭.
    var alignedReturnWidth: CGFloat? {
        guard let x = returnLeadingX, !useBimanualLayout, !mode.isSymbol else { return nil }
        let width = effectiveTotalWidth - dismissReservedWidth - x
        guard width > 0, width < baseReturnWidth else { return nil }
        return width
    }

    /// 좁히지 않은 ⏎ 폭(원모아 `standardReturnWidth`). 긋기 펑크 폭은 이 값으로 정한다 — 좁힌 폭으로 정하면 펑크 키까지 커진다.
    var baseReturnWidth: CGFloat {
        let centerKeyWidth = KeyboardMetrics.centerKeyWidth(for: totalWidth)
        let usesWideBackspace = layoutCustomization.slotA == .fullPackage
            || (mode.isSymbol && layoutCustomization.slotA != .vowel)
            || (mode == .korean && !layoutCustomization.koreanPunctuationEnabled)
        if usesWideBackspace {
            // 확장형(A3) / classic11 symbol / 한글 펑크OFF: 2셀 너비로 백스페이스와 정렬.
            return KeyboardMetrics.keyWidth(forBackspaceWideAt: 0, centerKeyWidth: centerKeyWidth)
        }
        // Default (Korean and English): use the Korean 7-col formula so the
        // enter key is the same pixel width in both modes. The space bar
        // absorbs the difference in English mode.
        let sideWidth = centerKeyWidth * KeyboardMetrics.symbolWidthRatio
        return sideWidth + centerKeyWidth + KeyboardMetrics.keySpacing
    }

    var availableWidthWithoutReturn: CGFloat {
        // Default layout: 5 children (toggles + space + punct + return) → 4 internal gaps.
        max(0, effectiveTotalWidth - baseReturnWidth - spacing * 4)
    }

    var symbolToggleWidth: CGFloat {
        let centerKeyWidth = KeyboardMetrics.centerKeyWidth(for: totalWidth)
        return centerKeyWidth * KeyboardMetrics.symbolWidthRatio * 1.3
    }

    var letterToggleWidth: CGFloat {
        KeyboardMetrics.centerKeyWidth(for: totalWidth)
    }

    var punctuationWidth: CGFloat {
        availableWidthWithoutReturn * 0.16
    }

    var spaceWidth: CGFloat {
        // 5 children → 4 internal gaps; the optional globe key adds a 6th child
        // and a 5th gap, both folded into `globeReservedWidth`. The space bar
        // alone absorbs it so the punctuation key keeps its size either way.
        let consumedByOthers = globeReservedWidth + dismissReservedWidth + symbolToggleWidth
            + letterToggleWidth + punctuationWidth + returnWidth
        return max(0, effectiveTotalWidth - consumedByOthers - spacing * 4)
    }

    // MARK: - Bimanual layout widths

    var bimanualGlobeWidth: CGFloat {
        let centerKeyWidth = KeyboardMetrics.centerKeyWidth(for: totalWidth)
        return centerKeyWidth * KeyboardMetrics.symbolWidthRatio
    }

    var bimanualToggleWidth: CGFloat {
        let centerKeyWidth = KeyboardMetrics.centerKeyWidth(for: totalWidth)
        return centerKeyWidth * 1.2
    }

    var bimanualPunctuationWidth: CGFloat {
        let centerKeyWidth = KeyboardMetrics.centerKeyWidth(for: totalWidth)
        return centerKeyWidth * KeyboardMetrics.symbolWidthRatio
    }

    var bimanualSpaceWidth: CGFloat {
        // Bimanual layout: 6 children (globe + toggle + letterToggle + space + slotB + return)
        // → 5 internal gaps, or 5 children / 4 gaps when the globe is hidden.
        // Uses effectiveTotalWidth to compensate for parent padding.
        let globeReserved = showGlobeKey ? bimanualGlobeWidth + spacing : 0
        let fixedWidths = globeReserved + dismissReservedWidth + bimanualToggleWidth
            + bimanualPunctuationWidth * 2 + returnWidth
        return max(0, effectiveTotalWidth - fixedWidths - spacing * 4)
    }
}

// MARK: - Function key press fill

/// 기능행 키(스페이스 · 엔터 · 한/영 · 123 · 긋기 펑크 · 모음 키) 바탕. 눌림 표시는 자음 키(`KeyView`)와 같다
/// — 반대쪽 키 색(기능키 색 → 일반 키 색)으로 바꾸고, 누른 때부터 `KeyView.minimumPressDisplay`(0.08초)는 보인다.
/// 예전엔 투명도 70%만 낮춰 뒤 바탕(`systemGray6`)과 거의 같아 티가 안 났다(사용자 제보 2026-11-22, 아이패드 스페이스바).
struct FunctionKeyPressFill: View {
    let isPressed: Bool
    @State private var pressLinger = false
    @State private var pressCount = 0

    /// 눌림 여부 → 바탕 색. `FunctionKeyPressFillTests` 가 고정한다.
    static func fillColor(pressed: Bool, settings: KeyboardSettings = .shared) -> Color {
        pressed ? settings.resolvedKeyBackground : settings.resolvedFunctionKeyBackground
    }

    var body: some View {
        // 바탕은 원모아 `keySurface` 로 — 리퀴드 글래스를 켜면 기능행도 유리 (원모아 v2.4.0 합침).
        // 누른 색은 새모아 규칙 그대로 반대쪽 키 색(일반 키 색).
        let settings = KeyboardSettings.shared
        keySurface(settings.resolvedFunctionKeyBackground,
                   pressed: (isPressed || pressLinger) ? settings.resolvedKeyBackground : nil)
            .onChange(of: isPressed) { _, pressed in
                // 원모아 v2.4.0 자음 키와 같은 규칙 — 최소 표시 시간을 **누른 때부터** 재고, 늦게 온 해제는
                // 누름 번호로 거른다(뗀 때부터 재면 연타 중 눌림이 이어져 깜빡이지 않음).
                guard pressed else { return }
                pressLinger = true
                pressCount += 1
                let press = pressCount
                DispatchQueue.main.asyncAfter(deadline: .now() + KeyView.minimumPressDisplay) {
                    if pressCount == press { pressLinger = false }
                }
            }
    }
}

// MARK: - Punctuation swipe key

/// 5개 슬롯(tap/←/→/↑/↓)을 외부에서 주입받는 긋기 펑크 키.
/// 빈 문자열("") 슬롯은 미리보기에서 숨김 + 드래그/탭 시 입력 무시.
struct PunctuationSwipeKey: View {
    /// 누르는 순간의 햅틱 (이슈 #23). 생성 지점이 많아 환경 값으로 주입한다.
    @Environment(\.keyPressFeedback) private var keyPressFeedback
    let width: CGFloat
    let height: CGFloat
    let slots: PunctuationSlots
    let onPunctuation: (String) -> Void

    @State private var isPressed = false
    @State private var didDrag = false

    private static let dragThreshold: CGFloat = 12

    private var fg: Color { KeyboardSettings.shared.resolvedKeyText }

    /// 글자 수에 따라 미리보기 폰트 축소. 1자=16/9, 2자=12/8, 3자+=10/7.
    private func mainFontSize(for text: String) -> CGFloat {
        switch text.count {
        case 0, 1: return 16
        case 2:    return 12
        default:   return 10
        }
    }
    private func hintFontSize(for text: String) -> CGFloat {
        switch text.count {
        case 0, 1: return 9
        case 2:    return 8
        default:   return 7
        }
    }

    @ViewBuilder
    private func hint(_ text: String) -> some View {
        if text.isEmpty {
            Text(" ").font(.system(size: 9)).foregroundColor(.clear)
        } else {
            Text(text).font(.system(size: hintFontSize(for: text))).foregroundColor(fg.opacity(0.5))
        }
    }

    @ViewBuilder
    private func main(_ text: String) -> some View {
        if text.isEmpty {
            Text(" ").font(.system(size: 16, weight: .medium)).foregroundColor(.clear)
        } else {
            Text(text).font(KeyboardSettings.shared.keyFont(size: mainFontSize(for: text), weight: .medium)).foregroundColor(fg)
        }
    }

    var body: some View {
        VStack(spacing: 1) {
            hint(slots.up)
            HStack(spacing: 4) {
                hint(slots.left)
                main(slots.tap)
                hint(slots.right)
            }
            hint(slots.down)
        }
        .frame(width: width, height: height)
        .background(
            FunctionKeyPressFill(isPressed: isPressed)
        )
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !isPressed { isPressed = true; keyPressFeedback(.key) }
                    if !didDrag {
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if abs(dx) >= Self.dragThreshold || abs(dy) >= Self.dragThreshold {
                            didDrag = true
                            let symbol: String
                            if abs(dx) > abs(dy) {
                                symbol = dx > 0 ? slots.right : slots.left
                            } else {
                                symbol = dy > 0 ? slots.down : slots.up
                            }
                            // 빈 슬롯 가드 — 입력 안 함
                            if !symbol.isEmpty {
                                onPunctuation(symbol)
                            }
                        }
                    }
                }
                .onEnded { _ in
                    isPressed = false
                    if !didDrag {
                        if !slots.tap.isEmpty {
                            onPunctuation(slots.tap)
                        }
                    }
                    didDrag = false
                }
        )
        // 누르는 순간 햅틱·눌림 표시를 SwiftUI 인식 대기(하단 ~0.75초) 없이 — `EarlyTouch.swift`.
        .earlyPress(
            onPress: { _ in if !isPressed { isPressed = true; keyPressFeedback(.key) } },
            isStillPressed: { isPressed },
            onUnhandledRelease: { isPressed = false; didDrag = false }
        )
    }
}

// MARK: - Slot B vowel key (B1 preset)

/// 슬롯 B `.vowelKey` 프리셋. tap = ㆍ; 드래그 = 자음 키와 동일한 멀티 스트로크
/// 모음 파이프라인 (GestureAnalyzer + VowelResolver). 단일 스트로크 ㅏ/ㅓ/ㅗ/ㅜ
/// 부터 합성 모음 ㅑ/ㅕ/ㅛ/ㅠ/ㅒ/ㅖ/ㅢ/ㅘ/ㅙ/ㅚ/ㅝ/ㅞ/ㅟ 까지 모두 지원.
/// 뷰는 제스처 포인트만 ViewModel 로 전달한다 — 방향 판정은 ViewModel 에서.
struct SlotBVowelKey: View {
    let width: CGFloat
    let height: CGFloat
    let onGestureStart: (CGPoint) -> Void
    let onGestureMove: (CGPoint) -> Void
    let onGestureEnd: () -> Void

    @State private var isPressed = false

    private var fg: Color { KeyboardSettings.shared.resolvedKeyText }

    var body: some View {
        // 삼성 순정 모아키의 통합 모음 키 라벨(ㅣ·ㅡ / 모음)과 동일한 표기.
        // 방향별 파생 힌트(ㅗㅓㅏㅜ)보다 "천지인 모음 키"라는 정체가 먼저 읽힌다.
        VStack(spacing: 1) {
            Text("ㅣㆍㅡ").font(KeyboardSettings.shared.keyFont(size: 14, weight: .medium)).foregroundColor(fg)
            Text("모음").font(.system(size: 9)).foregroundColor(fg.opacity(0.6))
        }
        .frame(width: width, height: height)
        .background(
            FunctionKeyPressFill(isPressed: isPressed)
        )
        .gesture(
            // Named coordinate space ("keyboardPreview") so points are in the
            // keyboard's frame, not the key's local frame. Used by settings
            // preview for opposite-side bubble positioning. Falls back to
            // local coords if the named space isn't on an ancestor (it's
            // declared on KeyboardView's root, present in both production
            // and preview).
            DragGesture(minimumDistance: 0, coordinateSpace: .named("keyboardPreview"))
                .onChanged { value in
                    if !isPressed {
                        isPressed = true
                        onGestureStart(value.startLocation)
                    }
                    onGestureMove(value.location)
                }
                .onEnded { _ in
                    isPressed = false
                    onGestureEnd()
                }
        )
        .earlyPress(
            onPress: { point in
                guard !isPressed else { return }
                isPressed = true
                onGestureStart(point)
            },
            isStillPressed: { isPressed },
            onUnhandledRelease: { isPressed = false }
        )
    }
}

/// Drives continuous cursor movement while the space bar is held pushed in one
/// direction. `DragGesture.onChanged` only fires while the finger *moves*, so a
/// held-still finger produces no events — a repeating timer is required to keep
/// the cursor moving. The repeat accelerates the longer the direction is held.
///
/// Timer follows the project rule (CLAUDE.md): `[weak self]` capture and
/// `RunLoop.main.add(forMode: .common)` so it keeps firing during UI tracking
/// and can't retain the view. Held by SpaceKeyView via `@State` (a plain
/// reference type — it drives no view updates, so no ObservableObject needed).
final class SpaceCursorRepeater {
    /// Called on each repeat tick with the direction (+1 forward / -1 back).
    var onStep: ((Int) -> Void)?

    private var timer: Timer?
    private var direction: Int = 0
    private var interval: TimeInterval = 0.14
    private var minInterval: TimeInterval = 0.045

    private static let accelerationFactor: TimeInterval = 0.85

    /// Begin (or redirect) continuous movement. No-op if already repeating in
    /// the same direction, so repeated onChanged calls don't restart the ramp.
    /// The ramp (start interval → floor) comes from the user's
    /// `cursorRepeatSpeed` setting, read fresh on each start.
    func start(direction dir: Int) {
        guard dir != 0 else { stop(); return }
        if timer != nil && direction == dir { return }
        stop()
        direction = dir
        let ramp = KeyboardSettings.shared.cursorRepeatInterval
        interval = ramp.initial
        minInterval = ramp.min
        scheduleNext()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        direction = 0
    }

    var isRunning: Bool { timer != nil }

    private func scheduleNext() {
        let t = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.onStep?(self.direction)
            self.interval = max(self.minInterval, self.interval * Self.accelerationFactor)
            self.scheduleNext()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit { stop() }
}

/// 누른 채 끄는 손가락을 글자 · 줄 걸음으로 나눈다 — 한 번 누른 채 좌우 · 위아래를 자유롭게 (사용자 결정 2027-01-02 21,
/// 예전엔 처음 축으로 고정). 걸음마다 기준점이 따라가 같은 자리에서 떨어도 오가지 않고, 다른 축으로 조금 샌 것
/// (걸음마다 `driftPerStep` 까지)은 버려서 곧게 끌면 곧게 간다.
struct SpaceCursorTracker {
    static let pointsPerCharacter: CGFloat = 12
    static let driftPerStep = CGSize(width: 6, height: 4)

    private var base: CGSize

    init(at translation: CGSize) { base = translation }

    mutating func update(_ translation: CGSize) -> (characters: Int, lines: Int) {
        let characters = Int((translation.width - base.width) / Self.pointsPerCharacter)
        let lines = Int((translation.height - base.height) / SpaceVerticalCursorDrag.pointsPerLine)
        base.width += CGFloat(characters) * Self.pointsPerCharacter
        base.height += CGFloat(lines) * SpaceVerticalCursorDrag.pointsPerLine
        if characters != 0, lines == 0 {
            base.height += Self.clamp(translation.height - base.height, Self.driftPerStep.height * CGFloat(abs(characters)))
        } else if lines != 0, characters == 0 {
            base.width += Self.clamp(translation.width - base.width, Self.driftPerStep.width * CGFloat(abs(lines)))
        }
        return (characters, lines)
    }

    private static func clamp(_ value: CGFloat, _ limit: CGFloat) -> CGFloat { max(-limit, min(limit, value)) }
}

/// 스페이스바 위아래 끌기 → 줄 이동 (새모아 2027-01-01).
/// 줄 이동은 커서 앞뒤 글을 읽어 계산하는데, 방금 옮긴 것이 그 글에 늦게 반영되므로 `minInterval` 간격을 두고
/// 그 사이 밀린 줄은 한 번에 옮긴다. 뷰 갱신 없음(`@State` 로 든 참조형).
final class SpaceVerticalCursorDrag {
    enum Axis { case horizontal, vertical }

    static let horizontalThreshold: CGFloat = 8
    static let pointsPerLine: CGFloat = 20
    /// 이만큼 넘게 위아래로 끌었으면 옮길 줄이 없었어도 일부러 끈 것 — 공백을 넣지 않는다.
    static let deliberateDistance: CGFloat = 40
    static let minInterval: TimeInterval = 0.08

    /// (줄 수, 이번 끌기의 첫 이동인가)
    var onMove: ((Int, Bool) -> Void)?
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    private var targetLines = 0
    private var reportedLines = 0
    private var lastMoveAt: TimeInterval?
    private var pending: Timer?

    static func axis(for translation: CGSize) -> Axis? {
        let dx = abs(translation.width), dy = abs(translation.height)
        if dy >= pointsPerLine && dy > dx { return .vertical }
        if dx >= horizontalThreshold && dx >= dy { return .horizontal }
        return nil
    }

    func add(lines: Int) {
        guard lines != 0 else { return }
        targetLines += lines
        moveIfDue()
    }

    func reset() {
        pending?.invalidate()
        pending = nil
        targetLines = 0
        reportedLines = 0
        lastMoveAt = nil
    }

    private func moveIfDue() {
        let delta = targetLines - reportedLines
        guard delta != 0 else { return }
        if let last = lastMoveAt {
            let wait = Self.minInterval - (now() - last)
            if wait > 0 {
                guard pending == nil else { return }
                let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
                    self?.pending = nil
                    self?.moveIfDue()
                }
                RunLoop.main.add(timer, forMode: .common)
                pending = timer
                return
            }
        }
        let isFirst = lastMoveAt == nil
        lastMoveAt = now()
        reportedLines = targetLines
        onMove?(delta, isFirst)
    }

    deinit { pending?.invalidate() }
}

struct SpaceKeyView: View {
    /// 누르는 순간의 햅틱 (이슈 #23). 생성 지점이 많아 환경 값으로 주입한다.
    @Environment(\.keyPressFeedback) private var keyPressFeedback
    let width: CGFloat
    let height: CGFloat
    let onTap: () -> Void
    let onCursorMove: (Int) -> Void
    var onCursorMoveLines: (Int, Bool, @escaping () -> Void) -> Void = { _, _, _ in }

    @State private var isPressed = false
    @State private var didDrag = false
    @State private var tracker = SpaceCursorTracker(at: .zero)
    @State private var repeater = SpaceCursorRepeater()
    /// 처음 문턱을 넘은 쪽. 위아래로 시작했어도 좌우로 한 글자 옮기면 `.horizontal` — 양끝 연속 이동은 그때부터.
    @State private var dragAxis: SpaceVerticalCursorDrag.Axis?
    @State private var verticalDrag = SpaceVerticalCursorDrag()
    /// 누름 하나의 흐름 + 개발자 리포트 「스페이스」 줄 (새모아 2026-11-30, 아이패드 미니 펜슬).
    @State private var trace = SpaceKeyTrace()
    /// Which edge zone is currently driving auto-repeat (0 = none, -1 left,
    /// +1 right). Drives the edge-zone highlight so the user sees when the
    /// space bar has flipped into continuous-scroll mode.
    @State private var activeRepeatDirection: Int = 0

    /// Fraction of the space-bar width at each end that acts as the auto-repeat
    /// zone. Proportional (not absolute pt) so it scales to small phones —
    /// holding the finger in the outer 15% of the bar repeats in that direction.
    private static let edgeZoneFraction: CGFloat = 0.15

    private var themeTextColor: Color {
        KeyboardSettings.shared.resolvedKeyText
    }

    /// One auto-repeat edge zone: a tint + directional chevron, both derived
    /// from the theme text color (`resolvedKeyText`) so they track theme/custom
    /// color changes and always contrast with the space-bar background — no
    /// hardcoded accent. Dim when idle, bright when the finger is inside it
    /// (continuous-scroll active).
    @ViewBuilder
    private func edgeZone(side: Int) -> some View {
        let active = activeRepeatDirection == side
        ZStack {
            // Very light zone wash just to delineate the region; the chevron is
            // the real indicator. Both derive from the theme text color.
            Rectangle()
                .fill(themeTextColor.opacity(active ? 0.18 : 0.06))
            // Chevron in the theme text color as-is: full opacity when the
            // finger is in this zone (continuous-scroll on), dimmed otherwise
            // so both zones stay discoverable while dragging.
            Image(systemName: side < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(themeTextColor.opacity(active ? 1.0 : 0.4))
        }
        .frame(width: width * Self.edgeZoneFraction)
    }

    var body: some View {
        Text("space")
            .font(KeyboardSettings.shared.keyFont(size: 16))
            // 좁은 배치(가운데 하한 + 지구본·내림 키)에서 "spac/e" 로 접히지 않게 — 맞으면 그대로.
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundColor(themeTextColor.opacity(0.6))
            .frame(width: width, height: height)
            .background(
                ZStack {
                    FunctionKeyPressFill(isPressed: isPressed)
                    // While dragging for cursor movement, reveal BOTH edge zones
                    // so the user can see where to aim before reaching one — the
                    // zones are invisible at rest. Each zone shows a chevron in
                    // the theme text color (guaranteed contrast, unlike accent);
                    // the active zone (finger inside) brightens to confirm
                    // continuous-scroll is engaged. Only shows once a drag starts,
                    // so a plain space tap never flashes.
                    if didDrag && dragAxis == .horizontal {
                        HStack(spacing: 0) {
                            edgeZone(side: -1)
                            Spacer(minLength: 0)
                            edgeZone(side: 1)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: KeyboardMetrics.keyCornerRadius))
                    }
                }
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        TouchLatencyProbe.recordRecognition(label: "space")
                        trace.swiftUIChanged(wasPressed: isPressed)
                        if !isPressed { isPressed = true; keyPressFeedback(.space) }
                        // When the cursor-by-drag toggle is off, never enter
                        // drag mode — small finger movements (past the threshold)
                        // would otherwise suppress the onTap fallback in
                        // `onEnded`, dropping the space input on the floor.
                        guard KeyboardSettings.shared.cursorMoveBySpaceDragEnabled else { return }
                        if !didDrag, let axis = SpaceVerticalCursorDrag.axis(for: value.translation) {
                            didDrag = true
                            dragAxis = axis
                            // 좌우로 시작하면 여기까지 처진 높이를 버리고, 위아래로 시작하면 옆으로 샌 폭을 버린다.
                            tracker = SpaceCursorTracker(at: axis == .horizontal
                                ? CGSize(width: 0, height: value.translation.height)
                                : CGSize(width: value.translation.width, height: 0))
                            onCursorMoveLines(0, true) {}
                            let pressTrace = trace
                            repeater.onStep = { step in
                                pressTrace.didMoveCursor = true
                                onCursorMove(step)
                            }
                            verticalDrag.reset()
                            verticalDrag.onMove = { lines, _ in
                                onCursorMoveLines(lines, false) { pressTrace.didMoveCursor = true }
                            }
                        }
                        guard didDrag else { return }
                        // Auto-repeat zone is defined by finger POSITION within
                        // the bar (outer 15% each end), not absolute drag
                        // distance — so it scales to any bar width. location.x
                        // is in the key's local space and can run past the
                        // edges when the finger leaves the bar.
                        // 손가락이 바에서 위아래로 멀어졌으면(줄을 옮기는 중) 연속 이동하지 않는다.
                        let locX = value.location.x
                        let isNearBar = value.location.y > -height && value.location.y < height * 2
                        var direction = 0
                        if dragAxis == .horizontal, isNearBar {
                            if locX <= width * Self.edgeZoneFraction { direction = -1 }
                            if locX >= width * (1 - Self.edgeZoneFraction) { direction = 1 }
                        }
                        if activeRepeatDirection != direction { activeRepeatDirection = direction }
                        if direction != 0 {
                            repeater.start(direction: direction)
                            return
                        }
                        // Middle: precise distance-based stepping. Stop any
                        // active repeat and re-baseline so returning to the
                        // middle doesn't produce a jump.
                        if repeater.isRunning {
                            repeater.stop()
                            tracker = SpaceCursorTracker(at: value.translation)
                        }
                        let step = tracker.update(value.translation)
                        verticalDrag.add(lines: step.lines)
                        if step.characters != 0 {
                            if dragAxis != .horizontal { dragAxis = .horizontal }
                            trace.didMoveCursor = true
                            onCursorMove(step.characters)
                        }
                    }
                    .onEnded { value in
                        isPressed = false
                        repeater.stop()
                        activeRepeatDirection = 0
                        verticalDrag.reset()
                        // 위아래로 일부러 끌었는데 옮길 줄이 없었던 것 — 공백을 넣지 않는다.
                        if dragAxis == .vertical,
                           abs(value.translation.height) >= SpaceVerticalCursorDrag.deliberateDistance {
                            trace.didMoveCursor = true
                        }
                        // 끌었어도 커서가 한 칸도 안 움직였으면 공백 — 8~12pt 미끄러짐(펜슬 탭 등)이
                        // 공백도 커서 이동도 없이 사라지던 것 (새모아 2026-11-30).
                        if trace.swiftUIEnded(didDrag: didDrag, translationX: value.translation.width) {
                            onTap()
                        }
                        didDrag = false
                        dragAxis = nil
                    }
            )
            .earlyPress(
                onPress: { _ in if !isPressed { isPressed = true; keyPressFeedback(.space) } },
                isStillPressed: { isPressed },
                onUnhandledRelease: {
                    // 스페이스를 넣지 않고 연속 이동만 멈춘다.
                    trace.unhandledRelease()
                    isPressed = false
                    repeater.stop()
                    activeRepeatDirection = 0
                    didDrag = false
                    dragAxis = nil
                    verticalDrag.reset()
                },
                onPressTouch: { type, _ in trace.earlyPressed(touchType: type) },
                onReleaseTouch: { trace.released(at: $0) }
            )
    }
}

struct FunctionKeyView: View {
    /// 누르는 순간의 햅틱 (이슈 #23). 생성 지점이 많아 환경 값으로 주입한다.
    @Environment(\.keyPressFeedback) private var keyPressFeedback
    /// 레이어 전환 키의 누름 피드백 (이슈 #41) — `pressFeedback == .layerSwitch` 일 때 탭 대신.
    @Environment(\.layerSwitchPressFeedback) private var layerSwitchPressFeedback
    let content: AnyView
    let width: CGFloat
    let height: CGFloat
    /// 누르는 순간 어떤 피드백을 낼지. 한/영 · 123/한글 · #+=/123 만 `.layerSwitch`.
    var pressFeedback: KeyPressFeedbackKind = .tap
    var clickKey: ClickKey = .key
    let action: () -> Void

    @State private var isPressed = false

    /// SwiftUI 첫 `onChanged` 와 `earlyPress` 중 먼저 온 쪽이 한 번만 부른다 — 두 경로가 같은
    /// 함수를 타야 피드백 종류가 갈라지지 않는다.
    private func beginPress() {
        guard !isPressed else { return }
        isPressed = true
        Self.pressFeedbackAction(for: pressFeedback,
                                 tap: { keyPressFeedback(clickKey) },
                                 layerSwitch: layerSwitchPressFeedback)()
    }

    /// 누름 피드백 종류 → 부를 클로저 (이슈 #41). 두 갈래를 바꿔 쓰면 모든 기능키가 엉뚱한 진동을
    /// 내므로 `LayerSwitchHapticWiringTests` 가 고정한다.
    static func pressFeedbackAction(for kind: KeyPressFeedbackKind,
                                    tap: @escaping () -> Void,
                                    layerSwitch: @escaping () -> Void) -> () -> Void {
        switch kind {
        case .tap:         return tap
        case .layerSwitch: return layerSwitch
        }
    }


    private var themeTextColor: Color {
        KeyboardSettings.shared.resolvedKeyText
    }

    var body: some View {
        content
            .foregroundColor(themeTextColor)
            .frame(width: width, height: height)
            .background(
                FunctionKeyPressFill(isPressed: isPressed)
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in beginPress() }
                    .onEnded { _ in
                        isPressed = false
                        action()
                    }
            )
            .earlyPress(
                onPress: { _ in beginPress() },
                isStillPressed: { isPressed },
                onUnhandledRelease: { isPressed = false }
            )
    }
}

#Preview {
    VStack(spacing: 20) {
        Text("Korean Mode (default)")
            .font(.headline)
        FunctionRowView(
            totalWidth: 350,
            mode: .korean,
            onToggleSymbolPressed: { print("Symbol") },
            onToggleLetterPressed: { print("Letter") },
            onSpacePressed: { print("Space") },
            onPunctuation: { print("Punct: \($0)") },
            onReturnPressed: { print("Return") }
        )

        Text("Symbol Mode (default)")
            .font(.headline)
        FunctionRowView(
            totalWidth: 350,
            mode: .symbolFromKorean,
            onToggleSymbolPressed: { print("Symbol") },
            onToggleLetterPressed: { print("Letter") },
            onSpacePressed: { print("Space") },
            onPunctuation: { print("Punct: \($0)") },
            onReturnPressed: { print("Return") }
        )

        Text("English Mode (default)")
            .font(.headline)
        FunctionRowView(
            totalWidth: 350,
            mode: .english,
            onToggleSymbolPressed: { print("Symbol") },
            onToggleLetterPressed: { print("Letter") },
            onSpacePressed: { print("Space") },
            onPunctuation: { print("Punct: \($0)") },
            onReturnPressed: { print("Return") }
        )
    }
    .padding()
    .background(Color(.systemGray6))
}
