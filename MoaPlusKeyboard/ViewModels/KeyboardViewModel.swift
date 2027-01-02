import SwiftUI
import Combine
import CoreText

// MARK: - Shift State

enum ShiftState: Equatable {
    case off
    case on        // single shot — auto-disables after one letter
    case locked    // caps lock — stays on until tapped again
}

// MARK: - Separated State Objects (reduce unnecessary redraws)

/// Gesture-related state — only GestureOverlayView observes this
class GestureState: ObservableObject {
    @Published var activeKey: (row: Int, column: Int)?
    @Published var previewVowel: Jungseong?
    @Published var directions: [GestureDirection] = []
    @Published var startPoint: CGPoint?
    /// 누른 자음 키의 모음 구역 재료 (새모아 14번). 설정이 꺼져 있거나 자음 키가 아니면 nil.
    @Published var vowelZone: VowelZoneInfo?
}

/// Long-press popup state — only popup overlay observes this
class PopupState: ObservableObject {
    @Published var text: String?
    @Published var candidates: [String] = []
    @Published var selectedIndex: Int = 0
}

// MARK: - ViewModel

class KeyboardViewModel: ObservableObject {
    let gestureState = GestureState()
    let popupState = PopupState()

    @Published var keyboardMode: KeyboardMode = .korean
    /// Active symbol-keypad page (0 = 숫자+상용 문장부호, 1 = 나머지 기호).
    /// Only meaningful while `keyboardMode.isSymbol`; reset to 0 whenever the
    /// symbol layer is entered/exited so re-entry always starts on page 0.
    @Published var symbolPage: Int = 0
    @Published var isSpecialCharLayerVisible: Bool = false
    @Published var shiftState: ShiftState = .off

    /// Whether iOS currently permits advancing to another keyboard
    /// (`UIInputViewController.needsInputModeSwitchKey`). Only the extension
    /// can read it, so `KeyboardViewController` pushes it here on every
    /// appearance — the user can enable a second keyboard in Settings while
    /// our extension process stays alive, and a value captured once at
    /// `viewDidLoad` would leave the globe key hidden until the process dies.
    ///
    /// 이 값이 곧 지구본 키 표시 여부다(설정 토글 없음). iOS 가 지구본을 요구하는
    /// 기기(아이패드·홈 버튼 아이폰·구버전 iOS)에서 끄면 키보드를 바꿀 수단이 사라지고,
    /// 요구하지 않는 기기(iOS 26 아이폰 — 시스템이 지구본 바를 그림)에서 켜면 중복이다.
    /// 기본 `false`: 호스트 앱 미리보기는 `KeyboardPreviewView` 가 기기로 추정해 넣는다.
    @Published var canSwitchInputMode: Bool = false

    /// 익스텐션 입력 뷰가 실제로 보고한 하단 안전영역(pt).
    ///
    /// `safeAreaInsets` 는 익스텐션 컨테이너에서만 읽히므로
    /// `KeyboardViewController` 가 레이아웃 후 여기에 밀어넣는다. 0 이면
    /// (호스트 앱 미리보기, 아직 레이아웃 전) 화면 비율 기반 추정값
    /// `KeyboardMetrics.estimatedBottomSafeInset(...)` 로 폴백한다 —
    /// 실측값이 항상 이긴다.
    @Published var bottomSafeAreaInset: CGFloat = 0

    /// Preview mode flag — when true, the slot B vowel key gesture routes to
    /// `onPreviewVowel` instead of feeding the composer/delegate. Used by the
    /// settings preview (LayoutCustomizationView) so the user can try the
    /// vowel key without affecting any text field. All other input methods
    /// (consonants, backspace, function keys) silently no-op in preview mode.
    var previewMode: Bool = false {
        didSet { updateCandidateBarVisibility() }
    }
    var onPreviewVowel: ((Jungseong) -> Void)? = nil
    /// Same as `onPreviewVowel` but also forwards the gesture start point in
    /// the named "keyboardPreview" coordinate space so callers can position
    /// UI relative to where the user touched (e.g. show a result bubble on
    /// the opposite half of the keyboard).
    var onPreviewVowelDetailed: ((Jungseong, CGPoint) -> Void)? = nil

    /// Phase markers for `onPreviewConsonantGesture` so callers (the gesture
    /// test screen) can distinguish in-flight previews from the final result
    /// without reverse-engineering the directions array. Carries the raw
    /// touch trail (`points`) and the production column id (`columnId`) so
    /// the abstract sector canvas can mirror what the user is doing on the
    /// real keyboard above without running its own gesture pipeline.
    enum PreviewGesturePhase {
        case began(startPoint: CGPoint, columnId: Int)
        case moved(currentPoint: CGPoint, points: [CGPoint], columnId: Int)
        case ended(points: [CGPoint], columnId: Int)
    }

    /// Fires from the consonant-key gesture pipeline while `previewMode` is
    /// on. Lets the gesture test screen visualise the same analyzer +
    /// resolver output the production keyboard uses, without affecting any
    /// host text field. `vowel` is the live/peek vowel during `.began`/`.moved`
    /// and the resolved final vowel on `.ended`.
    var onPreviewConsonantGesture: ((PreviewGesturePhase, [GestureDirection], Jungseong?) -> Void)? = nil

    /// 처음 맞추기 화면(개선 방안 15번)용 — 자음 키 긋기 · 탭이 확정될 때마다 잰 숫자를 넘긴다.
    /// 키보드 익스텐션에서는 nil 이라 아무 일도 없다.
    var onConsonantGestureMeasured: ((GestureCalibrationSample) -> Void)? = nil

    /// Raw touch trail captured during a preview-mode consonant gesture so
    /// callers receive the full point list with each `.moved` / `.ended`
    /// phase. Reset on every `.began`.
    /// 현재 제스처가 시작된 키의 내용. `gestureStarted` 에서 1회 조회해 두고
    /// `gestureMoved`/`gestureEnded` 는 이 값만 읽는다 — 그러지 않으면 터치
    /// 포인트마다 레이아웃 배열 전체가 재생성된다. 수명은 제스처 1회이며
    /// `resetGestureState`/`dismissPopup` 이 비운다.
    private var activeKeyContent: KeyContent?
    /// 현재 제스처가 시작될 때의 모드. 롱키 후보는 이 값과 `activeKeyContent` 로 만든다 —
    /// 타이머가 울리는 시점의 모드로 다시 찾으면 누른 키가 아닌 다른 레이어의 키로 해석된다
    /// (이슈 #40). 수명은 `activeKeyContent` 와 같다.
    private var activeKeyMode: KeyboardMode?

    private var previewGesturePoints: [CGPoint] = []
    /// Last column id fed to the gesture analyzer during a preview-mode
    /// gesture. Forwarded in every preview phase so the abstract canvas
    /// can mirror the column-specific sector geometry of whichever key
    /// the user is touching on the real keyboard.
    private var previewGestureColumnId: Int = 0

    /// When `true`, the gesture overlay is always shown in Korean mode regardless
    /// of the global `showGesturePreview` setting. Set by `KeyboardPreviewView`
    /// when embedded in the gesture test screen so the direction trail is always
    /// visible while testing column-angle differences.
    var forceShowGesturePreview: Bool = false

    /// Captured at slot-B-vowel gesture start so it can be forwarded in the
    /// `onPreviewVowelDetailed` callback when the gesture ends.
    private var slotBVowelStartPoint: CGPoint = .zero

    /// Last point seen during the current slot-B-vowel gesture. `.cheonjiin`
    /// 모드가 손 뗀 위치로 3분할을 판정하므로 필요하다 — `slotBVowelGestureEnded()`
    /// 는 인자를 받지 않고(뷰 4곳 + 테스트가 그 시그니처에 묶여 있다) `DragGesture`
    /// 는 `minimumDistance: 0` 이라 탭에서도 `onChanged` 가 시작점으로 한 번 온다.
    private var slotBVowelLastPoint: CGPoint = .zero

    /// 현재 설정의 모음 키 동작.
    private var vowelKeyBehavior: VowelKeyBehavior {
        KeyboardSettings.shared.layoutCustomization.vowelKeyBehavior
    }

    /// `.cheonjiin` 3분할 판정의 가로 변위 임계. 순정 팝업에서 가운데(ㆍ) 칸과
    /// 옆 칸의 경계는 키 폭의 절반쯤인데, 사용자가 이미 조절하는 "긋기 길이"
    /// (짧게 24% / 보통 40% / 길게 60% × 중앙키 폭)와 성격이 같아 그 값을 그대로
    /// 쓴다. 기기 폭에 비례하므로 SE~Pro Max, 기능행/확장형 임베드 어디서나 동일.
    private var cheonjiinHorizontalThreshold: CGFloat {
        KeyboardSettings.shared.gestureSettings.swipeProfile.swipeLength
            .threshold(keyWidth: gestureAnalyzer.keyWidth)
    }

    /// 손 뗀 지점의 가로 순변위로 ㅣ/ㆍ/ㅡ 를 고른다. 세로 성분은 보지 않는다 —
    /// 순정 팝업의 3칸이 가로로만 나뉘어 있어 ↖ 도 ㅣ, ↑ 는 가운데(ㆍ)다.
    /// 중간에 아무리 헤매도 **최종 위치**만 반영되는 선택기(selector) 의미론이다.
    private func cheonjiinPrimitive(dx: CGFloat) -> Jungseong {
        let threshold = cheonjiinHorizontalThreshold
        if dx <= -threshold { return .ㅣ }
        if dx >= threshold { return .ㅡ }
        return .ㆍ
    }

    private var lastShiftTapTimestamp: Date?
    private static let doubleTapInterval: TimeInterval = 0.3

    /// Read-only convenience for callers that only ask "are we in a
    /// symbol layer right now?". Mode is mutated through `toggleSymbolMode()`
    /// or by assigning `keyboardMode` directly.
    var isSymbolMode: Bool { keyboardMode.isSymbol }
    @Published var isAbbreviationCandidateVisible: Bool = false {
        didSet { updateCandidateBarVisibility() }
    }
    @Published var abbreviationCandidate: ShortcutExpansion?
    @Published var abbreviationCandidates: [ShortcutExpansion] = []

    /// 단어 추천 바 자리. 설정이 켜져 있으면 후보가 없어도 **유지**한다 — 후보 유무로 바를 여닫으면
    /// 거의 매 키마다 키보드 높이가 출렁인다.
    @Published var isWordSuggestionBarVisible: Bool = false {
        didSet { updateCandidateBarVisibility() }
    }
    @Published var wordSuggestions: [String] = []
    private lazy var textChecker = UITextChecker()
    private var warmedUpSuggestionLanguages: Set<String> = []
    /// 아이폰 사전 섞기의 사전 조회 (토큰, 언어 → 완성어). nil 이면 `UITextChecker` — 테스트가 바꿔 끼운다.
    var predictionDictionaryLookup: ((_ token: String, _ language: String) -> [String])?
    /// 지금 보이는 후보를 고른 단어. 고를 때 캐럿 앞 단어가 이것과 다르면 후보가 낡은 것이다.
    private var suggestionSourceToken = ""
    /// 추천으로 넣은 "단어 + 공백". 바로 뒤에 문장부호를 치면 그 공백을 거둔다(iOS 순정과 같음).
    private var pendingSuggestionSpace: String?

    // Forwarding properties for backward compatibility.
    //
    // **동일 값 재대입을 여기서 차단한다.** `@Published` 는 값이 같아도
    // `objectWillChange` 를 발행하고, `KeyboardView` 가 `gestureState` 를 루트에서
    // `@ObservedObject` 로 관찰하므로 발행 1회 = KeyboardView.body → KeyGridView →
    // 28개 KeyView → FunctionRowView 전체 재평가다. `gestureMoved` 는 터치 포인트마다
    // 이 setter 들을 호출하는데 값이 실제로 바뀌는 건 한 번의 긋기에서 2~4회뿐이라,
    // 120Hz 200ms 긋기 기준 약 24회 리빌드 중 20여 회가 순수 낭비였다.
    // 메인 스레드가 밀리면 UIKit 이 터치를 코얼레싱/드롭해 GestureAnalyzer 가 받는
    // 샘플이 성겨지므로, 반전 획이 필요한 ㅛ(↑↓↑)·ㅠ(↓↑↓)·ㅢ 의 인식률까지 같이 나빠진다.
    //
    // 가드를 setter 에 두는 이유: 호출부(`gestureMoved` 2곳, `dismissPopup` 4곳,
    // `resetGestureState` 4곳)마다 붙이면 새 호출부가 생길 때마다 빠뜨린다.
    //
    // ⚠️ 이건 **발행 억제가 아니라 중복 제거**다. 값이 실제로 바뀌면 그대로 발행된다.
    // 억제로 바꾸면(예: 오버레이가 꺼져 있으면 previewVowel 발행 안 함) 키 위
    // 미리보기 라벨(`ConsonantKeyView:143,171,188`)이 사라진다.
    var activeKey: (row: Int, column: Int)? {
        get { gestureState.activeKey }
        set {
            // 튜플 옵셔널은 `!=` 가 합성되지 않아 직접 편다.
            switch (gestureState.activeKey, newValue) {
            case (nil, nil): return
            case let (old?, new?) where old == new: return
            default: gestureState.activeKey = newValue
            }
        }
    }
    var previewVowel: Jungseong? {
        get { gestureState.previewVowel }
        set {
            guard gestureState.previewVowel != newValue else { return }
            gestureState.previewVowel = newValue
        }
    }

    var gestureDirections: [GestureDirection] {
        get { gestureState.directions }
        set {
            guard gestureState.directions != newValue else { return }
            gestureState.directions = newValue
        }
    }
    var gestureStartPoint: CGPoint? {
        get { gestureState.startPoint }
        set {
            guard gestureState.startPoint != newValue else { return }
            gestureState.startPoint = newValue
        }
    }
    // 위 `gestureState` 포워딩과 같은 이유의 중복 제거. `dismissPopup()` 은 매 제스처
    // 종료마다 이 셋을 순차 대입하는데 팝업을 띄우지 않은 제스처에서는 셋 다 이미
    // 기본값이라, 가드가 없으면 손을 뗄 때마다 발행 3회가 그냥 나간다.
    var longPressPopupText: String? {
        get { popupState.text }
        set {
            guard popupState.text != newValue else { return }
            popupState.text = newValue
        }
    }
    var longPressPopupCandidates: [String] {
        get { popupState.candidates }
        set {
            guard popupState.candidates != newValue else { return }
            popupState.candidates = newValue
        }
    }
    var longPressPopupSelectedIndex: Int {
        get { popupState.selectedIndex }
        set {
            guard popupState.selectedIndex != newValue else { return }
            popupState.selectedIndex = newValue
        }
    }

    private let composer = HangulComposer()
    private let gestureAnalyzer = GestureAnalyzer()
    private let vowelResolver = VowelResolver()
    private let abbreviationEngine = AbbreviationEngine()

    // MARK: Prediction (학습형 단어 추천)

    /// 키보드 맨 위 후보 바 자리를 쓰는지. 약어 후보 바 또는 단어 추천 바가 쓴다.
    /// `KeyboardViewController` 의 높이 보정과 `KeyboardView` 의 그리드 배분이 **이 값 하나**를
    /// 본다 — 둘이 다른 조건을 보면 바가 뜰 때 기능행이 잘린다 (약어 후보 바와 같은 규칙).
    @Published private(set) var isCandidateBarVisible: Bool = false
    /// 추천 바에 보여 줄 단어. 비어 있으면 바는 빈 채로 자리만 지킨다.
    @Published private(set) var predictionSuggestions: [String] = []

    /// 실제 키보드에서만 디스크에서 읽는다 — 첫 사용 시점까지 미뤄 테스트·미리보기는 건드리지 않는다.
    private lazy var predictionEngine: PredictionEngine = {
        let loaded = PredictionStore.load()
        self.predictionStoreWritable = loaded.isWritable
        self.predictionNewerVersionFiles = loaded.newerVersionFiles
        self.predictionHasUnreadableLocal = loaded.hasUnreadableLocal
        return PredictionEngine(model: loaded.model)
    }()
    private var predictionStoreWritable = true
    /// 새 판이 쓴 학습 파일 — 남아 있는 동안 저장하지 않는다 (사용자 결정 131, 예전 판으로 되돌린 경우).
    private var predictionNewerVersionFiles: [PredictionStore.NewerVersionFile] = []
    private var predictionHasUnreadableLocal = false

    // MARK: Gesture habit (긋기 버릇 맞추기, 개선 방안 13번)

    /// 맞춘 값 파일을 읽고 쓸지. 기본 `.off` — 테스트가 기기에 쌓인 값에 흔들리지 않게 한다.
    /// 키보드 컨트롤러가 `.readWrite`, 앱 미리보기(긋기 실시간 테스트)가 `.readOnly` 로 바꾼다.
    enum GestureHabitPersistence { case off, readOnly, readWrite }
    var gestureHabitPersistence: GestureHabitPersistence = .off
    private lazy var habitLearner: GestureHabitLearner = {
        guard gestureHabitPersistence != .off else { return GestureHabitLearner() }
        let loaded = GestureHabitStore.loadChecked()
        self.habitNewerVersionFiles = loaded.newerVersionFiles
        return GestureHabitLearner(model: loaded.model)
    }()
    /// 새 판이 쓴 맞춘 값 파일 — 남아 있는 동안 저장하지 않는다 (사용자 결정 131, 예전 판으로 되돌린 경우).
    private var habitNewerVersionFiles: [GestureHabitStore.NewerVersionFile] = []
    private var habitStoreWritable: Bool { gestureHabitPersistence == .readWrite && habitNewerVersionFiles.isEmpty }
    /// 지운 글 · 다시 친 글 짝짓기. 버릇 맞추기를 꺼도 돈다 — 「오타 세기」(`TypoDiagnostics`)가 끝난 맞대기를 받는다.
    private let habitTracker: GestureHabitTracker = {
        let tracker = GestureHabitTracker()
        tracker.onEpisodeEnded = { TypoDiagnostics.episodeEnded($0) }
        return tracker
    }()
    private var habitDirty = false
    /// 스페이스·엔터·문장부호를 쳐서 단어 하나가 끝났을 수 있음. 다음 갱신에서 학습한다.
    private var pendingPredictionLearn = false
    /// 마지막으로 학습(보류)한 문맥. 같은 단어를 두 번 세지 않는 데 쓴다.
    private var lastLearnedSignature: String?
    /// 끝났지만 아직 배우지 않은 단어. 바로 백스페이스로 지우면 오타로 보고 버리고,
    /// 다음 글자를 치거나 키보드를 닫으면 그때 배운다 (`commitHeldPrediction`).
    private var heldPrediction: (word: String, previous: String?, signature: String)?
    /// 보류한 단어가 추천에서 골라 넣은 것인지 — 배울 때 순위 점수를 더 올린다(`PredictionEngine.acceptedWordWeight`).
    private var heldPredictionAccepted = false
    /// 방금 추천에서 골라 넣은 단어(구절이면 마지막 단어). 다음 갱신에서 끝난 단어가 이것이면 `heldPredictionAccepted`.
    private var pendingAcceptedPredictionWord: String?
    /// 보류한 단어가 추천 칸에 언제 떴는지 (알아차림 재기, 개선 방안 17번). 배울 때 센다 — 바로 지워 버린 단어는 세지 않는다.
    private var heldRecognition: PredictionRecognitionOutcome?
    /// 마지막으로 추천을 골랐을 때 친 글자 수 (그 단어의 알아차림 = 그 글자째).
    private var lastAcceptedTypedLength = 0
    /// 효과 측정 숫자가 바뀌었는데 아직 저장하지 않음. 키보드를 닫을 때 저장한다.
    private var predictionStatsDirty = false
    private var predictionRefreshScheduled = false
    private var predictionSaveWorkItem: DispatchWorkItem?
    private var predictionSettingsCancellables = Set<AnyCancellable>()

    /// 직전 확장이 확정 구분자를 화면에 남겼는지. 되돌리기(`shouldRestore`)가 지울 길이를
    /// 정하는 데 쓴다 — 엔진은 확장 직후에만 복원을 요청하므로 이 값은 항상 짝이 맞는다.
    private var lastExpansionKeptDelimiter: Bool = true

    /// 엔진 트라이를 마지막으로 만든 스토어. `nil` 이면 아직 한 번도 안 만든 것이다.
    ///
    /// 예전에는 **개수**만 기억해 개수가 바뀔 때만 다시 만들었다. 그러면 앱에서 트리거·본문·
    /// 확정 방식을 고치거나, 활성화를 켜고 끄거나, 하나 지우고 하나 더하는 편집(전부 개수 불변)이
    /// 컨트롤러가 살아 있는 내내 키보드에 닿지 않는다 — 옛 트리거가 계속 터지고, 끈 단축어가
    /// 확장되고, 켠 단축어는 영영 안 터졌다 (`KeyboardViewModelAbbreviationReloadTests`).
    private var lastLoadedExpansionStore: ShortcutExpansionStore?

    /// `KeyboardSettings.$shortcutExpansionStore` 구독. 다윈 알림/`viewWillAppear` 의
    /// `loadAll()` 이 스토어를 바꾸는 즉시 엔진에 반영한다.
    private var expansionStoreCancellable: AnyCancellable?

    /// Reload abbreviation engine when settings change.
    /// Always syncs the master toggle so the user can flip the global
    /// switch without re-entering the keyboard. 트라이는 스토어가 **조금이라도**
    /// 달라졌을 때만 다시 만든다 (같으면 비교 한 번으로 끝 — `gestureEnded` 가 키마다 부른다).
    private func reloadAbbreviationEngine() {
        abbreviationEngine.delegate = self
        abbreviationEngine.isEnabled = KeyboardSettings.shared.abbreviationEnabled
        abbreviationEngine.isUndoOnBackspaceEnabled = KeyboardSettings.shared.abbreviationUndoOnBackspaceEnabled

        applyExpansionStore(KeyboardSettings.shared.shortcutExpansionStore)
    }

    private func applyExpansionStore(_ store: ShortcutExpansionStore) {
        // 키를 뗄 때마다 불린다 — 입력(스토어·토글·텍스트 대치 세대)이 그대로면 합치기 전에 끝낸다.
        // 바뀌었으면 합친 결과로 비교한다 — 텍스트 대치가 늦게 도착하거나 토글만 바뀌어도 트라이를 다시 만든다.
        let includeSystem = KeyboardSettings.shared.systemTextReplacementEnabled
        if let last = lastExpansionInputs, last.includeSystem == includeSystem,
           last.generation == systemTextReplacementsGeneration, last.store == store { return }
        lastExpansionInputs = (store, includeSystem, systemTextReplacementsGeneration)
        let merged = Self.mergedExpansionStore(
            store, systemReplacements: includeSystem ? systemTextReplacements : [])
        guard merged != lastLoadedExpansionStore else { return }
        lastLoadedExpansionStore = merged
        abbreviationEngine.loadExpansions(merged)
    }

    /// iOS 텍스트 대치 (설정 `systemTextReplacementEnabled`). 컨트롤러가 `requestSupplementaryLexicon` 으로 받아
    /// 메인 스레드에서 넣는다. 한 번 만들어 둔 값을 계속 쓴다 — 매번 만들면 UUID 가 달라 위 비교가 매 키 실패한다.
    private var systemTextReplacements: [ShortcutExpansion] = []
    private var systemTextReplacementsGeneration = 0
    private var lastExpansionInputs: (store: ShortcutExpansionStore, includeSystem: Bool, generation: Int)?

    func setSystemTextReplacements(_ pairs: [(userInput: String, documentText: String)]) {
        systemTextReplacements = Self.textReplacementExpansions(from: pairs)
        systemTextReplacementsGeneration += 1
        // 실기기 판독용 — 개수만(내용은 남기지 않는다). 같은 입력·결과(연락처 이름)가 대부분이면 텍스트 대치가 안 온 것.
        let contacts = pairs.filter { $0.userInput == $0.documentText }.count
        let userTriggers = Set(KeyboardSettings.shared.shortcutExpansionStore.expansions.map { AbbreviationEngine.foldCase($0.trigger) })
        let collided = systemTextReplacements.filter { userTriggers.contains(AbbreviationEngine.foldCase($0.trigger)) }.count
        if !previewMode {
            KeyboardSettings.shared.recordTextReplacementDiagnostic(
                "받음 \(pairs.count)개 · 연락처 \(contacts) · 사용 \(systemTextReplacements.count) (단축어와 겹쳐 뺌 \(collided)) · 단축어 \(KeyboardSettings.shared.abbreviationEnabled ? "ON" : "OFF")")
        }
        applyExpansionStore(KeyboardSettings.shared.shortcutExpansionStore)
    }

    /// 렉시콘 항목 → 단축어. 연락처 이름(입력 = 결과)·빈 값·공백 든 단축키(엔진 규칙상 트리거에 공백 불가)는 뺀다.
    static func textReplacementExpansions(from pairs: [(userInput: String, documentText: String)]) -> [ShortcutExpansion] {
        var seen = Set<String>()
        return pairs.compactMap { pair in
            guard !pair.userInput.isEmpty, !pair.documentText.isEmpty, pair.userInput != pair.documentText,
                  !pair.userInput.contains(where: \.isWhitespace),
                  seen.insert(AbbreviationEngine.foldCase(pair.userInput)).inserted else { return nil }
            return ShortcutExpansion(trigger: pair.userInput, replacement: pair.documentText)
        }
    }

    /// 사용자 단축어가 이긴다 — 같은 트리거(대소문자 무시)가 둘이면 트라이 한 노드에 두 개가 걸려 자동 확장 대신
    /// 후보 고르기가 된다. 사용자가 꺼 둔 단축어의 트리거도 텍스트 대치로 되살리지 않는다.
    static func mergedExpansionStore(_ store: ShortcutExpansionStore,
                                     systemReplacements: [ShortcutExpansion]) -> ShortcutExpansionStore {
        guard !systemReplacements.isEmpty else { return store }
        let userTriggers = Set(store.expansions.map { AbbreviationEngine.foldCase($0.trigger) })
        var merged = store
        merged.expansions += systemReplacements.filter { !userTriggers.contains(AbbreviationEngine.foldCase($0.trigger)) }
        return merged
    }

    /// 스토어가 바뀌면 다음 키를 기다리지 않고 바로 트라이를 다시 만든다.
    ///
    /// `resetGestureState()` 의 재로드만으로는 부족하다 — 그건 그리드 키를 뗄 때만 돌고,
    /// 스페이스·엔터·슬롯 B 모음 키·긋기 펑크는 거치지 않는다. 그 키들로만 친 트리거는
    /// `loadAll()` 이 새 스토어를 들여온 뒤에도 옛 트라이로 판정됐다.
    ///
    /// ⚠️ 받은 값을 그대로 넘길 것. `@Published` 는 **willSet** 에서 발행하므로 여기서
    /// `KeyboardSettings.shared.shortcutExpansionStore` 를 읽으면 아직 옛 값이다
    /// (`reloadAbbreviationEngine()` 을 부르면 조용히 아무것도 안 한다).
    /// 구독 직후의 첫 발행은 init 에서 이미 만든 스토어와 같아 비교 한 번으로 끝난다.
    private func observeExpansionStore() {
        expansionStoreCancellable = KeyboardSettings.shared.$shortcutExpansionStore
            .sink { [weak self] store in
                self?.applyExpansionStore(store)
            }
    }

    /// Tracks the last composing text to enable incremental updates
    private var lastComposingText: String = ""

    private let backspaceRepeatInitialDelay: TimeInterval
    private var isBackspacePressing = false
    private var backspaceInitialDelayTimer: Timer?
    private var backspaceRepeatTimer: Timer?
    private var backspaceAccelTimer: Timer?
    private var backspaceDeleteCount: Int = 0
    private var didHandleLongPressNumberInCurrentGesture = false
    /// Set when long-press on the English shift key has already toggled
    /// caps lock; the trailing tap (fired when the finger lifts) must be
    /// suppressed, otherwise it would call `toggleShift()` and immediately
    /// undo the lock.
    private var didHandleShiftLongPressInCurrentGesture = false

    weak var delegate: KeyboardViewModelDelegate?

    /// - Parameter predictionEngine: 테스트용 주입. 넘기면 디스크에서 읽지도, 디스크에 쓰지도 않는다.
    init(backspaceRepeatInitialDelay: TimeInterval = 0.4, predictionEngine: PredictionEngine? = nil,
         gestureHabitLearner: GestureHabitLearner? = nil) {
        self.backspaceRepeatInitialDelay = backspaceRepeatInitialDelay
        if let gestureHabitLearner {
            self.habitLearner = gestureHabitLearner
        }
        if let predictionEngine {
            self.predictionEngine = predictionEngine
            self.predictionStoreWritable = false
        }
        // Restore last letter mode before first render so there is no flicker.
        let settings = KeyboardSettings.shared
        if settings.rememberLastKeyboardMode, settings.lastKeyboardLetterMode == "english" {
            keyboardMode = .english
        }
        reloadAbbreviationEngine()
        observeExpansionStore()
        observePredictionSettings()
        updateCandidateBarVisibility()
    }

    /// Push the live center-key width into the gesture analyzer so the
    /// proportional swipe thresholds adapt to the current device. The
    /// view layer owns the geometry; this method is the only seam.
    func setCenterKeyWidth(_ width: CGFloat) {
        guard width > 0 else { return }
        gestureAnalyzer.keyWidth = width
    }

    deinit {
        stopBackspaceRepeat()
    }

    var composingText: String {
        composer.displayText
    }

    // MARK: - Mode Toggle

    func toggleSymbolMode() {
        if previewMode { return }
        supersedeHeldGridKey()
        stopBackspaceRepeat()
        commitCurrent(fixingTypo: true)
        symbolPage = 0   // 심볼 진입/이탈 시 항상 page 0 에서 시작
        keyboardMode = keyboardMode.toggleSymbol()
    }

    /// Flip the symbol keypad between page 0 and page 1. No-op unless we're
    /// currently in a symbol mode (the toggle key only renders there).
    func toggleSymbolPage() {
        guard keyboardMode.isSymbol else { return }
        supersedeHeldGridKey()
        symbolPage = (symbolPage + 1) % KeyboardMetrics.symbolPageCount
    }

    func toggleLetterMode() {
        if previewMode { return }
        supersedeHeldGridKey()
        stopBackspaceRepeat()
        commitCurrent(fixingTypo: true)
        symbolPage = 0   // 심볼→문자 전환 시 페이지 상태 초기화
        keyboardMode = keyboardMode.toggleLetter()
        // Abbreviation engine applies in both Korean and English; reset the
        // buffer so half-typed triggers don't leak across modes.
        abbreviationEngine.resetBuffer()
        shiftState = .off  // reset shift when switching language mode
        refreshAutoCapitalization()  // 한→영 전환 직후 문장 첫 글자 판정
        persistLetterModeIfEnabled()
    }

    /// Persist the current letter mode to UserDefaults if the user opted in.
    /// Called after any operation that switches between Korean and English.
    private func persistLetterModeIfEnabled() {
        let settings = KeyboardSettings.shared
        guard settings.rememberLastKeyboardMode else { return }
        let raw = (keyboardMode.letterMode == .english) ? "english" : "korean"
        if settings.lastKeyboardLetterMode != raw {
            settings.lastKeyboardLetterMode = raw
        }
    }

    func toggleShift() {
        let now = Date()
        let isDoubleTap: Bool = {
            guard let last = lastShiftTapTimestamp else { return false }
            return now.timeIntervalSince(last) < Self.doubleTapInterval
        }()
        lastShiftTapTimestamp = now

        if isDoubleTap {
            shiftState = .locked
        } else {
            switch shiftState {
            case .off:    shiftState = .on
            case .on:     shiftState = .off
            case .locked: shiftState = .off
            }
        }
    }

    /// Set caps-lock unconditionally. Wired to long-press on the shift
    /// key — matches the platform-standard expectation that holding
    /// shift toggles the lock without needing a precise double-tap.
    /// Marks the gesture as long-press-handled so the tap fired when the
    /// finger lifts doesn't toggle the state right back off.
    /// 바깥에서는 키 정체를 확인하는 `lockShift(row:column:)` 만 부른다 (이슈 #40).
    private func lockShift() {
        guard keyboardMode == .english else { return }
        shiftState = (shiftState == .locked) ? .off : .locked
        lastShiftTapTimestamp = nil
        didHandleShiftLongPressInCurrentGesture = true
    }

    /// 그리드 시프트 키의 롱프레스 타이머 (이슈 #40). 롤오버로 먼저 확정한 키나 지금 눌린 키가
    /// 아닌 키의 늦은 타이머는 버린다 — 받으면 `didHandleShiftLongPressInCurrentGesture` 가 새로
    /// 눌린 키의 뗌을 삼킨다.
    func lockShift(row: Int, column: Int) {
        guard isActiveGridKey(row: row, column: column) else { return }
        lockShift()
    }

    /// Re-evaluate English sentence-start auto-capitalization.
    ///
    /// iOS never forwards the host field's `autocapitalizationType` to a
    /// custom keyboard, so we arm shift ourselves. Wired to
    /// `KeyboardViewController.textDidChange` (on the NEXT runloop tick —
    /// the proxy context read inside the callback itself is still stale in
    /// some hosts, which made this fire only intermittently) plus
    /// `viewWillAppear`/`viewDidAppear` for a freshly opened field.
    /// Setting `shiftState` never mutates text, so there is no re-entrancy loop.
    func refreshAutoCapitalization() {
        guard !previewMode else { return }
        guard KeyboardSettings.shared.englishAutoCapitalizeEnabled else { return }
        let before = delegate?.textBeforeCursor()
        let after = delegate?.textAfterCursor()
        let hasText = delegate?.hostHasText() ?? true
        let allows = delegate?.hostAllowsAutoCapitalization() ?? true
        let armed = shouldArmAutoCapitalization(before: before, after: after, hostHasText: hasText)
        recordAutoCapitalizeDiagnostic(before: before, hasText: hasText, allows: allows, armed: armed)

        guard keyboardMode == .english else { return }
        guard shiftState != .locked else { return }
        guard allows else { return }
        guard let armed else { return }   // 호스트가 아무 것도 말해 주지 않으면 건드리지 않는다
        let next: ShiftState = armed ? .on : .off
        if shiftState != next { shiftState = next }
    }

    /// 우리 자신의 입력 뒤에 자동 대문자를 다시 판정한다.
    ///
    /// `KeyboardViewController.textDidChange` 만으로는 부족하다 — 실기기 실측
    /// 2026-09-02: 빈 필드 진입(A1)과 시프트 자동 해제(A2)는 되는데 ". " 입력 뒤
    /// 재무장(A3)만 안 됐다. A2 는 `shiftedSymbolIfNeeded` 의 자동 해제만으로도
    /// 성립하므로, 두 결과를 합치면 **호스트가 우리 삽입에 대해서는
    /// `textDidChange` 를 발화하지 않는다**는 뜻이 된다.
    ///
    /// 다음 런루프 틱으로 미루는 이유는 `textDidChange` 쪽과 같다: 프록시의
    /// `documentContextBeforeInput` 이 방금 넣은 문자를 아직 반영하지 않았을 수 있다.
    private func scheduleAutoCapitalizationRefresh() {
        guard KeyboardSettings.shared.englishAutoCapitalizeEnabled else { return }
        guard keyboardMode == .english else { return }
        DispatchQueue.main.async { [weak self] in
            self?.refreshAutoCapitalization()
        }
    }

    /// `nil` = 판정 불가(호스트가 문맥을 주지 않음) → 시프트를 건드리지 않는다.
    ///
    /// 캐럿 앞 문맥이 `nil` 인 경우가 세 가지로 갈린다.
    /// - **빈 문서**(`hasText` false): 문장 시작이 맞다. 원 제보의 핵심 시나리오.
    /// - **문서 맨 앞**(뒤 문맥은 옴): 앞에 아무 것도 없으니 역시 문장 시작이다.
    ///   실기기 A6 실패 — 문장 시작을 탭해도 안 켜지던 원인이 여기였다.
    /// - **문맥을 아예 안 주는 호스트**(앞뒤 모두 nil + 글자는 있음, 시큐어 필드):
    ///   알 수 없으므로 판정을 포기한다.
    ///
    /// 앞뒤 nil 을 이렇게 가르는 건 `freezeComposerIfCaretMoved` 가 쓰는 것과 같은
    /// 구분법이다 (.claude/rules/host-text.md "커서 탭" 항목).
    func shouldArmAutoCapitalization(before: String?, after: String?, hostHasText: Bool) -> Bool? {
        guard let before else {
            if !hostHasText { return true }
            return after != nil ? true : nil
        }
        return Self.isSentenceStart(before)
    }

    /// True when the caret sits at the start of a sentence: an empty (or
    /// whitespace-only) context, or a terminator (`.` `!` `?`) followed by
    /// whitespace. The trailing-whitespace half matters — without it "Hi."
    /// would arm shift immediately and produce "Hi.Q".
    static func isSentenceStart(_ before: String) -> Bool {
        var trimmed = Substring(before)
        while let last = trimmed.last, last.isWhitespace { trimmed = trimmed.dropLast() }
        if trimmed.isEmpty { return true }
        guard trimmed.endIndex < before.endIndex else { return false }  // no trailing whitespace
        guard let terminator = trimmed.last else { return false }
        return terminator == "." || terminator == "!" || terminator == "?"
    }

    /// 실기기 판독용 기록. 판정에 쓴 입력값을 그대로 남긴다 — 어느 가드에서
    /// 걸렸는지가 곧 원인이다.
    private func recordAutoCapitalizeDiagnostic(before: String?, hasText: Bool, allows: Bool, armed: Bool?) {
        let ctx: String = {
            guard let before else { return "nil" }
            let tail = before.suffix(6)
            return "\"\(tail)\"(\(before.count))"
        }()
        let traits = delegate?.hostInputTraitsDebugInfo() ?? "-"
        KeyboardSettings.shared.recordAutoCapitalizeDiagnostic(
            "mode=\(keyboardMode) shift=\(shiftState) before=\(ctx) hasText=\(hasText) allows=\(allows) armed=\(armed.map(String.init(describing:)) ?? "판정불가") traits=\(traits)")
    }

    /// Apply shift to a letter symbol. Auto-releases .on to .off after consuming one letter.
    private func shiftedSymbolIfNeeded(_ symbol: String) -> String {
        guard keyboardMode == .english else { return symbol }
        switch shiftState {
        case .off:
            return symbol
        case .on:
            let result = symbol.uppercased()
            shiftState = .off
            return result
        case .locked:
            return symbol.uppercased()
        }
    }

    // MARK: - Input Methods

    func inputConsonant(_ consonant: Choseong) {
        autoSpaceJustInserted = false
        freezeComposerIfCaretMoved()
        let action = composer.inputChoseong(consonant)
        handleComposerAction(action)
        scheduleAutoSpace()
    }

    func inputVowel(_ vowel: Jungseong) {
        autoSpaceJustInserted = false
        freezeComposerIfCaretMoved()
        let action = composer.inputJungseong(vowel)
        handleComposerAction(action)
        scheduleAutoSpace()
    }

    /// Backstop for a stale composing glyph after the user moved the caret by
    /// tapping in the host field. `selectionDidChange` → `handleExternalCursorMove`
    /// is the primary signal, but some hosts bundle a `textWillChange` around a
    /// caret tap, so the controller's `isProgrammaticTextChange` gate suppresses
    /// the external-move handler and leaves the composer pointed at the OLD
    /// caret. Without this, the next keystroke's commit path re-inserts the old
    /// composing glyph at the new caret ("마지막 입력 글자 중복 삽입" bug).
    ///
    /// Our composing glyph is real inserted text at the old caret, so if the
    /// text immediately before the caret no longer ends with it, the caret has
    /// moved away. Freeze composer state — proxy-free, exactly like
    /// `handleExternalCursorMove` — so the next input starts a fresh
    /// composition at the new caret.
    ///
    /// Reset UNLESS we have positive confirmation the caret is still right after
    /// our composing glyph — i.e. `textBeforeCursor()` ends with it. Both a
    /// `nil` before-context (caret moved to the field start, where
    /// `documentContextBeforeInput` is `nil`) and a context that doesn't end with
    /// the glyph (caret moved elsewhere in the text) mean the caret is no longer
    /// after the glyph, so we freeze.
    ///
    /// Why "reset unless proven" rather than "reset only if proven moved": the
    /// host that surfaced this bug (SwiftUI `TextField` / `UITextField`) fires
    /// NO `selectionDidChange` on a caret tap — the move is silent — so the
    /// `handleExternalCursorMove` path never runs and this backstop is the only
    /// signal. On-device logs show that during normal composition
    /// `documentContextBeforeInput` ALWAYS returns the just-inserted glyph
    /// (the caret sits immediately after it right after our own insert), and it
    /// is `nil` ONLY after the user moved the caret to the field start. So the
    /// aggressive rule fixes the caret-to-start case ("가나다" → caret before 가
    /// → 라 → "다라가나다" dup) without over-resetting mid-composition.
    ///
    /// One carve-out: a host that reports NO context at all (before AND after
    /// both `nil` — opaque/secure fields, and unit-test stubs that don't
    /// implement the context methods) gives us zero evidence either way, and
    /// resetting there would break composition on every keystroke. Leave the
    /// composer alone in that case; the caret-to-front case is distinguishable
    /// because the text that was in the field shows up in the AFTER context.
    private func freezeComposerIfCaretMoved() {
        guard !lastComposingText.isEmpty else { return }
        let before = delegate?.textBeforeCursor()
        if before == nil && delegate?.textAfterCursor() == nil { return }
        if before?.hasSuffix(lastComposingText) != true {
            lastComposingText = ""
            composer.reset()
            abbreviationEngine.resetBuffer()
        }
    }

    // MARK: - Slot B Vowel Key (동작은 layoutCustomization.vowelKeyBehavior)
    //
    // `.gestureMulti` (기본): consonant-key gesture pipeline
    // (gestureStarted/Moved/Ended) 을 그대로 태우되 초성 없는 모음만 낸다.
    // GestureAnalyzer + VowelResolver 를 공유하므로 한 번의 긋기로 모든 패턴
    // (basic ㅏ/ㅓ/ㅗ/ㅜ/ㅡ/ㅣ, y-vowels ㅑ/ㅕ/ㅛ/ㅠ, diphthongs
    // ㅘ/ㅙ/ㅚ/ㅝ/ㅞ/ㅟ, ㅐ/ㅒ/ㅔ/ㅖ, ㅢ) 이 나온다. Tap (no drag) → ㆍ.
    //
    // `.cheonjiin` (순정/삼성 모아키, 이슈 #25): 분석기를 태우지 않고 손 뗀
    // 지점의 **가로 순변위**만 본다 — ← = ㅣ, → = ㅡ, 그 외(탭·상하) = ㆍ.
    // 나머지 모음은 천지인 합성으로 쌓는다.

    func slotBVowelGestureStarted(at point: CGPoint) {
        setVowelZone(nil)
        // 눌려 있던 그리드 키는 롤오버와 똑같이 먼저 정리한다 (이슈 #40 리뷰): 자기 획으로 확정하고
        // (팝업이 떠 있었으면 확정 없이 닫고) 그 손가락의 이후 신호를 버린다. 아래에서 분석기를
        // 초기화하고 `activeKey` 를 (-1,-1) 로 바꾸기 **전에** 불러야 한다 — 안 하면 그 키의 팝업
        // 뗌이 `isActiveGridKey` 에 거절돼 팝업이 다음 키 위에 남고, 흔들림이 모음 키 분석기로 들어간다.
        supersedeHeldGridKey()
        typoMarkPending = false
        keyPressFeedback()
        gestureAnalyzer.settings = KeyboardSettings.shared.gestureSettings
        vowelResolver.swipeProfile = KeyboardSettings.shared.gestureSettings.swipeProfile
        vowelResolver.compoundVowelPath = KeyboardSettings.shared.gestureSettings.compoundVowelPath
        // Slot B is not associated with any consonant column override.
        // slot B 는 자음 드래그 패턴(ㅢ 등 대각선 포함)을 쓰므로 카디널 강제 OFF.
        gestureAnalyzer.columnId = 0
        gestureAnalyzer.forceCardinalOnly = false
        gestureAnalyzer.habit = .zero
        gestureAnalyzer.reset()
        gestureAnalyzer.addPoint(point)
        slotBVowelStartPoint = point
        slotBVowelLastPoint = point
        // Feed gestureState so GestureOverlayView activates for slot B too.
        // Sentinel (-1, -1) marks "slot B vowel key" (not a grid cell). The
        // overlay only checks startPoint + directions, so the row/col value
        // is for internal book-keeping; the existing popup gating uses
        // popupState.text and is unaffected.
        gestureStartPoint = point
        gestureDirections = []
        previewVowel = nil
        activeKey = (row: -1, column: -1)
    }

    func slotBVowelGestureMoved(to point: CGPoint) {
        slotBVowelLastPoint = point
        if vowelKeyBehavior == .cheonjiin {
            // 미리보기는 기존 `GestureOverlayView` 경로를 그대로 쓴다. 오버레이는
            // `directions` 가 비면 아무것도 그리지 않으므로, 좌/우로 확정된
            // 구간에서만 ←/→ 한 획을 넣는다. 가운데(ㆍ)는 탭과 같은 상태라
            // 기존 8방향 모드의 탭처럼 미리보기가 없는 게 일관적이다.
            let dx = point.x - slotBVowelStartPoint.x
            switch cheonjiinPrimitive(dx: dx) {
            case .ㅣ:
                gestureDirections = [.left]
                previewVowel = .ㅣ
            case .ㅡ:
                gestureDirections = [.right]
                previewVowel = .ㅡ
            default:
                gestureDirections = []
                previewVowel = nil
            }
            return
        }
        gestureAnalyzer.addPoint(point)
        let directions = gestureAnalyzer.getDirections()
        gestureDirections = directions
        // Slot B is a bare-vowel key (no consonant prefix); the resolver's
        // pattern trie still gives the best matching Jungseong for preview.
        previewVowel = vowelResolver.peekVowel(
            directions: directions,
            firstStrokeCardinal: gestureAnalyzer.currentFirstStrokeCardinal())
    }

    /// 슬롯 B 를 뗄 때 `activeKey` 는 **아직 슬롯 B 의 것일 때만** 지운다 (이슈 #40 리뷰). 모음 키를
    /// 누른 채 그리드 키를 누르면 그 키가 주인이 되는데, 여기서 지우면 그 키의 롱키 타이머·팝업
    /// 드래그·팝업 뗌이 `isActiveGridKey` 에 거절돼 팝업이 닫히지 않고 다음 키 위에 남는다.
    private func releaseSlotBActiveKey() {
        if let active = activeKey, active.row < 0 { activeKey = nil }
    }

    func slotBVowelGestureEnded() {
        if vowelKeyBehavior == .cheonjiin {
            let dx = slotBVowelLastPoint.x - slotBVowelStartPoint.x
            let primitive = cheonjiinPrimitive(dx: dx)
            gestureAnalyzer.reset()
            releaseSlotBActiveKey()
            gestureStartPoint = nil
            gestureDirections = []
            previewVowel = nil
            if previewMode {
                emitPreviewVowel(primitive)
            } else {
                inputVowel(primitive)
            }
            return
        }
        let (directions, firstStrokeCardinal) = gestureAnalyzer.finalizeGestureDetailed()
        gestureAnalyzer.reset()
        // Clear gestureState so the overlay disappears.
        releaseSlotBActiveKey()
        gestureStartPoint = nil
        gestureDirections = []
        previewVowel = nil
        if directions.isEmpty {
            // Tap with no drag → ㆍ (pending), matches prior behaviour.
            if previewMode {
                emitPreviewVowel(.ㆍ)
            } else {
                inputVowel(.ㆍ)
            }
            return
        }
        let resolution = vowelResolver.resolve(directions: directions,
                                               firstStrokeCardinal: firstStrokeCardinal)
        if let vowel = resolution.vowel {
            if previewMode {
                emitPreviewVowel(vowel)
            } else {
                inputVowel(vowel)
            }
        }
    }

    /// Fan-out for preview-mode vowel emission. Calls both the legacy
    /// `onPreviewVowel` and the detailed variant that forwards the gesture
    /// start point so callers (LayoutCustomizationView) can position UI
    /// relative to the user's touch.
    private func emitPreviewVowel(_ vowel: Jungseong) {
        onPreviewVowel?(vowel)
        onPreviewVowelDetailed?(vowel, slotBVowelStartPoint)
    }

    /// Input a vowel primitive (천지인 ㅣ/ㅡ/ㆍ).
    /// All three feed the Hangul composer as `Jungseong` values; ㆍ is held
    /// as a transient pending vowel that combines with subsequent input
    /// (ㆍ + ㅣ = ㅓ, ㅣ + ㆍ = ㅏ, …). See HangulComposer.combineVowels.
    func inputVowelPrimitive(_ primitive: VowelPrimitiveType) {
        let vowel: Jungseong
        switch primitive {
        case .bar:  vowel = .ㅣ
        case .dash: vowel = .ㅡ
        case .dot:  vowel = .ㆍ
        }
        inputVowel(vowel)
    }

    private static let bracketPairs: [String: String] = [
        "(": ")", "[": "]", "{": "}", "<": ">",
        "「": "」", "『": "』", "《": "》", "【": "】", "〔": "〕"
    ]

    func inputSymbol(_ symbol: String, bypassAutoBracket: Bool = false) {
        typoMarkPending = false
        cancelAutoSpace()
        if previewMode { return }
        pendingPredictionLearn = true
        let resolved = shiftedSymbolIfNeeded(symbol)
        commitCurrent(fixingTypo: true)
        // 저절로 띈 공백 · 추천 고르기가 붙인 공백 바로 뒤의 문장부호는 그 공백을 지우고 붙인다
        // ("감사합니다 " + "." → "감사합니다."). 직접 친 스페이스 뒤는 그대로 (개선 방안 9번).
        var removedAttachedSpace = false
        if autoSpaceJustInserted, Self.punctuationAttachingToWord.contains(resolved),
           delegate?.textBeforeCursor()?.hasSuffix(" ") == true {
            delegate?.deleteBackward()
            removedAttachedSpace = true
        }
        autoSpaceJustInserted = false
        // 원모아 사전 추천 단어 뒤 자동 공백에 문장부호가 오면 공백을 거둔다 — "감사합니다 ." 방지.
        // 위에서 이미 거뒀으면 또 지우지 않는다.
        if !removedAttachedSpace, let pending = pendingSuggestionSpace, [".", ",", "!", "?"].contains(resolved),
           delegate?.textBeforeCursor()?.hasSuffix(pending) == true {
            delegate?.deleteBackward()
        }
        pendingSuggestionSpace = nil
        if !bypassAutoBracket && insertWithAutoBracket(resolved) {
            // Bracket pair inserted with cursor positioned
        } else {
            delegate?.insertText(resolved)
        }
        if resolved.count == 1, let char = resolved.first {
            abbreviationEngine.processCharacter(char)
        }
        scheduleAutoCapitalizationRefresh()
    }

    func inputNumber(_ number: String) {
        typoMarkPending = false
        cancelAutoSpace()
        autoSpaceJustInserted = false
        if previewMode { return }
        commitCurrent(fixingTypo: true)
        if insertWithAutoBracket(number) {
            // Bracket pair inserted
        } else {
            delegate?.insertText(number)
        }
        scheduleAutoCapitalizationRefresh()
    }

    /// Insert opening bracket + closing bracket, then move cursor back between them.
    /// Returns true if auto-bracket was applied.
    private func insertWithAutoBracket(_ text: String) -> Bool {
        guard KeyboardSettings.shared.autoBracketEnabled,
              let closing = Self.bracketPairs[text] else { return false }
        delegate?.insertText(text + closing)
        // Move cursor back 1 position (between the brackets)
        if let vc = delegate as? KeyboardViewController {
            vc.textDocumentProxy.adjustTextPosition(byCharacterOffset: -1)
        }
        return true
    }

    /// 롱키 타이머가 울렸다 — 팝업을 연다. 받았으면 `true` (키 뷰는 그때만 팝업 모드로 간다).
    ///
    /// **키 위치를 함께 받는다** (이슈 #40). 타이머는 키 뷰마다 따로 돌아서, 누른 뒤 다른 키가
    /// 눌리거나(두 엄지 롤오버 — 앞 키는 `supersedeActiveGesture` 로 이미 확정됐다) 한/영·123 으로
    /// 레이어가 바뀐 뒤에도 울린다. 예전에는 그 시점의 `activeKey`·`keyboardMode` 로 후보를 찾아
    /// 새 키의 후보로 팝업을 열고(ㅈ 을 누른 채 ㄱ → ㅈ 을 떼면 "9", ㄱ 은 사라짐) 다른 레이어의
    /// 같은 칸으로 해석했다(ㅈ 을 누른 채 123 → "$"). 지금 눌린 키가 아니면 버린다.
    ///
    /// 후보는 누를 때 잡아 둔 키 내용·모드(`activeKeyContent`/`activeKeyMode`)로 그리드와 **같은
    /// 함수**(`KeyGridView.longPressBinding`)에서 만든다. 액션이 없는 자리(영문 letter 대문자,
    /// 대체 문자 없는 심볼)는 넘겨받은 `number` 하나가 팝업 텍스트이자 결과다.
    @discardableResult
    func inputLongPressNumber(_ number: String, row: Int, column: Int) -> Bool {
        guard isActiveGridKey(row: row, column: column) else { return false }
        didHandleLongPressNumberInCurrentGesture = true

        let settings = KeyboardSettings.shared
        let mode = activeKeyMode ?? keyboardMode
        let action = KeyGridView.longPressBinding(
            content: activeKeyContent, row: row, column: column, mode: mode,
            layout: settings.layoutCustomization,
            englishLongPressUppercase: settings.englishLongPressUppercaseEnabled,
            storedAction: { settings.secondaryAction(forKey: $0) }
        ).action

        if let action {
            // 그대로 떼면 첫 후보가 들어가므로 후보는 `effectiveCandidates` 하나에서만 만든다
            // (이슈 #37 — 예전에는 `popupOutputs[0]` 이 들어가 롱프레스 출력이 무시됐다).
            // 괄호 자동 닫기의 닫는 괄호 필터는 문자 모드에서만, 그리고 맨 앞 글자(롱프레스
            // 출력)는 빼지 않는다. 팝업 오버레이는 이 배열을 그대로 그린다.
            let shouldFilter = SecondaryKeyAction.filtersClosingBrackets(
                autoBracketEnabled: settings.autoBracketEnabled, mode: mode)
            longPressPopupCandidates = action.effectiveCandidates(filteringClosingBrackets: shouldFilter)
            longPressPopupSelectedIndex = 0
        }

        longPressPopupText = number
        // 팝업이 실제로 열린 순간 한 번 (이슈 #41 — 설정의 "롱프레스 팝업" 햅틱은 예전에 호출부가
        // 없었다). 거른 타이머(위 guard)는 팝업을 열지 않으므로 울리지 않는다.
        if !previewMode { delegate?.triggerLongPressFeedback() }
        // Don't input yet - wait for drag selection or release
        return true
    }

    /// Whether the active key is on the right edge (column 5 or 6) — drag direction is reversed
    private var isRightEdgeKey: Bool {
        guard let col = activeKey?.column else { return false }
        return col >= 5
    }

    /// 팝업 후보 위를 끄는 중. 팝업을 연 키가 아닌 손가락(롤오버로 먼저 확정한 키 등)의 드래그는
    /// 새 키의 선택을 움직이면 안 되므로 버린다 (이슈 #40).
    func updatePopupSelection(row: Int, column: Int, translationX: CGFloat) {
        guard isActiveGridKey(row: row, column: column) else { return }
        guard !longPressPopupCandidates.isEmpty else { return }
        let cellWidth: CGFloat = 40
        // Right-edge keys: left drag = next candidate (negate translationX)
        let effectiveX = isRightEdgeKey ? -translationX : translationX
        let index = Int(effectiveX / cellWidth)
        let clamped = max(0, min(index, longPressPopupCandidates.count - 1))
        if clamped != longPressPopupSelectedIndex {
            longPressPopupSelectedIndex = clamped
            HapticManager.shared.playTap()
        }
    }

    /// 팝업을 띄운 키에서 손을 뗐다 — 고른 후보를 넣는다.
    ///
    /// 팝업이 떠 있던 앞 키가 롤오버·레이어 전환으로 먼저 정리된 뒤 뒤늦게 떼는 경우가 있다.
    /// 예전에는 그 뗌이 `dismissPopup()` 으로 **새로 눌린 키**의 `activeKey` 를 지워, 새 키의
    /// 롱키가 팝업 없이 글자만 넣었다 (이슈 #40). 그런 키의 뗌은 롤오버 기록만 지우고 끝낸다.
    func confirmPopupSelection(row: Int, column: Int) {
        if let i = supersededKeys.firstIndex(where: { $0.row == row && $0.column == column }) {
            supersededKeys.remove(at: i)
            return
        }
        guard isActiveGridKey(row: row, column: column) else { return }
        let mode = activeKeyMode ?? keyboardMode
        if !longPressPopupCandidates.isEmpty {
            let selected = longPressPopupCandidates[longPressPopupSelectedIndex]
            inputNumber(selected)
        } else if let text = longPressPopupText {
            // English letter long-press (uppercase) goes through inputSymbol,
            // not inputNumber: only that path feeds the abbreviation trie and
            // consumes a pending `.on` shift. Without it, long-pressing the
            // first letter of a sentence would leave shift armed and turn the
            // NEXT tap uppercase too ("QUick").
            if mode == .english, text.count == 1, text.first?.isLetter == true {
                inputSymbol(text, bypassAutoBracket: true)
            } else {
                inputNumber(text)
            }
        }
        dismissPopup()
    }

    func dismissPopup() {
        longPressPopupText = nil
        longPressPopupCandidates = []
        longPressPopupSelectedIndex = 0
        // Reset gesture visual state so hints restore immediately after popup ends
        activeKey = nil
        activeKeyContent = nil
        activeKeyMode = nil
        previewVowel = nil
        gestureDirections = []
        gestureStartPoint = nil
    }

    func deleteBackward() {
        cancelAutoSpace()
        autoSpaceJustInserted = false
        // 백스페이스 뒤에는 직접 스페이스·엔터를 치거나 추천을 골라 다음 단어로 넘어갈 때까지 저절로 띄지 않는다.
        autoSpacePausedByBackspace = true
        if previewMode { return }
        noteHabitDeletion()
        if typoMarkPending {
            typoMarkPending = false
            GestureDebugLog.markLastLineDeleted()
        }
        discardHeldPredictionIfJustCompleted()
        // A caret tap can leave the composer pointed at the old glyph; freeze it
        // first so backspace acts at the current caret, not on stale state.
        freezeComposerIfCaretMoved()
        if abbreviationEngine.processBackspace() {
            keyPressFeedback(.delete)
            return
        }
        let action = composer.deleteBackward(
            wholeSyllable: KeyboardSettings.shared.backspaceDeletesWholeSyllable)
        if action == .none {
            delegate?.deleteBackward()
        } else {
            handleComposerAction(action)
        }
        keyPressFeedback(.delete)
        scheduleAutoCapitalizationRefresh()
    }

    func inputSpace() {
        typoMarkPending = false
        cancelAutoSpace()
        autoSpaceJustInserted = false
        autoSpacePausedByBackspace = false
        if previewMode { return }
        pendingPredictionLearn = true
        // Commit composing text first (feeds abbreviation engine via commitCurrent)
        commitCurrent(fixingTypo: true)
        // An abbreviation that just expanded already inserted its own trailing
        // space (`replacement + " "`). Snapshot that BEFORE processCharacter
        // clears the flag: otherwise this space would be read as the user's
        // *first* space and the double-space→period shortcut would turn it into
        // ". " (e.g. "하트 " + space → "하트. "). commitCurrent() only clears the
        // flag when there was composing text to flush, so typing anything after
        // the expansion restores normal period behavior.
        let didJustExpandAbbreviation = abbreviationEngine.canRestoreLastExpansion
        // Process delimiter - if abbreviation matches, delegate handles replacement
        // The engine's delegate callback will insert replacement + delimiter
        abbreviationEngine.processCharacter(" ")
        // If no abbreviation matched, either apply the double-space → period
        // shortcut or insert a plain space.
        if !abbreviationEngine.canRestoreLastExpansion {
            if didJustExpandAbbreviation || !applyPeriodShortcut() {
                delegate?.insertText(" ")
            }
        }
        scheduleAutoCapitalizationRefresh()
    }

    /// Double-space → period. When the user presses space and the text already
    /// ends with `<letter-or-digit><space>`, replace that trailing space with
    /// ". " — mirrors the iOS system keyboard shortcut. Returns true when the
    /// shortcut fired so the caller skips the plain space insertion.
    private func applyPeriodShortcut() -> Bool {
        guard KeyboardSettings.shared.periodOnDoubleSpaceEnabled else { return false }
        guard let before = delegate?.textBeforeCursor(), before.hasSuffix(" ") else { return false }
        // The character before the trailing space must be a letter or digit:
        // skips line starts, runs of spaces, and existing punctuation (so
        // "안녕. " + space doesn't become "안녕.. ").
        guard let preceding = before.dropLast().last,
              preceding.isLetter || preceding.isNumber else { return false }
        delegate?.deleteBackward()      // remove the existing trailing space
        delegate?.insertText(". ")
        return true
    }

    func inputReturn() {
        typoMarkPending = false
        cancelAutoSpace()
        autoSpaceJustInserted = false
        autoSpacePausedByBackspace = false
        if previewMode { return }
        pendingPredictionLearn = true
        commitCurrent(fixingTypo: true)
        abbreviationEngine.processCharacter("\n")
        if !abbreviationEngine.canRestoreLastExpansion {
            delegate?.insertText("\n")
        }
        scheduleAutoCapitalizationRefresh()
    }

    func switchKeyboard() {
        stopBackspaceRepeat()
        commitCurrent(fixingTypo: true)
        delegate?.switchToNextKeyboard()
    }

    /// 키보드 내림 키 (이슈 #51). 지구본과 같이 조합 중인 글자를 먼저 확정한다 — 키보드를 다시
    /// 띄웠을 때 조합 상태가 남아 있으면 다음 입력이 지워진 글자를 되살린다.
    func dismissKeyboard() {
        typoMarkPending = false
        stopBackspaceRepeat()
        commitCurrent(fixingTypo: true)
        delegate?.hideKeyboard()
    }

    /// Move cursor by character offset.
    /// Treats the currently composing character as committed (frozen at old cursor position),
    /// resets composer + abbreviation buffer, then asks delegate to adjust proxy cursor.
    func moveCursor(by offset: Int) {
        typoMarkPending = false
        guard offset != 0 else { return }
        autoSpaceJustInserted = false
        // Freeze any in-progress composition at its current screen position.
        // commitCurrent() clears internal state without touching the proxy.
        commitCurrent()
        // Cursor moves invalidate abbreviation context — reset trie matching state.
        abbreviationEngine.resetBuffer()
        // 커서가 옮겨 가면 「몇 번째 글자」 기록이 맞지 않는다.
        habitTracker.reset()
        predictionEngine.resetRecognitionTrace()
        // 같은 끌기에서 위아래로 옮기던 중이면 그 셈에 얹는다.
        if lineMover?.shift(by: offset) != true {
            cancelLineMove()
            delegate?.moveCursor(by: offset)
        }
        lastCharacterMoveAt = ProcessInfo.processInfo.systemUptime
        scheduleAutoCapitalizationRefresh()
    }

    /// 지금 치는 문단 (줄 이동용, 메모리에만).
    private var paragraphMemory = ParagraphMemory()
    private var lastCharacterMoveAt: TimeInterval = 0

    /// 이번 위아래 끌기 — 읽은 글과 지키려는 가로 자리를 들고 있다 (`CursorLineMover`).
    private var lineMover: CursorLineMover?
    /// 앞뒤 글이 바뀌기를 기다리는 데 쓴다. 테스트에서 바꿔 끼운다.
    var lineMoveScheduler: (TimeInterval, @escaping () -> Void) -> Void = { delay, block in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
    }
    /// 자동일 때 화면 폭에서 빼는 입력란 양옆 여백 — 짐작값. 앱마다 달라 설정에서 한 줄 글자 수로 바꿀 수 있다.
    private static let assumedFieldMargin: CGFloat = 40

    /// 커서를 줄 단위로 옮긴다 (스페이스바 위아래 끌기, 새모아 2027-01-01). 음수 = 위. 움직이면 `onMoved` —
    /// 앱이 글을 문장 · 문단까지만 줘서 더 읽어야 하면 조금 뒤에 불린다.
    /// 줄바꿈은 정확하고, 화면 폭으로 저절로 접힌 줄은 입력란 폭을 짐작한 어림이다 (`CursorLineMap`).
    /// 스페이스바를 새로 끌 때마다 `lines: 0, startsNewDrag: true` 로 먼저 불러 앞 끌기에서 읽은 글을 버린다.
    func moveCursor(lines: Int, startsNewDrag: Bool, onMoved: @escaping () -> Void = {}) {
        if startsNewDrag { cancelLineMove() }
        guard lines != 0, !previewMode else { return }
        typoMarkPending = false
        commitCurrent()
        let mover: CursorLineMover
        if let current = lineMover {
            mover = current
        } else {
            let font = CursorLineMap.font(size: UIFont.preferredFont(forTextStyle: .body).pointSize)
            let width = assumedLineWidth(font: font)
            // 받은 글만으로 옮길 줄이 보이면 바로 움직인 것으로 친다 — 읽는 동안 손을 떼도 공백이 들어가지 않게.
            if CursorLineMap.move(before: delegate?.textBeforeCursor() ?? "", after: delegate?.textAfterCursor() ?? "",
                                  lines: lines, lineWidth: width, font: font) != nil { onMoved() }
            mover = CursorLineMover(host: .init(
                before: { [weak self] in self?.delegate?.textBeforeCursor() ?? "" },
                after: { [weak self] in self?.delegate?.textAfterCursor() ?? "" },
                jump: { [weak self] in self?.delegate?.moveCursor(by: $0) },
                later: lineMoveScheduler,
                recall: { [weak self] in self?.paragraphMemory.paragraph(before: $0) }), lineWidth: width, font: font,
                afterMove: ProcessInfo.processInfo.systemUptime - lastCharacterMoveAt < 0.15)
            lineMover = mover
        }
        mover.move(lines: lines) { [weak self] moved in
            SpaceKeyDiagnostics.recordLineMove(moved: moved)
            guard moved, let self else { return }
            self.autoSpaceJustInserted = false
            self.abbreviationEngine.resetBuffer()
            self.habitTracker.reset()
            self.predictionEngine.resetRecognitionTrace()
            self.scheduleAutoCapitalizationRefresh()
            onMoved()
        }
    }

    /// 다른 키 · 커서 이동이 오면 줄 이동을 끝낸다 — 글을 읽던 중이면 커서를 원래 자리로 되돌린다.
    private func cancelLineMove() {
        lineMover?.cancel()
        lineMover = nil
    }

    private func assumedLineWidth(font: CTFont) -> CGFloat? {
        let characters = KeyboardSettings.shared.cursorLineCharacters
        if characters > 0 { return CursorLineMap.width(forHangulCount: characters, font: font) }
        let width = (delegate?.hostScreenWidth() ?? 0) - Self.assumedFieldMargin
        return width > 0 ? width : nil
    }

    /// The user moved the caret by tapping directly in the host text field
    /// (not via our space-drag / `moveCursor`). iOS has already repositioned
    /// the caret, and the in-progress composing glyph is already rendered as
    /// plain text at its OLD position. Freeze composer state so the next
    /// keystroke starts a fresh composition at the new caret.
    ///
    /// Must NOT touch the proxy (no delete/insert/cursor move): the glyph is
    /// already committed visually, and `updateComposingText`'s delete+insert
    /// simulation is relative to the *current* caret — editing here would
    /// corrupt text at the new position (the "안욥하세욥" bug). `commitCurrent`
    /// is proxy-free and idempotent, so wiring this to `selectionDidChange`
    /// (which also fires for our own programmatic moves) stays safe.
    func handleExternalCursorMove() {
        commitCurrent()
        abbreviationEngine.resetBuffer()
        scheduleAutoCapitalizationRefresh()
    }

    // MARK: - 단어 추천

    /// 캐럿 앞 단어의 완성 후보를 다시 고른다. 후보는 iOS 내장 `UITextChecker` — 공식 언어 목록에 한국어가
    /// 없지만 "ko_KR" 완성어는 자모 단위로 동작한다(안 → 아니·아니면, 감ㅅ → 감사…).
    /// 실기기 실측(iOS 27.2.1): 언어별 첫 호출 ~100ms, 이후 ~7ms, 메모리 +2MB. 메인 스레드 전용
    /// API(NS_SWIFT_UI_ACTOR)라 백그라운드로 못 뺀다. 컨트롤러가 우리 입력·호스트 편집 뒤 **다음 런루프 틱**에
    /// 부른다 — 자동 대문자와 같은 이유(콜백 안에서는 방금 넣은 글자가 문맥에 아직 없다).
    func refreshWordSuggestions() {
        // 추천으로 넣은 공백 뒤에 다른 걸 쳤으면 "문장부호 앞 공백 거두기" 대상이 아니다.
        if let pending = pendingSuggestionSpace, delegate?.textBeforeCursor()?.hasSuffix(pending) != true {
            pendingSuggestionSpace = nil
        }
        // 학습 추천의 아이폰 사전 섞기도 같은 사전을 쓴다 — 첫 호출 비용을 여기서(키보드 등장 · 한/영 전환) 미리 치른다.
        if !previewMode, !keyboardMode.isSymbol, predictionDictionaryLookup == nil {
            let settings = KeyboardSettings.shared
            if settings.predictionEnabled, settings.predictionDictionaryMixEnabled {
                warmUpSuggestionLanguage(suggestionLanguage)
            }
        }
        guard updateWordSuggestionBarVisibility(), !keyboardMode.isSymbol else { return setWordSuggestions([]) }

        let language = suggestionLanguage
        warmUpSuggestionLanguage(language)
        let token = currentSuggestionToken()
        suggestionSourceToken = token
        guard !token.isEmpty else { return setWordSuggestions([]) }
        let range = NSRange(location: 0, length: (token as NSString).length)
        let capitalize = token.first?.isUppercase == true
        let words = (textChecker.completions(forPartialWordRange: range, in: token, language: language) ?? [])
            .map { capitalize ? $0.prefix(1).uppercased() + $0.dropFirst() : $0 }
            .filter { $0.caseInsensitiveCompare(token) != .orderedSame }
            .prefix(3)
        setWordSuggestions(Array(words))
    }

    /// 사전 조회 언어 — 영문 모드는 en_US, 그 밖은 ko_KR.
    private var suggestionLanguage: String { keyboardMode == .english ? "en_US" : "ko_KR" }

    /// 언어별 첫 호출 비용을 키보드가 뜰 때·언어를 바꿀 때 미리 치러 둔다 — 첫 글자에서 멈추지 않게.
    private func warmUpSuggestionLanguage(_ language: String) {
        guard warmedUpSuggestionLanguages.insert(language).inserted else { return }
        _ = textChecker.completions(forPartialWordRange: NSRange(location: 0, length: 1),
                                    in: language == "ko_KR" ? "가" : "a", language: language)
    }

    /// 추천 바 자리만 판정한다(가벼움 — 사전 조회 없음). 컨트롤러가 `viewWillAppear` 에서 높이를 계산하기
    /// **전에** 동기로 불러야 키보드가 뜬 뒤 한 번 더 커지지 않는다.
    /// 이메일·URL·숫자·비밀번호 칸 판정은 자동 대문자와 같은 기준 — 사전 단어가 틀린 입력란이다.
    @discardableResult
    func updateWordSuggestionBarVisibility() -> Bool {
        let enabled = !previewMode
            && KeyboardSettings.shared.wordSuggestionEnabled
            && (delegate?.hostAllowsAutoCapitalization() ?? true)
        if isWordSuggestionBarVisible != enabled { isWordSuggestionBarVisible = enabled }
        return enabled
    }

    /// 추천 단어를 고른다: 캐럿 앞 단어를 지우고 추천 + 공백을 넣는다.
    func acceptWordSuggestion(_ word: String) {
        cancelLineMove()
        typoMarkPending = false
        guard !previewMode else { return }
        // 후보를 고른 단어가 아직 캐럿 앞에 있을 때만 바꾼다. 캐럿 탭을 알리지 않는 호스트(SwiftUI TextField 등)
        // 에서는 낡은 후보가 남아 다른 단어를 지울 수 있다 — 그때는 후보만 새로 고친다.
        let token = currentSuggestionToken()
        guard !token.isEmpty, token == suggestionSourceToken else { return refreshWordSuggestions() }
        // 조합 중 글자는 이미 화면에 있다(delete+insert 시뮬레이션) — 상태만 확정한 뒤 지운다.
        commitCurrent()
        abbreviationEngine.resetBuffer()
        for _ in 0..<token.count { delegate?.deleteBackward() }
        delegate?.insertText(word + " ")
        pendingSuggestionSpace = word + " "
        delegate?.triggerHapticFeedback()
        setWordSuggestions([])
        scheduleAutoCapitalizationRefresh()
    }

    /// 추천 대상 단어. 선택 영역이 있거나 캐럿이 단어 중간이면 없음 — 그때 지우면 선택·뒷부분이 깨진다
    /// ("hel|lo" → "hello lo").
    private func currentSuggestionToken() -> String {
        if delegate?.hostHasSelection() == true { return "" }
        if let next = delegate?.textAfterCursor()?.first, Self.isWordCharacter(next) { return "" }
        return Self.wordSuggestionToken(before: delegate?.textBeforeCursor())
    }

    /// 캐럿 바로 앞 단어 — 끝에서부터 글자(한글 음절·자모·영문)와 아포스트로피(don't)가 이어지는 구간.
    /// 앞쪽 따옴표('감사)는 단어가 아니므로 뺀다.
    static func wordSuggestionToken(before: String?) -> String {
        let run = (before ?? "").reversed().prefix(while: isWordCharacter).reversed()
        return String(run.drop { $0 == "'" || $0 == "’" })
    }

    /// 순수 함수 — `prefix(while:)` 에 넘기므로 메인 액터 격리를 풀어 둔다(기본 격리 MainActor 경고).
    nonisolated private static func isWordCharacter(_ c: Character) -> Bool {
        c.isLetter || c == "'" || c == "’"
    }

    private func setWordSuggestions(_ words: [String]) {
        if wordSuggestions != words { wordSuggestions = words }
    }

    func toggleSpecialCharLayer() {
        isSpecialCharLayerVisible.toggle()
        if isSpecialCharLayerVisible {
            HapticManager.shared.playLayerSwitch()
        }
    }

    func confirmAbbreviation(_ expansion: ShortcutExpansion? = nil) {
        if let expansion = expansion {
            // Confirm specific candidate from multi-choice
            abbreviationEngine.confirmSpecificCandidate(expansion)
        } else {
            abbreviationEngine.confirmPendingCandidate()
        }
        isAbbreviationCandidateVisible = false
        abbreviationCandidate = nil
        abbreviationCandidates = []
    }

    func dismissAbbreviation() {
        abbreviationEngine.dismissPendingCandidate()
        isAbbreviationCandidateVisible = false
        abbreviationCandidate = nil
    }

    func beginBackspacePress() {
        if previewMode { return }
        guard !isBackspacePressing else { return }

        isBackspacePressing = true
        deleteBackward()  // Immediate delete on touch-down.
        startBackspaceRepeat()
    }

    func endBackspacePress() {
        stopBackspaceRepeat()
    }

    // MARK: - Gesture Handling

    /// 방금 긋기를 제스처 로그에 기록했고 아직 다른 입력이 없다 — 다음 입력이
    /// 백스페이스면 그 줄을 오타 후보(`GestureDebugLog.deletedMark`)로 표시한다.
    /// 다른 입력(키·스페이스·기호·엔터·커서 이동)이 오면 지운다.
    private(set) var typoMarkPending = false

    /// 롤오버로 먼저 확정한 키들. 그 키 손가락이 뒤늦게 보내는 move/end/cancel 은 무시한다.
    /// 배열인 이유: 세 손가락 이상이 겹칠 수도 있다(드물다).
    private var supersededKeys: [(row: Int, column: Int)] = []

    private func isSuperseded(row: Int, column: Int) -> Bool {
        supersededKeys.contains { $0.row == row && $0.column == column }
    }

    /// 이 그리드 키가 지금 진행 중인 제스처의 주인인가 — 롱키·팝업 콜백의 문 (이슈 #40).
    /// 롤오버로 먼저 확정한 키, 상태가 이미 정리된 키(레이어 전환·`resetGestureState`)의 늦은
    /// 콜백은 여기서 걸러진다. 슬롯 B(`row == -1`)는 그리드 키가 아니므로 항상 거짓.
    private func isActiveGridKey(row: Int, column: Int) -> Bool {
        guard let active = activeKey, active.row >= 0 else { return false }
        return active.row == row && active.column == column && !isSuperseded(row: row, column: column)
    }

    /// **다른** 그리드 키가 지금 제스처의 주인인가 — 이 키는 롤오버 기록에도 없는 낡은 키다
    /// (그 사이 `resetGestureState` 로 상태가 정리된 뒤 새 키가 눌린 경우, 이슈 #40 리뷰). 그런 키의
    /// 이동·뗌은 새 키의 분석기·억제 플래그·`activeKey` 를 건드리면 안 된다 — 뗌이 새 키의 분석기로
    /// 이 키를 넣고 새 키의 상태를 지워 "ㅇㄴ" 이 되거나, 새 키의 팝업 플래그를 가져가 팝업과 결과를 지운다.
    ///
    /// 슬롯 B(`activeKey.row == -1`)는 **제외**한다: 그리드 키 → 모음 키 롤오버에서 그리드 키의 뗌을
    /// 버리면 안 된다(그 키는 모음 키를 누를 때 롤오버로 확정되지만, 그 경로가 빠져도 글자가 사라지지
    /// 않게). `cancelGesture` 의 문은 슬롯 B 도 막는다 — 취소는 입력을 만들지 않으므로.
    private func isStaleGridKey(row: Int, column: Int) -> Bool {
        guard let active = activeKey, active.row >= 0 else { return false }
        return !(active.row == row && active.column == column)
    }

    /// 두 엄지 롤오버 (이슈 #31/#32): 앞 키를 떼기 전에 다른 그리드 키가 눌리면, 앞 키를
    /// **그때까지 자기 손가락이 그은 만큼**으로 먼저 확정하고 그 손가락의 이후 신호는 버린다.
    ///
    /// 이 처리가 없으면 긋기 상태가 하나뿐이라 새 키가 상태를 덮어쓰고, 아직 눌린 앞 키
    /// 손가락의 미세한 흔들림이 새 키 위치에서 시작한 긋기로 들어가 키 몇 개 거리의 긴
    /// 긋기가 된다 — 제보 로그 `[ㄴ] raw ←225(178°) ⇒ ㅓ`, "는" → "너ㅡㄴ".
    /// 슬롯 B 모음 키(`activeKey.row == -1`)는 자체 파이프라인이라 건드리지 않는다.
    private func supersedeActiveGesture(byRow row: Int, column: Int) {
        guard let prev = activeKey, !(prev.row == row && prev.column == column) else { return }
        supersedeHeldGridKey()
    }

    /// 눌려 있는 그리드 키를 **지금 레이어·자기 획으로** 먼저 확정하고(팝업이 떠 있었으면 확정 없이
    /// 닫는다) 롤오버 기록에 넣어 그 손가락의 이후 신호를 버린다. 부르는 곳은 셋이다.
    /// - 롤오버(`supersedeActiveGesture(byRow:column:)`) — 같은 키 재누름만 거른 뒤.
    /// - 레이어 전환(한/영·123·#+=, 이슈 #40): 안 하면 그 키의 롱키 타이머·뗌이 새 레이어의 같은
    ///   칸으로 해석된다 — ㅈ 을 누른 채 123 을 누르면 "$"(심볼 (1,2) = 4 의 대체 문자), 롱키 없이
    ///   떼도 "4". 떠 있던 팝업은 새 모드로 후보를 다시 걸러 빈 칸·엉뚱한 자리에 남았다. 모드·페이지를
    ///   바꾸기 **전에** 불러야 한다.
    /// - 슬롯 B 모음 키 누름(이슈 #40 리뷰): 슬롯 B 는 `activeKey` 를 (-1,-1) 로 바꾸므로, 안 하면 그
    ///   키의 팝업 뗌이 거절돼 팝업이 다음 키 위에 남는다. 분석기를 초기화하기 **전에** 불러야 한다.
    /// 슬롯 B 자신(`activeKey.row == -1`)은 그리드 키가 아니므로 건드리지 않는다.
    private func supersedeHeldGridKey() {
        guard let prev = activeKey, prev.row >= 0 else { return }
        if popupState.text != nil {
            // 롱프레스 팝업을 띄운 채 다른 키를 누른 경우 — 팝업 후보를 고른 게 아니므로 확정하지 않는다.
            resetGestureState()
        } else {
            gestureEnded(row: prev.row, column: prev.column)
        }
        supersededKeys.append(prev)
    }

    func gestureStarted(row: Int, column: Int, at point: CGPoint) {
        setVowelZone(nil)   // 자음 키일 때만 아래에서 다시 채운다
        // 같은 키를 다시 누르면 지난 롤오버 기록은 의미가 없다(그 손가락은 이미 뗐다).
        supersededKeys.removeAll { $0.row == row && $0.column == column }
        supersedeActiveGesture(byRow: row, column: column)
        typoMarkPending = false
        keyPressFeedback()
        didHandleLongPressNumberInCurrentGesture = false
        didHandleShiftLongPressInCurrentGesture = false
        activeKey = (row, column)
        gestureStartPoint = point
        gestureAnalyzer.settings = KeyboardSettings.shared.gestureSettings
        vowelResolver.swipeProfile = KeyboardSettings.shared.gestureSettings.swipeProfile
        vowelResolver.compoundVowelPath = KeyboardSettings.shared.gestureSettings.compoundVowelPath
        // 활성 키의 내용은 한 제스처 동안 바뀌지 않으므로 여기서 한 번만 조회한다.
        // `keyContent` 는 캐시가 없어 호출마다 `activeLayout` → `koreanLayout` 을 타고
        // 4개 행 배열 + leftCol 배열 + KeyContent 28개를 새로 만든다. 이걸
        // `gestureMoved` 가 터치 포인트마다 반복하고 있었다(120Hz 긋기 1회 = 배열
        // 약 144개, KeyContent 약 672개의 순수 낭비 할당). 익스텐션 ~30MB 한계에서
        // 단명 할당은 그대로 allocator 압박이 된다.
        //
        // 캐시 수명은 **제스처 1회**다. `gestureStarted` 가 항상 새로 채우고
        // `resetGestureState`/`dismissPopup` 이 비우므로, 모드나 심볼 페이지가 바뀌어도
        // 다음 제스처는 반드시 새 값으로 시작한다 — 안 비우면 한/영·123 전환 직후
        // 첫 제스처가 이전 레이아웃으로 해석된다.
        let content = KeyboardMetrics.keyContent(
            at: row, column: column, mode: keyboardMode,
            layout: KeyboardSettings.shared.layoutCustomization, symbolPage: symbolPage)
        activeKeyContent = content
        activeKeyMode = keyboardMode
        // Set columnId before reset() so per-column correction applies from the first touch point.
        // reset() does not clear columnId, but we set it here to prevent leaking the previous key's value.
        if keyboardMode == .korean, let content {
            switch content {
            case .consonant(let consonant):
                gestureAnalyzer.columnId = KeyboardMetrics.columnIndex(for: consonant)
                gestureAnalyzer.forceCardinalOnly = false
                gestureAnalyzer.habit = habitAdjustment(for: consonant)
                let zoneOn = KeyboardSettings.shared.showVowelZoneOnPress
                setVowelZone(zoneOn
                             ? VowelZoneInfo(columnId: gestureAnalyzer.columnId,
                                             habitRotation: gestureAnalyzer.habit.rotationDeg)
                             : nil)
                noteVowelZonePress(held: zoneOn)
            case .vowelPrimitive:
                // ㅣ/ㅡ 키는 4방향 파생모음만 쓰므로 카디널 스냅으로 인식해
                // 기운 긋기(↖↗↙↘)가 의도한 ←→↑↓ 로 가게 한다.
                gestureAnalyzer.columnId = 0
                gestureAnalyzer.forceCardinalOnly = true
                gestureAnalyzer.habit = .zero
            default:
                gestureAnalyzer.columnId = 0
                gestureAnalyzer.forceCardinalOnly = false
                gestureAnalyzer.habit = .zero
            }
        } else {
            gestureAnalyzer.columnId = 0
            gestureAnalyzer.forceCardinalOnly = false
            gestureAnalyzer.habit = .zero
        }
        gestureAnalyzer.reset()
        gestureAnalyzer.addPoint(point)
        gestureDirections = []
        previewVowel = nil
        // Gesture observation fires whenever the callback is set, independent
        // of `previewMode`. The gesture test screen wires this callback while
        // running in production input mode so the sector canvas can mirror
        // the user's stroke even though the keyboard is also inserting text.
        if onPreviewConsonantGesture != nil {
            previewGesturePoints = [point]
            previewGestureColumnId = gestureAnalyzer.columnId
            onPreviewConsonantGesture?(
                .began(startPoint: point, columnId: previewGestureColumnId),
                [],
                nil
            )
        }
    }

    /// 키별 이동. 롤오버로 먼저 확정한 키와 다른 키가 눌린 뒤의 낡은 키(`isStaleGridKey`)의
    /// 손가락 이동은 버린다 — 새 키의 분석기에 들어가면 새 키가 긴 긋기로 읽힌다.
    func gestureMoved(row: Int, column: Int, to point: CGPoint) {
        guard !isSuperseded(row: row, column: column),
              !isStaleGridKey(row: row, column: column) else { return }
        gestureMoved(to: point)
    }

    /// 입력 확정 없이 진행 중인 긋기를 걷는다 (EarlyTouch 미처리 뗌). 롤오버로 먼저 확정한
    /// 키의 늦은 취소는 새 키의 긋기를 지우면 안 되므로 버린다. 다른 키가 지금 눌려 있으면
    /// (그 사이 상태가 정리돼 이 키가 롤오버 기록에도 없는 경우) 마찬가지로 건드리지 않는다.
    func cancelGesture(row: Int, column: Int) {
        if let i = supersededKeys.firstIndex(where: { $0.row == row && $0.column == column }) {
            supersededKeys.remove(at: i)
            return
        }
        if let active = activeKey, !(active.row == row && active.column == column) { return }
        resetGestureState()
    }

    func gestureMoved(to point: CGPoint) {
        gestureAnalyzer.addPoint(point)
        let directions = gestureAnalyzer.getDirections()
        gestureDirections = directions

        // Update preview vowel based on active key type so preview matches actual output.
        // Vowel primitive keys (ㅣ, ㅡ) use the same resolver as input commit;
        // consonant keys use the 8-direction VowelResolver pattern trie.
        // `gestureStarted` 가 같은 인자로 조회해 둔 값을 쓴다(§ activeKeyContent).
        if let content = activeKeyContent {
            switch content {
            case .vowelPrimitive(let primitive):
                previewVowel = resolveVowelFromPrimitiveDrag(primitive: primitive, directions: directions)
            case .consonant:
                // 자음 키도 대각선 진입(↗↖=ㅣ, ↙↘=ㅡ) 후 파생 모음을 실시간으로
                // 미리 보여준다. 실제 입력(handleKoreanModeGesture)과 동일하게
                // resolveConsonantDiagonalVowel 을 먼저 시도하고, 아니면 trie peek.
                previewVowel = resolveConsonantDiagonalVowel(directions)
                    ?? vowelResolver.peekVowel(
                        directions: directions,
                        firstStrokeCardinal: gestureAnalyzer.currentFirstStrokeCardinal())
            default:
                previewVowel = nil
            }
        } else {
            previewVowel = vowelResolver.peekVowel(
                directions: directions,
                firstStrokeCardinal: gestureAnalyzer.currentFirstStrokeCardinal())
        }
        if onPreviewConsonantGesture != nil {
            previewGesturePoints.append(point)
            onPreviewConsonantGesture?(
                .moved(currentPoint: point,
                       points: previewGesturePoints,
                       columnId: previewGestureColumnId),
                directions,
                previewVowel
            )
        }
    }

    func gestureEnded(row: Int, column: Int) {
        // 롤오버로 이미 확정한 키의 실제 뗌 — 두 번 입력하지 않는다.
        if let i = supersededKeys.firstIndex(where: { $0.row == row && $0.column == column }) {
            supersededKeys.remove(at: i)
            return
        }
        // 다른 그리드 키가 눌린 뒤의 낡은 뗌 — 아래 억제 플래그는 그 새 키의 것이므로 **그보다 먼저**
        // 걸러야 한다. 롱키 타이머를 거절당한 키 뷰는 일반 제스처로 남아 뗌이 여기로 온다.
        if isStaleGridKey(row: row, column: column) { return }
        if didHandleLongPressNumberInCurrentGesture {
            didHandleLongPressNumberInCurrentGesture = false
            resetGestureState()
            return
        }
        if didHandleShiftLongPressInCurrentGesture {
            didHandleShiftLongPressInCurrentGesture = false
            resetGestureState()
            return
        }

        // In preview mode, only the slot B vowel key produces output (via its
        // own dedicated gesture pipeline). All consonant / symbol / backspace
        // taps from KeyGridView are dropped so the preview cannot mutate any
        // composer state or insert into a host text field.
        if previewMode {
            // Still consume any gesture-analyzer state so the next press starts clean.
            let (directions, firstStrokeCardinal) = gestureAnalyzer.finalizeGestureDetailed()
            // Surface the final resolved vowel so the gesture test screen
            // shows what the production keyboard would have committed.
            if onPreviewConsonantGesture != nil {
                let resolved = resolvedPreviewVowel(row: row, column: column, directions: directions,
                                                    firstStrokeCardinal: firstStrokeCardinal)
                onPreviewConsonantGesture?(
                    .ended(points: previewGesturePoints,
                           columnId: previewGestureColumnId),
                    directions,
                    resolved
                )
            }
            previewGesturePoints.removeAll()
            resetGestureState()
            return
        }

        // Production-input + observation path: when the callback is set but
        // previewMode is off (live keyboard inside GestureTestView), peek the
        // analyzer state and emit `.ended` BEFORE handing off to the normal
        // input handlers. We must not finalize/reset the analyzer here — the
        // mode-specific handlers below call `finalizeGesture()` themselves.
        if onPreviewConsonantGesture != nil {
            // finalizeGesture() 로 정리된 directions 를 써서 시각화 "최종 결과"가
            // 실제 입력 경로(handleKoreanModeGesture)와 정확히 일치하게 한다.
            // finalizeGesture 는 상태를 바꾸지 않으므로 아래 핸들러가 다시 호출해도 무방.
            let (directions, firstStrokeCardinal) = gestureAnalyzer.finalizeGestureDetailed()
            let resolved = resolvedPreviewVowel(row: row, column: column, directions: directions,
                                                firstStrokeCardinal: firstStrokeCardinal)
            onPreviewConsonantGesture?(
                .ended(points: previewGesturePoints,
                       columnId: previewGestureColumnId),
                directions,
                resolved
            )
            previewGesturePoints.removeAll()
        }

        switch keyboardMode {
        case .symbolFromKorean, .symbolFromEnglish:
            handleSymbolModeTap(row: row, column: column)
        case .english:
            handleEnglishModeTap(row: row, column: column)
        case .korean:
            handleKoreanModeGesture(row: row, column: column)
        }

        resetGestureState()
    }

    private func handleSymbolModeTap(row: Int, column: Int) {
        guard let content = KeyboardMetrics.keyContent(at: row, column: column, mode: keyboardMode, layout: KeyboardSettings.shared.layoutCustomization, symbolPage: symbolPage) else { return }

        switch content {
        case .symbol(let symbol):
            inputSymbol(symbol)
            returnToLettersAfterBracketIfNeeded(symbol)
        case .backspace:
            deleteBackward()
        default:
            break
        }
    }

    private static let bracketCharacters = Set(bracketPairs.keys).union(bracketPairs.values)

    /// 괄호를 탭한 뒤 원래 글자 자판으로 (설정 `returnToLettersAfterBracket`). 탭 처리 중이라
    /// `toggleSymbolMode()` 를 부르지 않는다 — 그 안의 `supersedeHeldGridKey()` 가 지금 떼는 키를 한 번 더 확정한다.
    private func returnToLettersAfterBracketIfNeeded(_ symbol: String) {
        guard keyboardMode.isSymbol, Self.bracketCharacters.contains(symbol) else { return }
        let enabled = KeyboardSettings.shared.returnToLettersAfterBracket
        let before = keyboardMode
        if enabled {
            symbolPage = 0
            keyboardMode = keyboardMode.toggleSymbol()
        }
        if !previewMode {
            KeyboardSettings.shared.recordBracketReturnDiagnostic(
                "괄호 \(symbol) · 설정 \(enabled ? "ON" : "OFF") · \(String(describing: before)) → \(String(describing: keyboardMode))")
        }
    }

    private func handleEnglishModeTap(row: Int, column: Int) {
        guard let content = KeyboardMetrics.keyContent(at: row, column: column, mode: .english) else { return }

        switch content {
        case .symbol(let symbol):
            inputSymbol(symbol)
        case .backspace:
            deleteBackward()
        case .functional(let kind):
            switch kind {
            case .shift: toggleShift()
            default: break
            }
        default:
            break
        }
    }

    private func handleKoreanModeGesture(row: Int, column: Int) {
        // 옵트인 실측 로그용 원시 획(트림 전) — finalize 는 상태를 바꾸지 않으므로
        // 호출 순서와 무관하게 유효하다. 로깅이 꺼져 있으면 비용 0 에 가깝게.
        let debugLogEnabled = KeyboardSettings.shared.gestureDebugLogEnabled
        let debugRawStrokes = debugLogEnabled ? gestureAnalyzer.currentStrokeInfos() : []
        let debugFinalStrokes = debugLogEnabled ? gestureAnalyzer.finalizedStrokeInfos() : []

        func debugLog(keyLabel: String, result: String) {
            guard debugLogEnabled, !debugRawStrokes.isEmpty else { return }
            GestureDebugLog.append(keyLabel: keyLabel,
                                   raw: debugRawStrokes,
                                   finalized: debugFinalStrokes,
                                   keyWidth: gestureAnalyzer.keyWidth,
                                   result: result)
            typoMarkPending = true
        }

        let (directions, firstStrokeCardinal) = gestureAnalyzer.finalizeGestureDetailed()

        guard let content = KeyboardMetrics.keyContent(at: row, column: column, mode: .korean, layout: KeyboardSettings.shared.layoutCustomization) else { return }

        switch content {
        case .consonant(let consonant):
            if directions.isEmpty {
                // No gesture - treat as tap
                inputConsonant(consonant)
                noteHabitSample(key: consonant, vowel: nil, directions: [])
            } else {
                // Gesture completed - input consonant + vowel
                inputConsonant(consonant)

                let vowel = resolveConsonantDiagonalVowel(directions)
                    ?? vowelResolver.resolve(directions: directions,
                                             firstStrokeCardinal: firstStrokeCardinal).vowel
                if let vowel {
                    inputVowel(vowel)
                }
                noteHabitSample(key: consonant, vowel: vowel, directions: directions)
                debugLog(keyLabel: String(describing: consonant),
                         result: vowel.map { String($0.compatibilityCharacter) } ?? "(무효)")
            }

        case .symbol(let symbol):
            inputSymbol(symbol)

        case .backspace:
            deleteBackward()

        case .vowelPrimitive(let primitive):
            if directions.isEmpty {
                inputVowelPrimitive(primitive)
            } else {
                if let vowel = resolveVowelFromPrimitiveDrag(primitive: primitive, directions: directions) {
                    inputVowel(vowel)
                    debugLog(keyLabel: String(describing: primitive),
                             result: String(vowel.compatibilityCharacter))
                } else {
                    inputVowelPrimitive(primitive)
                    debugLog(keyLabel: String(describing: primitive), result: "(폴백 탭)")
                }
            }

        default:
            break
        }
    }

    // MARK: - 긋기 버릇 맞추기 (개선 방안 13번)

    /// 이 자음 키에 맞춘 값. 설정을 끄면 맞춘 값도 쓰지 않는다.
    /// 같은 값이면 발행하지 않는다 — 누를 때마다 오버레이 트리를 다시 그리지 않게.
    private func setVowelZone(_ zone: VowelZoneInfo?) {
        guard gestureState.vowelZone != zone else { return }
        gestureState.vowelZone = zone
    }

    /// 구역 보기 진단 (새모아 2026-11-28) — 이 키보드 실행 동안의 숫자. 앱 미리보기(`previewMode`)는 세지 않는다
    /// (앱 프로세스가 키보드 기록을 덮지 않게).
    private(set) var vowelZoneDiagnostics = VowelZoneDiagnostics()
    private var lastVowelZoneDiagnosticWrite: Date?

    private func noteVowelZonePress(held: Bool) {
        guard !previewMode else { return }
        let mismatch = vowelZoneDiagnostics.recordPress(
            held: held, stored: KeyboardSettings.shared.storedShowVowelZoneOnPress())
        // 첫 누름 · 이 실행의 첫 어긋남은 바로, 그 밖에는 2초에 한 번만 적는다(누를 때마다 쓰지 않게).
        let firstMismatch = mismatch && vowelZoneDiagnostics.mismatches == 1
        if firstMismatch || lastVowelZoneDiagnosticWrite.map({ Date().timeIntervalSince($0) >= 2 }) ?? true {
            flushVowelZoneDiagnostic()
        }
    }

    /// 지금까지의 숫자를 App Group 에 적는다. 키보드가 내려가거나 백그라운드로 갈 때 컨트롤러가 부른다.
    func flushVowelZoneDiagnostic() {
        guard !previewMode else { return }
        let s = KeyboardSettings.shared
        let load = s.lastLoad.map { (at: $0.at, reason: $0.reason.rawValue, vowelZone: $0.vowelZone) }
        s.recordVowelZoneDiagnostic(vowelZoneDiagnostics.line(
            lastLoad: load, notices: s.crossProcessNoticeCount, dropped: s.crossProcessDroppedCount))
        lastVowelZoneDiagnosticWrite = Date()
    }

    private func habitAdjustment(for consonant: Choseong) -> GestureHabitAdjustment {
        guard KeyboardSettings.shared.gestureHabitEnabled else { return .zero }
        return habitLearner.adjustment(for: consonant)
    }

    /// 자음 키 긋기 · 탭 하나를 남긴다 (숫자만). 만든 글자의 자리는 다음 갱신에서 정한다.
    private func noteHabitSample(key: Choseong, vowel: Jungseong?, directions: [GestureDirection]) {
        if let onConsonantGestureMeasured {
            let analyzer = gestureAnalyzer
            onConsonantGestureMeasured(GestureCalibrationSample(
                key: key, vowel: vowel, directions: directions,
                netVector: analyzer.netDisplacement,
                strokeVectors: analyzer.finalizedStrokeInfos().map(\.vector),
                maxDisplacement: analyzer.maxDisplacementFromStart,
                returnDistance: analyzer.returnDistanceFromFarthest,
                keyWidth: analyzer.keyWidth,
                swipeThreshold: analyzer.effectiveThreshold,
                reversalThreshold: analyzer.effectiveReversalThreshold,
                rotationOffset: analyzer.settings.recognizerRotationOffset(forColumn: analyzer.columnId),
                fourWay: analyzer.settings.swipeProfile.fourWayMode))
        }
        // 버릇 맞추기를 꺼도 짝짓기는 돈다 — 오타 세기용. 맞춘 값은 `tickGestureHabit` 에서만 바뀐다.
        guard !previewMode else { return }
        TypoDiagnostics.gestureNoted()
        habitTracker.note(GestureHabitSample(
            key: key, vowel: vowel, directions: directions,
            maxDisplacement: gestureAnalyzer.maxDisplacementFromStart,
            swipeThreshold: gestureAnalyzer.effectiveThreshold))
    }

    /// 지우기 직전 — 지운 글과 다시 친 글을 맞대어 보려고 지우기 전 문맥을 잡아 둔다.
    private func noteHabitDeletion() {
        habitTracker.noteDeletion(before: delegate?.textBeforeCursor())
    }

    /// 문맥이 바뀐 뒤 — 지우고 다시 친 글이 끝났으면 오타 하나로 센다.
    private func tickGestureHabit(before: String?) {
        // 짝짓기는 늘 돌린다(오타 세기) — 버릇 맞추기가 꺼졌으면 나온 짝을 버린다.
        let pair = habitTracker.tick(before: before, composerIdle: composer.state == .empty)
        guard KeyboardSettings.shared.gestureHabitEnabled else { return }
        guard let pair,
              let observation = GestureHabitLearner.classify(wrong: pair.wrong, correct: pair.correct) else { return }
        let count = (habitLearner.model.counters[observation.counterKey] ?? 0) + 1
        let event = habitLearner.record(observation)
        // 어떤 오타를 세어 무엇을 맞췄는지 제스처 상세 기록에 한 줄 (사용자 결정 2026-11-17 1가 — 모음만). 진짜 키보드(.readWrite)에서만 — 앱 미리보기는 남기지 않는다.
        if gestureHabitPersistence == .readWrite, KeyboardSettings.shared.gestureDebugLogEnabled {
            GestureDebugLog.appendLine(GestureHabitLearner.logLine(
                observation: observation, wrong: pair.wrong, correct: pair.correct, count: count, event: event))
        }
        habitDirty = true
        // 한 걸음 맞췄으면 바로 저장한다 — 키보드가 닫히기 전에 꺼져도 맞춘 값이 남게.
        if event != nil, habitStoreWritable {
            habitDirty = false
            GestureHabitStore.save(habitLearner.model)
        }
    }

    /// 키보드가 닫힐 때: 센 것 · 맞춘 것을 저장하고, 짝짓기 기록을 비운다.
    private func flushGestureHabit() {
        habitTracker.reset()
        guard habitDirty, habitStoreWritable else { return }
        habitDirty = false
        GestureHabitStore.save(habitLearner.model)
    }

    /// 앱 「입력 기록 보드」에서 되돌리기 · 처음으로를 누른 것을 반영한다.
    private func applyPendingGestureHabitEdits() {
        guard !previewMode, gestureHabitPersistence == .readWrite else { return }
        let edits = GestureHabitStore.loadEdits()
        guard !edits.isEmpty, habitLearner.apply(edits: edits) else { return }
        // 새 판 파일은 그 판이 반영하지 않은 「처음으로」(사용자가 일부러 지움)가 있을 때만 지운다 (사용자 결정 131).
        if !habitNewerVersionFiles.isEmpty {
            habitNewerVersionFiles = GestureHabitStore.deleteNewerVersionFiles(habitNewerVersionFiles, for: edits)
        }
        guard habitStoreWritable else { return }
        GestureHabitStore.save(habitLearner.model)
    }

    /// 테스트용 — 지금 맞춘 값 · 센 수.
    var gestureHabitModel: GestureHabitModel { habitLearner.model }

    // MARK: - Gesture preview text (완성될 글자)

    /// 긋는 동안 미리보기에 띄울 **완성 글자**. 자음 키면 그 자음 + 모음("조"),
    /// 모음 키면 조합 중인 초성이 있을 때 초성 + 모음, 없으면 모음만.
    /// 화면 갱신마다 불리지만 계산은 음절 하나를 만드는 것뿐이라 가볍다.
    func gesturePreviewText(for vowel: Jungseong?) -> String? {
        guard let vowel else { return nil }
        if vowel == .ㆍ { return String(vowel.compatibilityCharacter) }
        if case .consonant(let consonant)? = activeKeyContent {
            return String(HangulConstants.composeSyllable(choseong: consonant, jungseong: vowel))
        }
        if case .choseong(let consonant) = composer.state {
            return String(HangulConstants.composeSyllable(choseong: consonant, jungseong: vowel))
        }
        return String(vowel.compatibilityCharacter)
    }

    // MARK: - Prediction (학습형 단어 추천)

    private func observePredictionSettings() {
        let settings = KeyboardSettings.shared
        // `@Published` 는 willSet 에서 발행하므로 받은 값을 그대로 쓴다.
        settings.$predictionEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.updateCandidateBarVisibility(predictionEnabled: enabled)
                if !enabled { self?.setPredictionSuggestions([]) }
            }
            .store(in: &predictionSettingsCancellables)
        settings.$predictionResetToken
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] token in self?.applyPredictionResetIfNeeded(token: token) }
            .store(in: &predictionSettingsCancellables)
    }

    private func updateCandidateBarVisibility(
        predictionEnabled: Bool = KeyboardSettings.shared.predictionEnabled
    ) {
        // 미리보기(메인 앱 설정 화면)는 추천 바 몫의 높이를 받지 않으므로 그리지 않는다.
        // 원모아 사전 추천 바(`isWordSuggestionBarVisible`)도 같은 자리 — 둘은 설정에서 한 번에 하나만 켜진다(사용자 결정 2026-11-24 1가).
        let visible = isAbbreviationCandidateVisible || isWordSuggestionBarVisible
            || (predictionEnabled && !previewMode)
        if isCandidateBarVisible != visible { isCandidateBarVisible = visible }
    }

    private func setPredictionSuggestions(_ suggestions: [String]) {
        guard predictionSuggestions != suggestions else { return }
        if !suggestions.isEmpty {
            predictionEngine.recordShown(includesPhrase: suggestions.contains { $0.contains(" ") })
            predictionStatsDirty = true
        }
        predictionSuggestions = suggestions
    }

    /// 다음 런루프 틱에 추천을 다시 계산한다. 한 키에 삽입·삭제가 여러 번 일어나도 한 번만 돈다.
    ///
    /// 다음 틱으로 미루는 이유는 자동 대문자와 같다: 방금 넣은 글자가 프록시의
    /// `documentContextBeforeInput` 에 아직 반영되지 않았을 수 있다.
    func schedulePredictionRefresh() {
        guard !predictionRefreshScheduled else { return }
        predictionRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.predictionRefreshScheduled = false
            self?.refreshPredictions()
        }
    }

    /// 문맥을 읽어 (끝난 단어가 있으면 학습하고) 추천을 갱신한다.
    func refreshPredictions() {
        guard !previewMode else { return }
        let settings = KeyboardSettings.shared
        let rawBefore = delegate?.textBeforeCursor()
        tickGestureHabit(before: rawBefore)
        let before = rawBefore ?? ""
        paragraphMemory.note(before: before)

        // 보류한 단어 뒤에 다른 글자를 쳤다(또는 문맥이 바뀌었다) — 이제 오타로 지울 일이 없으니 배운다.
        if let held = heldPrediction {
            let completed = predictionEngine.completedWordConsideringManual(in: before)
            if completed?.signature != held.signature {
                if let completed, isManualWordAbsorbing(held: held, into: completed) {
                    // 직접 넣은 단어("A-4")를 치는 도중 앞부분("A")이 끝난 단어로 잡혔던 것 — 배우지 않는다.
                    heldPrediction = nil
                    heldRecognition = nil
                } else {
                    commitHeldPrediction()
                }
            }
        }

        if pendingPredictionLearn {
            pendingPredictionLearn = false
            if settings.predictionLearningEnabled, delegate?.hostAllowsLearning() ?? true {
                learnCompletedWord(in: before)
            }
        }

        guard settings.predictionEnabled else {
            setPredictionSuggestions([])
            return
        }
        applyPredictionResetIfNeeded(token: settings.predictionResetToken)
        let context = predictionEngine.suggestionContext(in: before)
        // 앞 두 단어 (개선 방안 8번): previous 바로 앞 단어도 함께 넘긴다.
        let earlier = predictionEngine.precedingWords(in: Substring(before).dropLast(context.current.count), max: 2)
        let learned = predictionEngine.scoredSuggestions(
            prefix: context.current, previous: context.previous,
            beforePrevious: earlier.count == 2 ? earlier[0] : nil)
        // 아이폰 사전 섞기 (사용자 결정 2026-12-25): 배운 말로 못 채운 칸을 사전 완성어로 채운다.
        let candidates = PredictionEngine.mergingDictionaryCompletions(
            learned, dictionary: predictionDictionaryWords(for: context.current, learnedCount: learned.count),
            typed: context.current, enabled: settings.predictionDictionaryMixEnabled)
        let texts = candidates.map(\.text)
        // 알아차림 재기 (개선 방안 17번): 이 단어를 치는 동안 몇 글자째에 무엇이 떴는지 엔진이 적어 둔다.
        predictionEngine.noteShown(candidates, typedLength: context.current.count,
                                   countAsShown: !texts.isEmpty && texts != predictionSuggestions)
        setPredictionSuggestions(texts)
    }

    /// 아이폰 사전 섞기에 쓸 완성어. 필요할 때만 조회한다 — 설정 꺼짐 · 입력 중 단어 없음(다음 단어 추천) ·
    /// 배운 말로 칸이 다 참 · 기호 모드 · 이메일·URL·숫자·비밀번호 칸(원모아 사전 추천과 같은 기준)이면 빈 목록.
    /// `UITextChecker` 는 메인 스레드 전용이라 여기(메인)에서 부른다.
    private func predictionDictionaryWords(for token: String, learnedCount: Int) -> [String] {
        guard KeyboardSettings.shared.predictionDictionaryMixEnabled, !token.isEmpty,
              learnedCount < PredictionEngine.defaultLimit, !keyboardMode.isSymbol,
              delegate?.hostAllowsAutoCapitalization() ?? true else { return [] }
        let language = suggestionLanguage
        if let lookup = predictionDictionaryLookup { return lookup(token, language) }
        warmUpSuggestionLanguage(language)
        let range = NSRange(location: 0, length: (token as NSString).length)
        return textChecker.completions(forPartialWordRange: range, in: token, language: language) ?? []
    }

    /// 방금 끝난 단어를 바로 배우지 않고 보류한다. 앞에 보류한 단어가 있으면 그것을 먼저 배운다.
    private func learnCompletedWord(in before: String) {
        let acceptedWord = pendingAcceptedPredictionWord
        pendingAcceptedPredictionWord = nil
        guard let completed = predictionEngine.completedWordConsideringManual(in: before),
              completed.signature != lastLearnedSignature else { return }
        commitHeldPrediction()
        lastLearnedSignature = completed.signature
        heldPrediction = completed
        heldPredictionAccepted = acceptedWord.map {
            PredictionEngine.normalized($0) == PredictionEngine.normalized(completed.word)
        } ?? false
        // 알아차림 재기: 배우기 전에 판정한다(그 전 쓴 횟수로 「알고 있었나」를 봄). 추천을 끈 때는 세지 않는다.
        heldRecognition = KeyboardSettings.shared.predictionEnabled
            ? predictionEngine.recognitionOutcome(
                for: completed.word, acceptedAtLength: heldPredictionAccepted ? lastAcceptedTypedLength : nil)
            : nil
    }

    /// `completed` 가 직접 넣은 단어이고, 보류한 단어가 그 단어의 앞부분(같은 토큰, 사이에 공백 없음)인지.
    private func isManualWordAbsorbing(
        held: (word: String, previous: String?, signature: String),
        into completed: (word: String, previous: String?, signature: String)
    ) -> Bool {
        guard predictionEngine.isManual(completed.word),
              completed.signature.hasPrefix(held.signature) else { return false }
        return !completed.signature.dropFirst(held.signature.count).contains(where: { $0.isWhitespace })
    }

    /// 메인 앱 「학습 내용」 화면에서 넣고·고치고·지운 것(단어 · 구절)을 반영한다. 키보드가 뜰 때마다 부른다.
    /// 지우기 요청을 먼저 반영한다 — 지운 뒤 넣은 단어가 늦게 온 지우기에 함께 지워지지 않게.
    func applyPendingPredictionEdits() {
        applyPendingGestureHabitEdits()
        let settings = KeyboardSettings.shared
        // 추천도 학습도 끈 사용자는 학습 파일을 읽지 않는다 — 요청은 파일에 남아 켤 때 반영된다.
        guard !previewMode, settings.predictionEnabled || settings.predictionLearningEnabled else { return }
        applyPredictionResetIfNeeded(token: settings.predictionResetToken)
        let edits = PredictionStore.loadEdits()
        guard !edits.isEmpty, predictionEngine.apply(edits: edits) else { return }
        schedulePredictionSave()
        schedulePredictionRefresh()
    }

    /// 보류한 단어를 배운다.
    private func commitHeldPrediction() {
        guard let held = heldPrediction else { return }
        heldPrediction = nil
        let recognition = heldRecognition
        heldRecognition = nil
        applyPredictionResetIfNeeded(token: KeyboardSettings.shared.predictionResetToken)
        // 같은 문장에서 앞에 띄어 쓴 단어들 — 앞 두 단어 · 구절을 배우는 데 쓴다.
        let preceding = predictionEngine.precedingWords(
            in: Substring(held.signature).dropLast(held.word.count), max: PredictionEngine.maxPhraseWords - 1)
        if predictionEngine.learn(word: held.word, previous: held.previous, precedingWords: preceding,
                                  accepted: heldPredictionAccepted) {
            if let recognition { predictionEngine.recordRecognition(recognition) }
            schedulePredictionSave()
        }
    }

    /// 단어를 끝내자마자(뒤에 다른 글자를 치기 전에) 백스페이스를 눌렀으면 그 단어를 배우지 않는다.
    /// 지운 뒤 같은 단어를 다시 끝내면 다시 보류하도록 서명도 지운다.
    private func discardHeldPredictionIfJustCompleted() {
        guard let held = heldPrediction else { return }
        let before = delegate?.textBeforeCursor() ?? ""
        guard predictionEngine.completedWordConsideringManual(in: before)?.signature == held.signature else { return }
        heldPrediction = nil
        heldRecognition = nil
        lastLearnedSignature = nil
    }

    /// 추천 단어(또는 구절)를 골랐다: 입력 중인 단어를 지우고 고른 단어 + 스페이스를 넣는다.
    /// 구절이면 마지막 단어를 뺀 안쪽 단어들을 여기서 배운다 — 마지막 단어는 직접 친 단어처럼 보류했다 배운다.
    func acceptPrediction(_ word: String) {
        cancelAutoSpace()
        autoSpaceJustInserted = false
        autoSpacePausedByBackspace = false
        guard !previewMode else { return }
        let before = delegate?.textBeforeCursor() ?? ""
        let context = predictionEngine.suggestionContext(in: before)
        let current = context.current
        if word.contains(" ") { learnInnerWords(ofPhrase: word, before: before, current: current) }
        // 조합 중인 글자는 이미 화면에 있고 `current` 에 포함돼 있다. 조합 상태만 버리고
        // 화면의 글자는 아래에서 함께 지운다 (`commitCurrent` 는 약어 엔진에 글자를
        // 흘려보내므로 쓰지 않는다).
        lastComposingText = ""
        composer.reset()
        abbreviationEngine.resetBuffer()
        for _ in 0..<current.count {
            delegate?.deleteBackward()
        }
        delegate?.insertText(PredictionEngine.matchingCase(of: word, to: current) + " ")
        // 바로 뒤 . , ? ! 는 이 공백을 지우고 붙인다 (개선 방안 9번, 사용자 결정 2026-11-13).
        autoSpaceJustInserted = true
        lastAcceptedTypedLength = current.count
        predictionEngine.recordAccepted(word: word, typed: current)
        pendingAcceptedPredictionWord = word.split(separator: " ").last.map(String.init) ?? word
        predictionStatsDirty = true
        pendingPredictionLearn = true
        delegate?.triggerHapticFeedback()
        scheduleAutoCapitalizationRefresh()
        schedulePredictionRefresh()
    }

    /// 고른 구절의 안쪽 단어들(마지막 단어 제외)을 쓴 것으로 센다. 학습을 끈 때 · 막힌 입력란에서는 하지 않는다.
    private func learnInnerWords(ofPhrase phrase: String, before: String, current: String) {
        guard KeyboardSettings.shared.predictionLearningEnabled, delegate?.hostAllowsLearning() ?? true else { return }
        let words = phrase.split(separator: " ").map(String.init)
        guard words.count >= 2 else { return }
        commitHeldPrediction()
        var chain = predictionEngine.precedingWords(
            in: Substring(before).dropLast(current.count), max: PredictionEngine.maxPhraseWords - 1)
        var learned = false
        for inner in words.dropLast() {
            learned = predictionEngine.learn(word: inner, previous: chain.last, precedingWords: chain, accepted: true) || learned
            chain.append(inner)
            if chain.count > PredictionEngine.maxPhraseWords - 1 { chain.removeFirst() }
        }
        if learned { schedulePredictionSave() }
    }

    /// 추천 단어(구절)를 길게 눌렀다: 학습 데이터에서 지운다.
    func forgetPrediction(_ word: String) {
        guard !previewMode else { return }
        if word.contains(" ") {
            predictionEngine.forget(phrase: word)
        } else {
            predictionEngine.forget(word: word)
        }
        schedulePredictionSave()
        HapticManager.shared.playLongPress()
        refreshPredictions()
    }

    /// 메인 앱에서 "학습 데이터 지우기"를 눌렀으면 키보드 쪽 학습 데이터도 비운다.
    private func applyPredictionResetIfNeeded(token: String) {
        guard !token.isEmpty, token != predictionEngine.model.appliedResetToken else { return }
        // 앱에서 일부러 지웠다 — 새 판 파일도 그 판이 이 지우기를 반영하지 않았으면 지우고 저장을 다시 연다
        // (사용자 결정 131). 이미 반영했으면(그 판이 지운 뒤 다시 배운 자료) 남겨 두고 계속 저장하지 않는다.
        if !predictionNewerVersionFiles.isEmpty {
            predictionNewerVersionFiles = PredictionStore.deleteNewerVersionFiles(
                predictionNewerVersionFiles, forResetToken: token)
            if predictionNewerVersionFiles.isEmpty, !predictionHasUnreadableLocal {
                predictionStoreWritable = true
            }
        }
        predictionEngine.reset(appliedResetToken: token)
        lastLearnedSignature = nil
        heldPrediction = nil
        heldRecognition = nil
        setPredictionSuggestions([])
        schedulePredictionSave()
    }

    /// 학습할 때마다 바로 쓰지 않고 잠시 모아 한 번에 저장한다.
    private func schedulePredictionSave() {
        guard predictionStoreWritable else { return }
        predictionSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.savePredictionNow()
        }
        predictionSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// 키보드가 닫힐 때: 보류한 단어를 배우고, 미뤄 둔 저장(또는 효과 측정 숫자)을 바로 저장한다.
    func flushPredictionSave() {
        flushGestureHabit()
        commitHeldPrediction()
        // 키보드가 닫힌다 — 치던 단어의 알아차림 기록은 버린다(다시 열면 새로 셈).
        predictionEngine.resetRecognitionTrace()
        let pending = predictionSaveWorkItem != nil
        predictionSaveWorkItem?.cancel()
        predictionSaveWorkItem = nil
        guard pending || predictionStatsDirty, predictionStoreWritable else { return }
        savePredictionNow()
    }

    private func savePredictionNow() {
        predictionSaveWorkItem = nil
        predictionStatsDirty = false
        let saveStart = ProcessInfo.processInfo.systemUptime
        PredictionStore.save(predictionEngine.model)
        EarlyTouchDiagnostics.predictionSaveTook(ms: (ProcessInfo.processInfo.systemUptime - saveStart) * 1000)
        KeyboardSettings.shared.recordPredictionDiagnostic(
            predictionEngine.diagnosticLine + "\n알아차림: " + predictionEngine.recognitionDiagnosticLine)
    }

    // MARK: - 멈추면 저절로 띄기 (새모아, 2026-11-11)
    //
    // 한글을 친 뒤 `autoSpaceDelay` 동안 아무 키도 안 누르면 스페이스를 친 것과 똑같이 처리한다
    // (`inputSpace` — 조합 끝내기 · 단축어 · 단어 학습 · 스페이스 두 번 → 마침표 모두 그대로).
    // - 한글 모드 · 맨 끝 글자가 한글일 때만. 글 가운데(커서 뒤에 같은 줄 글이 있음)에서는 하지 않는다.
    // - 단어 학습을 막는 입력란(이메일 · 주소 · 전화 · 비밀번호 · 인증번호 등)에서는 하지 않는다.
    // - 백스페이스를 누르면 멈추고, 직접 스페이스 · 엔터 · 추천 고르기로 다음 단어로 넘어가면 다시 켠다.
    // - 저절로 띈 바로 뒤의 . , ? ! 는 그 공백을 지우고 붙인다(`inputSymbol`).
    // - 저절로 띈 바로 뒤의 스페이스는 지금처럼 "스페이스 두 번 → 마침표" 가 된다(사용자 결정).

    /// 기다리는 시간(초). 사용자 결정 1초 고정. 테스트만 바꾼다.
    static var autoSpaceDelay: TimeInterval = 1.0
    /// 저절로 띈 공백 · 추천 고르기가 붙인 공백 뒤에 붙이는 문장부호.
    static let punctuationAttachingToWord: Set<String> = [".", ",", "?", "!"]

    private var autoSpaceWorkItem: DispatchWorkItem?
    /// 백스페이스 뒤 — 다음 단어로 넘어갈 때까지 저절로 띄지 않는다.
    private(set) var autoSpacePausedByBackspace = false
    /// 방금 넣은 공백이 저절로 띈 것 또는 추천 고르기가 붙인 것인지 (바로 뒤 문장부호를 붙이는 데 쓴다).
    /// 직접 친 스페이스 · 다른 입력 · 커서 이동은 끈다.
    private(set) var autoSpaceJustInserted = false

    private func scheduleAutoSpace() {
        cancelAutoSpace(.rescheduled)
        if let reason = autoSpaceSessionBlockReason() {
            AutoSpaceDiagnostics.skipped(reason, at: .schedule)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.autoSpaceWorkItem = nil
            self?.insertAutoSpaceIfAppropriate()
        }
        autoSpaceWorkItem = work
        AutoSpaceDiagnostics.scheduled()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.autoSpaceDelay, execute: work)
    }

    /// 예약 · 띄우기 둘 다 거치는 가드 — 차례가 곧 리포트 「저절로 띄기」 줄의 까닭 차례다.
    private func autoSpaceSessionBlockReason() -> AutoSpaceDiagnostics.Reason? {
        if previewMode { return .preview }
        if keyboardMode != .korean { return .notKorean }
        if autoSpacePausedByBackspace { return .pausedByBackspace }
        if !KeyboardSettings.shared.autoSpaceOnPauseEnabled { return .settingOff }
        return nil
    }

    /// 기다리던 저절로 띄기를 취소한다. 키보드가 내려갈 때도 부른다.
    /// `cause` 는 리포트 「저절로 띄기」 줄의 셈에만 쓴다(기다리던 것이 있을 때만 센다).
    /// 모든 입력이 지나는 길이라 글을 읽던 줄 이동도 여기서 끝낸다.
    func cancelAutoSpace(_ cause: AutoSpaceDiagnostics.CancelCause = .other) {
        cancelLineMove()
        if let work = autoSpaceWorkItem {
            work.cancel()
            AutoSpaceDiagnostics.cancelled(cause)
        }
        autoSpaceWorkItem = nil
    }

    /// 키보드가 내려갈 때: 기다리던 것을 취소하고, 백스페이스로 멈춘 상태도 푼다(다음에 열면 새로 시작).
    func endAutoSpaceSession() {
        cancelAutoSpace(.other)
        autoSpacePausedByBackspace = false
        autoSpaceJustInserted = false
    }

    /// 시간이 다 됐다: 조건이 맞으면 스페이스를 친 것처럼 띄운다. 띄웠으면 `true`.
    @discardableResult
    func insertAutoSpaceIfAppropriate() -> Bool {
        func skip(_ reason: AutoSpaceDiagnostics.Reason) -> Bool {
            AutoSpaceDiagnostics.skipped(reason, at: .fire)
            return false
        }
        if let reason = autoSpaceSessionBlockReason() { return skip(reason) }
        guard delegate?.hostAllowsLearning() ?? false else { return skip(.hostBlocked) }
        // 천지인 조합 중 표시("ㅇㆍㆍ")는 아직 끝난 글자가 아니다.
        guard !composer.composingDisplay.contains("ㆍ") else { return skip(.dotComposing) }
        guard let last = delegate?.textBeforeCursor()?.last, Self.isHangul(last) else { return skip(.lastNotHangul) }
        if let after = delegate?.textAfterCursor(), let next = after.first, !next.isNewline { return skip(.textAfterCursor) }
        AutoSpaceDiagnostics.inserted()
        inputSpace()
        autoSpaceJustInserted = true
        schedulePredictionRefresh()
        return true
    }

    /// 한글 음절 또는 호환 자모(천지인 ㆍ 제외).
    private static func isHangul(_ character: Character) -> Bool {
        guard character != "ㆍ", let scalar = character.unicodeScalars.first,
              character.unicodeScalars.count == 1 else { return false }
        return (0xAC00...0xD7A3).contains(scalar.value) || (0x3131...0x318E).contains(scalar.value)
    }

    // MARK: - Public State Reset (for external text field changes)

    func resetComposer() {
        // Reset composer state when text field changes externally
        // (e.g., when user sends a message and the app clears the field)
        stopBackspaceRepeat()
        lastComposingText = ""
        composer.reset()
    }

    /// Resets gesture tracking state only. Intentionally does NOT reset composer
    /// or lastComposingText to preserve in-progress Hangul composition.
    func resetGestureState() {
        stopBackspaceRepeat()
        didHandleLongPressNumberInCurrentGesture = false
        didHandleShiftLongPressInCurrentGesture = false
        dismissPopup()
        activeKey = nil
        activeKeyContent = nil
        activeKeyMode = nil
        gestureStartPoint = nil
        gestureDirections = []
        previewVowel = nil
        gestureAnalyzer.reset()
        // Reload abbreviation store in case user changed settings
        reloadAbbreviationEngine()
    }

    // MARK: - Private Helpers

    /// Map a drag direction on a vowel primitive key to a Jungseong.
    /// Diagonal directions are normalised to the nearest cardinal before lookup.
    /// First stroke produces the base vowel (PR G6); subsequent strokes fold
    /// into compound vowels (PR G14 — ㅘ ㅙ ㅚ ㅝ ㅞ ㅟ ㅔ ㅐ ㅖ ㅒ).
    /// Returns nil if the primitive has no mapping (e.g. .dot).
    /// 긋기 테스트 캔버스 미리보기용 vowel — 키 타입에 맞게 계산.
    /// vowelPrimitive(ㅣ/ㅡ) 키는 실제 입력과 같은 resolveVowelFromPrimitiveDrag,
    /// 자음 키는 8방향 VowelResolver. 통일 안 하면 캔버스가 ㅡ키 ← 를 ㅛ 가 아닌
    /// ㅓ(자음 매핑)로 잘못 표시한다(실제 입력은 ㅛ 인데 미리보기만 ㅓ).
    private func resolvedPreviewVowel(row: Int, column: Int, directions: [GestureDirection],
                                      firstStrokeCardinal: GestureDirection? = nil) -> Jungseong? {
        if let content = KeyboardMetrics.keyContent(at: row, column: column, mode: keyboardMode, layout: KeyboardSettings.shared.layoutCustomization, symbolPage: symbolPage),
           case .vowelPrimitive(let primitive) = content {
            return resolveVowelFromPrimitiveDrag(primitive: primitive, directions: directions)
        }
        return resolveConsonantDiagonalVowel(directions)
            ?? vowelResolver.resolve(directions: directions,
                                     firstStrokeCardinal: firstStrokeCardinal).vowel
    }

    func resolveVowelFromPrimitiveDrag(primitive: VowelPrimitiveType, directions: [GestureDirection]) -> Jungseong? {
        guard let first = directions.first else { return nil }

        // First stroke: base vowel
        let cardinal1 = normalizedCardinal(first)
        guard var current = baseVowelFor(primitive: primitive, direction: cardinal1) else {
            return nil
        }

        // Additional strokes: fold into compound vowels.
        // applySecondaryStroke == nil → keep prior vowel (ignore noise).
        let path = KeyboardSettings.shared.gestureSettings.compoundVowelPath
        for direction in directions.dropFirst() {
            let cardinal = normalizedCardinal(direction)
            if let combined = applySecondaryStroke(current, primitive: primitive, direction: cardinal, path: path) {
                current = combined
            }
        }
        return current
    }

    /// 자음 키에서 첫 획이 대각선이면 ㅣ/ㅡ 진입으로 보고, 후속 방향을 전용
    /// ㅣ/ㅡ 키와 동일한 천지인 파생 규칙으로 해석한다(↗↖=ㅣ, ↙↘=ㅡ).
    /// ㅡ 진입 후 ㅣ방향(↗/↖) 후속은 ㅢ. 첫 획이 카디널이거나 후속 없는 단독
    /// 대각선이면 nil → 호출부가 기존 `VowelResolver`(ㅣ/ㅡ 단독)로 폴백한다.
    func resolveConsonantDiagonalVowel(_ directions: [GestureDirection]) -> Jungseong? {
        // 순정 모아키(기본값)에서는 이 경로 자체가 없다. 대각선은 최종 결과
        // (↖↗=ㅣ, ↙↘=ㅡ)이며, 복합모음은 카디널 조합(ㅘ=↑→ 등)으로만 만든다.
        // nil 을 돌려주면 호출부 3곳이 모두 `VowelResolver` 트라이로 폴백하는데,
        // 그 패턴 테이블(`VowelPattern.patternTrie`, 공통 + 직각)이 이미 순정 스펙과 동일하다.
        // 단독 대각선은 어차피 아래 `rest.isEmpty` 가드로 폴백하므로, 이 게이트는
        // 클래식/확장형 레이아웃의 ㅣ/ㅡ 입력에 영향을 주지 않는다.
        guard KeyboardSettings.shared.consonantDiagonalDerivationEnabled else { return nil }
        guard let first = directions.first, first.isDiagonal else { return nil }
        let primitive: VowelPrimitiveType = (first == .upRight || first == .upLeft) ? .bar : .dash
        let rest = Array(directions.dropFirst())
        guard !rest.isEmpty else { return nil }   // 단독 대각선(ㅣ/ㅡ)은 기존 경로에 맡김
        // ㅡ + ㅣ방향(대각선 후속) = ㅢ (전용키 로직엔 없어 여기서 보강)
        if primitive == .dash, rest.contains(where: { $0 == .upLeft || $0 == .upRight }) {
            return .ㅢ
        }
        return resolveVowelFromPrimitiveDrag(primitive: primitive, directions: rest)
    }

    private func normalizedCardinal(_ direction: GestureDirection) -> GestureDirection {
        switch direction {
        case .upLeft, .upRight:     return .up
        case .downLeft, .downRight: return .down
        default:                    return direction
        }
    }

    private func baseVowelFor(primitive: VowelPrimitiveType, direction: GestureDirection) -> Jungseong? {
        switch primitive {
        case .bar:   // ㅣ key: ←ㅓ →ㅏ ↑ㅕ ↓ㅑ
            switch direction {
            case .left:  return .ㅓ
            case .right: return .ㅏ
            case .up:    return .ㅕ
            case .down:  return .ㅑ
            default:     return nil
            }
        case .dash:  // ㅡ key: ↑ㅗ ↓ㅜ ←ㅛ →ㅠ
            switch direction {
            case .up:    return .ㅗ
            case .down:  return .ㅜ
            case .left:  return .ㅛ
            case .right: return .ㅠ
            default:     return nil
            }
        case .dot:   // ㆍ key: no drag mapping
            return nil
        }
    }

    /// Fold an additional stroke into the running vowel.
    /// Returns nil if the stroke doesn't produce a known compound — caller
    /// then keeps the previous vowel intact.
    private func applySecondaryStroke(_ current: Jungseong, primitive: VowelPrimitiveType, direction: GestureDirection,
                                      path: CompoundVowelPath) -> Jungseong? {
        switch primitive {
        case .dash:
            // 세로 왕복 전용(이슈 #29): ㅡ 키에서도 직각 ↑→=ㅘ / ↓←=ㅝ 를 끈다.
            // ㅡ 키는 원래 ↑↓→ 가 ㅚ 에서 멈추므로(ㅚ+→ 간선 없음), 이 모드에서만
            // ㅚ+→=ㅘ / ㅟ+←=ㅝ 체인을 열어 ㅘ·ㅝ 에 도달할 길을 남긴다. 기본
            // 모드의 표는 그대로 — 기존 사용자의 ㅡ 키 동작이 달라지면 안 된다.
            if path == .verticalOnly {
                switch (current, direction) {
                case (.ㅗ, .right): return nil
                case (.ㅜ, .left):  return nil
                case (.ㅚ, .right): return .ㅘ
                case (.ㅟ, .left):  return .ㅝ
                default: break
                }
            }
            switch (current, direction) {
            // ㅗ → ㅘ (→) / ㅚ (←,↓ 역방향)
            case (.ㅗ, .right): return .ㅘ
            case (.ㅗ, .left):  return .ㅚ
            case (.ㅗ, .down):  return .ㅚ
            // ㅘ → ㅙ (어느 방향이든 추가 stroke로 ㅣ 합성)
            case (.ㅘ, .left):  return .ㅙ
            case (.ㅘ, .right): return .ㅙ
            case (.ㅘ, .up):    return .ㅙ
            case (.ㅘ, .down):  return .ㅙ
            // ㅜ → ㅝ (←) / ㅟ (→,↑ 역방향)
            case (.ㅜ, .left):  return .ㅝ
            case (.ㅜ, .right): return .ㅟ
            case (.ㅜ, .up):    return .ㅟ
            // ㅝ → ㅞ (어느 방향이든 추가 stroke로 ㅣ 합성)
            case (.ㅝ, .left):  return .ㅞ
            case (.ㅝ, .right): return .ㅞ
            case (.ㅝ, .up):    return .ㅞ
            case (.ㅝ, .down):  return .ㅞ
            // 천지인 멀티스트로크: ㅗ→ㅚ→ㅛ (↑↓↑), ㅜ→ㅟ→ㅠ (↓↑↓)
            case (.ㅚ, .up):    return .ㅛ
            case (.ㅟ, .down):  return .ㅠ
            default: return nil
            }
        case .bar:
            switch (current, direction) {
            // ㅓ → ㅔ (→ 또는 수직 perpendicular stroke로 ㅣ 추가)
            case (.ㅓ, .right): return .ㅔ
            case (.ㅓ, .up):    return .ㅔ
            case (.ㅓ, .down):  return .ㅔ
            // ㅏ → ㅐ (← 또는 수직 perpendicular stroke로 ㅣ 추가)
            case (.ㅏ, .left):  return .ㅐ
            case (.ㅏ, .up):    return .ㅐ
            case (.ㅏ, .down):  return .ㅐ
            // ㅕ → ㅖ (수평 ←/→ 또는 ↓ 역방향)
            case (.ㅕ, .right): return .ㅖ
            case (.ㅕ, .left):  return .ㅖ
            case (.ㅕ, .down):  return .ㅖ
            // ㅑ → ㅒ (수평 ←/→ 또는 ↑ 역방향)
            case (.ㅑ, .right): return .ㅒ
            case (.ㅑ, .left):  return .ㅒ
            case (.ㅑ, .up):    return .ㅒ
            // 천지인 멀티스트로크: ㅓ→ㅔ→ㅕ (←→←), ㅏ→ㅐ→ㅑ (→←→)
            case (.ㅔ, .left):  return .ㅕ
            case (.ㅐ, .right): return .ㅑ
            default: return nil
            }
        case .dot:
            return nil
        }
    }

    private func handleComposerAction(_ action: HangulComposer.ComposerAction) {
        switch action {
        case .none:
            break
        case .update:
            updateComposingText()
        case .commit, .commitAndUpdate, .commitAndCommit:
            var committed = composer.flushCommittedText()
            // 화면을 지우기 전에 판정해야 앞 글자를 읽을 수 있다.
            let typoFix = doubleFinalTypoFix(for: committed)

            // 1. First, delete the composing text currently on screen
            for _ in lastComposingText {
                delegate?.deleteBackward()
            }
            lastComposingText = ""

            if let typoFix {
                delegate?.deleteBackward()
                abbreviationEngine.dropLastFromBuffer()
                committed = typoFix
            }

            // 2. Insert the committed text
            if !committed.isEmpty {
                delegate?.insertText(committed)
                abbreviationEngine.processComposedText(committed)
            }

            // 3. Update with the new composing character (if any)
            updateComposingText()
        case .delete:
            // If there's composing text, delete it; otherwise pass through to delegate
            if !lastComposingText.isEmpty {
                // Clear the composing text from screen
                for _ in lastComposingText {
                    delegate?.deleteBackward()
                }
                lastComposingText = ""
            } else {
                delegate?.deleteBackward()
            }
            updateComposingText()
        }
    }

    private func updateComposingText() {
        // composingDisplay returns the full multi-character string for
        // dotPending states (e.g. "ㅇㆍㆍ"). Single-character states still
        // return one Character's worth of text.
        let composing = composer.composingDisplay
        let previous = lastComposingText
        lastComposingText = composing
        delegate?.updateComposingText(from: previous, to: composing)
    }

    /// 조합 글자 `second` 가 확정될 때 그 앞 글자와 합쳐 겹받침 오타면 대신할 글자. 호스트 문맥이 없으면 nil.
    private func doubleFinalTypoFix(for second: String) -> String? {
        guard KeyboardSettings.shared.doubleFinalTypoFixEnabled, !lastComposingText.isEmpty,
              delegate?.hostHasSelection() != true,   // 선택이 있으면 첫 삭제가 선택을 지운다
              let before = delegate?.textBeforeCursor(), before.hasSuffix(lastComposingText),
              let first = before.dropLast(lastComposingText.count).last else { return nil }
        return HangulConstants.doubleFinalTypos[String(first) + second]
    }

    /// - Parameter fixingTypo: 사용자가 글자를 끝낸 입력에서만 `true`. 커서 이동·후보 선택은
    ///   화면을 고치지 않아야 하거나 지울 글자 수를 먼저 세어 두므로 `false`.
    private func commitCurrent(fixingTypo: Bool = false) {
        if fixingTypo, let typoFix = doubleFinalTypoFix(for: lastComposingText) {
            for _ in 0...lastComposingText.count { delegate?.deleteBackward() }
            delegate?.insertText(typoFix)
            abbreviationEngine.dropLastFromBuffer()
            lastComposingText = typoFix
        }
        // The composing character is already on screen, so just reset state
        // without inserting it again.
        // Feed the current composing text to abbreviation engine before resetting.
        if !lastComposingText.isEmpty {
            abbreviationEngine.processComposedText(lastComposingText)
        }
        lastComposingText = ""
        composer.reset()
    }

    private func commitAndInsert(_ text: String) {
        commitCurrent()
        delegate?.insertText(text)
    }

    /// 키를 **누르는 순간** 울리는 피드백 (이슈 #23).
    ///
    /// 모아+ 는 긋기 키보드라 손가락이 붙어 있는 시간이 길다. 입력이 확정되는 시점
    /// (= 손을 뗄 때)에 울리면 획을 긋는 내내 아무 반응이 없다가 마지막에 한 번
    /// 울려서 "반응이 늦다" 로 느껴진다. iOS 기본 키보드와 마찬가지로 누르는 순간
    /// 울리고, 획이 끝날 때는 다시 울리지 않는다 (키 하나에 진동 하나).
    ///
    /// 백스페이스는 예외적으로 `deleteBackward()` 안에 남겨 뒀다 — 누른 즉시 한 번
    /// 지우고 자동 반복으로 이어지는 구조라, 반복 틱마다 울려야 하기 때문이다.
    func keyPressFeedback(_ key: ClickKey = .key) {
        // 키를 누르는 순간 기다리던 저절로 띄기를 멈춘다 (누른 채 긋거나 끄는 동안 띄지 않게).
        cancelAutoSpace(.keyPress)
        if previewMode { return }
        delegate?.triggerKeyFeedback(key)
    }

    /// 레이어 전환 키(한/영 · 123/한글 · 심볼 페이지 #+=/123)를 **누르는 순간**의 피드백 (이슈 #41).
    /// 이 키들은 탭 햅틱 **대신** 레이어 전환 햅틱을 낸다(설정 "레이어 전환" — 꺼져 있으면 진동
    /// 없음). 기능행 키가 환경 값 `layerSwitchPressFeedback` 으로 부른다 — `keyPressFeedback()` 과
    /// 같은 자리(누름 시점, 키 하나에 한 번)이고, 입력 메서드(`toggleLetterMode` 등)는 울리지 않는다.
    func layerSwitchPressFeedback() {
        cancelAutoSpace(.keyPress)
        if previewMode { return }
        delegate?.triggerLayerSwitchFeedback()
    }

    private func startBackspaceRepeat() {
        backspaceDeleteCount = 0
        backspaceInitialDelayTimer?.invalidate()
        backspaceInitialDelayTimer = makeTimer(interval: backspaceRepeatInitialDelay, repeats: false) { [weak self] _ in
            guard let self, self.isBackspacePressing else { return }

            // Phase 1: character-by-character delete
            let repeatInterval = KeyboardSettings.shared.backspaceRepeatInterval
            self.backspaceRepeatTimer?.invalidate()
            self.backspaceRepeatTimer = self.makeTimer(interval: repeatInterval, repeats: true) { [weak self] _ in
                guard let self, self.isBackspacePressing else { return }
                self.backspaceDeleteCount += 1
                self.deleteBackward()
            }

            // Phase 2: switch to word-level delete (if enabled)
            if KeyboardSettings.shared.wordDeleteEnabled {
                let accelDelay = KeyboardSettings.shared.wordDeleteDelay
                self.backspaceAccelTimer?.invalidate()
                self.backspaceAccelTimer = self.makeTimer(interval: accelDelay, repeats: false) { [weak self] _ in
                    guard let self, self.isBackspacePressing else { return }
                    self.backspaceRepeatTimer?.invalidate()
                    self.backspaceRepeatTimer = self.makeTimer(interval: KeyboardMetrics.wordDeleteRepeatInterval, repeats: true) { [weak self] _ in
                        guard let self, self.isBackspacePressing else { return }
                        self.deleteWord()
                    }
                }
            }
        }
    }

    /// Delete one word (characters until previous space or line break)
    func deleteWord() {
        let before = delegate?.textBeforeCursor() ?? ""
        noteHabitDeletion()
        // 문장 · 문단 맨 앞에서는 앱이 앞 글을 비워 준다 — 글의 처음이 아니다. 한 글자(줄바꿈 등)를 지우면
        // 그 앞 글이 다시 온다. 여기서 그냥 돌아가면 꾹 눌러 지우기가 문단마다 멈춘다 (제보 2027-01-01).
        if before.isEmpty {
            delegate?.deleteBackward()
            return
        }

        // Find the last word boundary (space, newline, or punctuation)
        let trimmed = before.hasSuffix(" ") ? String(before.dropLast()) : before
        if let lastSpace = trimmed.lastIndex(where: { $0 == " " || $0 == "\n" }) {
            let charsToDelete = trimmed.distance(from: lastSpace, to: trimmed.endIndex)
            let total = before.count - (before.count - charsToDelete - (before.hasSuffix(" ") ? 1 : 0))
            for _ in 0..<max(total, 1) { delegate?.deleteBackward() }
        } else {
            // No space found — delete entire remaining text
            for _ in 0..<before.count { delegate?.deleteBackward() }
        }
    }

    private func stopBackspaceRepeat() {
        isBackspacePressing = false
        backspaceDeleteCount = 0
        backspaceInitialDelayTimer?.invalidate()
        backspaceInitialDelayTimer = nil
        backspaceRepeatTimer?.invalidate()
        backspaceRepeatTimer = nil
        backspaceAccelTimer?.invalidate()
        backspaceAccelTimer = nil
    }

    private func makeTimer(interval: TimeInterval, repeats: Bool, handler: @escaping (Timer) -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats, block: handler)
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

protocol KeyboardViewModelDelegate: AnyObject {
    func insertText(_ text: String)
    func deleteBackward()
    func updateComposingText(from previous: String, to current: String)
    func switchToNextKeyboard()
    /// 키보드 내림 키 (이슈 #51). `dismissKeyboard()` 와 이름을 달리 둔다 — 같으면 컨트롤러가 물려받은
    /// `UIInputViewController.dismissKeyboard()` 와 확장 기본값 중 무엇이 불릴지 읽는 사람이 헷갈린다.
    func hideKeyboard()
    /// 키를 누른 순간의 탭 피드백(탭 햅틱 + 클릭 사운드).
    func triggerHapticFeedback()
    func triggerKeyFeedback(_ key: ClickKey)
    /// 레이어 전환 키를 누른 순간 — 탭 햅틱 대신 레이어 전환 햅틱 + 클릭 사운드 (이슈 #41).
    /// 프로토콜 요구사항으로 둬야 컨트롤러 구현이 동적으로 불린다(확장 기본값만 있으면 정적 디스패치로
    /// 기본값이 불린다). 기본값은 아무것도 하지 않는다 — 테스트 스텁·호스트 앱 미리보기용.
    func triggerLayerSwitchFeedback()
    /// 롱키 팝업이 실제로 열린 순간 (이슈 #41). 기본값은 아무것도 하지 않는다.
    func triggerLongPressFeedback()
    func moveCursor(by offset: Int)
    /// Text immediately before the caret, used for context-aware input
    /// automation (double-space → period). Returns nil when the host
    /// context is unavailable.
    func textBeforeCursor() -> String?
    /// Text immediately after the caret. Used together with
    /// `textBeforeCursor()` to tell "caret at field start" (before nil,
    /// after non-nil) apart from "host reports no context at all"
    /// (both nil) in `freezeComposerIfCaretMoved`.
    func textAfterCursor() -> String?
    /// Whether this host field is one where capitalizing is plainly wrong
    /// (email, URL, numeric). Judged from the **keyboard type**, not from
    /// `autocapitalizationType` — 실기기 실측 2026-09-02: 평범한 빈 입력창에서도
    /// 프록시가 `.none` 을 돌려줘(진단 `allows=false`) 자동 대문자가 영영 안 켜졌다.
    /// 키보드 타입은 서드파티 키보드가 숫자 패드를 띄우는 근거라 신뢰할 수 있다.
    /// Defaults to true when the host says nothing.
    func hostAllowsAutoCapitalization() -> Bool
    /// 진단 기록용 원시 트레이트 값. 판정에는 쓰지 않는다.
    func hostInputTraitsDebugInfo() -> String

    /// Whether the host document contains any text at all. Distinguishes an
    /// empty field (no context because there is nothing) from a secure field
    /// (text exists, context withheld).
    func hostHasText() -> Bool

    /// 이 입력란에서 입력한 단어를 학습해도 되는지. 이메일·URL·숫자·비밀번호·인증번호처럼
    /// 개인 정보이거나 단어가 아닌 입력란에서는 `false`. 추천 표시는 막지 않는다.
    func hostAllowsLearning() -> Bool

    /// 호스트 입력란에 선택 영역이 있는가. 단어 추천은 이때 동작하지 않는다 — 첫 `deleteBackward` 가 선택을
    /// 지워 버려 글자 수 계산이 어긋난다. 프로토콜 본문에 둬야 컨트롤러 구현이 동적으로 불린다.
    func hostHasSelection() -> Bool

    /// 접힌 줄을 어림할 화면 폭. 0 = 모름(줄바꿈으로만 줄을 나눔).
    func hostScreenWidth() -> CGFloat
}

extension KeyboardViewModelDelegate {
    func hostAllowsLearning() -> Bool { true }
    func triggerKeyFeedback(_ key: ClickKey) { triggerHapticFeedback() }
    func hostHasSelection() -> Bool { false }
    func hostScreenWidth() -> CGFloat { 0 }
    func hideKeyboard() {}
    func triggerLayerSwitchFeedback() {}
    func triggerLongPressFeedback() {}
    func textBeforeCursor() -> String? { nil }
    func textAfterCursor() -> String? { nil }
    func hostAllowsAutoCapitalization() -> Bool { true }
    func hostHasText() -> Bool { true }
    func hostInputTraitsDebugInfo() -> String { "-" }
}

// MARK: - AbbreviationEngineDelegate

extension KeyboardViewModel: AbbreviationEngineDelegate {
    @discardableResult
    func abbreviationEngine(_ engine: AbbreviationEngine, shouldReplace trigger: String, with replacement: String, delimiter: Character) -> Bool {
        // Suggestion-mode candidates are confirmed *after* the user typed
        // the delimiter, which by then was already inserted into the proxy
        // (`inputSpace`/`inputReturn` only suppresses insertion when the
        // engine immediately replaces — `.onDelimiter` mode). Strip that
        // trailing delimiter first so the deletion arithmetic matches both
        // confirmation paths. `.onDelimiter` confirmations skipped the
        // insertText, so this branch is a no-op there.
        // NOTE: read the host context through `delegate?.textBeforeCursor()`, not
        // `delegate as? KeyboardViewController`. On device the two are identical
        // (KeyboardViewController.textBeforeCursor() returns
        // documentContextBeforeInput verbatim), but the cast made this guard —
        // and the second-pass guard below — dead code in every unit test, so the
        // deletion arithmetic shipped unexercised.
        //
        // Before deleting anything, make sure the screen actually ends with the
        // trigger. The engine's buffer and the host text can drift apart —
        // `processBackspace()` shrinks the buffer by one while the composer may
        // eat a composing glyph instead, so the buffer can end up a *subsequence*
        // of what is on screen. Deleting `trigger.count` characters blind in that
        // state eats user text. When the host gives us no context at all (secure
        // fields, test stubs) we have no evidence either way and proceed as before.
        let hostContext = delegate?.textBeforeCursor()
        if let before = hostContext,
           !before.hasSuffix(trigger),
           !before.hasSuffix(trigger + String(delimiter)) {
            // Screen and buffer disagree — skip the replacement rather than
            // corrupt the user's text. The delimiter the user typed stays put.
            return false
        }
        if let before = hostContext,
           before.hasSuffix(trigger + String(delimiter)) {
            delegate?.deleteBackward()
        }
        // Delete trigger text from screen.
        // Each character was individually committed by the Hangul composer,
        // so we delete one-by-one. However, the last character may have been
        // left as composing text (not re-inserted via insertText), so we
        // delete trigger.count times plus account for any residual composing state.
        // To be safe, delete enough times and verify via documentContextBeforeInput.
        var remaining = trigger.count
        while remaining > 0 {
            delegate?.deleteBackward()
            remaining -= 1
        }
        // Composer state can leave the last character of the trigger uncommitted
        // when the engine fires; in that case the first `trigger.count` deletes
        // remove `trigger.count - 1` real characters and one composing char that
        // was already going to be replaced. If the *entire* trigger is still
        // visible after the first pass, do a second `trigger.count` pass — but
        // never more than that, and never on a partial suffix. Deleting partial
        // suffixes risked eating user-typed characters that happened to share a
        // prefix with the trigger.
        if let before = delegate?.textBeforeCursor(),
           before.hasSuffix(trigger) {
            for _ in 0..<trigger.count {
                delegate?.deleteBackward()
            }
        }
        // Insert the replacement, and the confirming delimiter unless the user
        // asked us to swallow it (space only — see shouldKeepConfirmDelimiter).
        let keepsDelimiter = shouldKeepConfirmDelimiter(delimiter)
        lastExpansionKeptDelimiter = keepsDelimiter
        delegate?.insertText(keepsDelimiter ? replacement + String(delimiter) : replacement)
        HapticManager.shared.playAbbreviationConfirm()
        return true
    }

    /// 확정 구분자를 결과 뒤에 남길지.
    ///
    /// 설정 대상은 **스페이스뿐**이다. 기호(`.` `,` `!` …)는 사용자가 의도해서 찍은
    /// 문장부호이고 엔터는 줄바꿈/전송이라, 빼면 입력을 삼키는 것이 된다.
    private func shouldKeepConfirmDelimiter(_ delimiter: Character) -> Bool {
        guard delimiter == " " else { return true }
        return KeyboardSettings.shared.abbreviationKeepConfirmSpaceEnabled
    }

    func abbreviationEngine(_ engine: AbbreviationEngine, showCandidateFor expansion: ShortcutExpansion) {
        abbreviationCandidate = expansion
        abbreviationCandidates = [expansion]
        isAbbreviationCandidateVisible = true
    }

    func abbreviationEngine(_ engine: AbbreviationEngine, showCandidatesFor expansions: [ShortcutExpansion]) {
        // 빈 후보로 바를 띄우지 않는다 — 뷰와 컨트롤러(높이 보정)가 이 플래그 하나만
        // 보므로, 내용 없는 바가 떠서 높이만 늘어나는 상태가 생기면 안 된다.
        guard !expansions.isEmpty else { return }
        abbreviationCandidates = expansions
        abbreviationCandidate = expansions.first
        isAbbreviationCandidateVisible = true
    }

    func abbreviationEngineDidDismissCandidate(_ engine: AbbreviationEngine) {
        isAbbreviationCandidateVisible = false
        abbreviationCandidate = nil
        abbreviationCandidates = []
    }

    func abbreviationEngine(_ engine: AbbreviationEngine, shouldRestore original: String, removing replacement: String, delimiter: Character) {
        // The expansion inserted `replacement + delimiter` on screen. Restore
        // must remove the delimiter too — deleting only `replacement` leaves
        // the delimiter behind and appends the trigger after it ("♥ㅎㅌ" bug).
        // Unless the confirming space was swallowed, in which case the footprint
        // is the replacement alone — deleting one more would eat a real character.
        let footprint = replacement.count
            + (lastExpansionKeptDelimiter ? String(delimiter).count : 0)
        for _ in 0..<footprint {
            delegate?.deleteBackward()
        }
        // Re-insert the original trigger
        delegate?.insertText(original)
    }
}
