import Foundation

/// 오타 세기 — 지운 글과 다시 친 글을 맞대어 어떤 오타가 많은지 갈래별로 센다. 개발자 리포트 「오타」 줄
/// (새모아 2026-12-24, 사용자 「구현해」).
///
/// 맞대기는 `GestureHabitTracker` 가 한다(버릇 맞추기와 같은 짝짓기, 끝날 때 `onEpisodeEnded`). 버릇 맞추기를 꺼도 돈다.
/// 지우지 않고 그냥 둔 오타는 못 센다. **친 글자 · 단어는 담지 않는다 — 숫자와 모음 짝(낱자모)만.**
/// 쓰기는 `AutoSpaceDiagnostics` 와 같다: 익스텐션만 세고(앱 미리보기 · 테스트가 App Group 값을 덮지 않게), 2초 간격.
/// 다만 일주일치를 모으려고 숫자 묶음을 App Group 에 함께 두고, 키보드를 새로 띄우면 읽어서 이어 센다.
enum TypoDiagnostics {
    /// 한 번의 맞대기가 어느 갈래인가.
    enum Kind: Equatable {
        /// 같은 초성 · 받침, 모음만 다름 — 둘 다 단모음(ㅏㅓㅗㅜㅡㅣ).
        case vowelShort(from: Jungseong, to: Jungseong)
        /// 같은 초성 · 받침, 모음만 다름 — 어느 한쪽이 그 밖의 모음.
        case vowelCompound(from: Jungseong, to: Jungseong)
        /// 낱자음 ↔ 받침 없는 글자 (탭 ↔ 긋기).
        case vowelTap
        /// 같은 모음 · 받침, 첫 자음만 다름 — 자판에서 붙은 키(대각선 포함) / 먼 키.
        case consonantNear
        case consonantFar
        /// 같은 초성 · 모음, 받침만 다름 — 지운 글에 받침이 없었다(빠뜨림) / 지운 글에만 있었다(더해짐) / 다른 받침.
        case batchimMissing
        case batchimAdded
        case batchimOther
        /// 다른 글자가 둘 이상.
        case multiChar
        /// 한 글자 안에서 둘 넘게 다름(또는 낱자음 ↔ 다른 자음 글자).
        case multiPart
        /// 한글 낱자 · 글자가 아닌 것이 다름(띄어쓰기 · 기호 등).
        case nonHangul
    }

    struct Counts: Equatable, Codable {
        /// 첫 기록 때.
        var since: Date?
        /// 자음 키 긋기 · 탭 수(짝짓기가 받은 수).
        var gestures = 0
        var vowelShort = 0
        var vowelCompound = 0
        var vowelTap = 0
        /// "ㅣ→ㅘ" 꼴 — 지운 모음 → 다시 친 모음. 낱자모만.
        var vowelPairs: [String: Int] = [:]
        var consonantNear = 0
        var consonantFar = 0
        var batchimMissing = 0
        var batchimAdded = 0
        var batchimOther = 0
        var multiChar = 0
        var multiPart = 0
        var nonHangul = 0
        /// 다시 치는 도중 앞 글이 바뀌어 맞대지 못함.
        var abandoned = 0
        /// `GestureHabitTracker.maxDeletedCharacters` 를 넘게 지움.
        var tooManyDeleted = 0

        var vowel: Int { vowelShort + vowelCompound + vowelTap }
        var consonant: Int { consonantNear + consonantFar }
        var batchim: Int { batchimMissing + batchimAdded + batchimOther }
        var other: Int { multiChar + multiPart + nonHangul + abandoned + tooManyDeleted }

        init() {}

        private enum CodingKeys: String, CodingKey {
            case since, gestures, vowelShort, vowelCompound, vowelTap, vowelPairs, consonantNear, consonantFar
            case batchimMissing, batchimAdded, batchimOther, multiChar, multiPart, nonHangul, abandoned, tooManyDeleted
        }

        /// 키가 빠져도 통째로 버리지 않는다 — 뒤 판이 칸을 더해도 이어 센다.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            since = try c.decodeIfPresent(Date.self, forKey: .since)
            gestures = try c.decodeIfPresent(Int.self, forKey: .gestures) ?? 0
            vowelShort = try c.decodeIfPresent(Int.self, forKey: .vowelShort) ?? 0
            vowelCompound = try c.decodeIfPresent(Int.self, forKey: .vowelCompound) ?? 0
            vowelTap = try c.decodeIfPresent(Int.self, forKey: .vowelTap) ?? 0
            vowelPairs = try c.decodeIfPresent([String: Int].self, forKey: .vowelPairs) ?? [:]
            consonantNear = try c.decodeIfPresent(Int.self, forKey: .consonantNear) ?? 0
            consonantFar = try c.decodeIfPresent(Int.self, forKey: .consonantFar) ?? 0
            batchimMissing = try c.decodeIfPresent(Int.self, forKey: .batchimMissing) ?? 0
            batchimAdded = try c.decodeIfPresent(Int.self, forKey: .batchimAdded) ?? 0
            batchimOther = try c.decodeIfPresent(Int.self, forKey: .batchimOther) ?? 0
            multiChar = try c.decodeIfPresent(Int.self, forKey: .multiChar) ?? 0
            multiPart = try c.decodeIfPresent(Int.self, forKey: .multiPart) ?? 0
            nonHangul = try c.decodeIfPresent(Int.self, forKey: .nonHangul) ?? 0
            abandoned = try c.decodeIfPresent(Int.self, forKey: .abandoned) ?? 0
            tooManyDeleted = try c.decodeIfPresent(Int.self, forKey: .tooManyDeleted) ?? 0
        }
    }

    private(set) static var counts = Counts()
    /// 익스텐션만 센다(`EarlyTouchDiagnostics.startRecording`) — 앱 미리보기가 App Group 값을 덮지 않게.
    static var isRecording: () -> Bool = { EarlyTouchDiagnostics.isRecording }
    static var write: (String, Data?) -> Void = defaultWrite
    static let defaultWrite: (String, Data?) -> Void = { KeyboardSettings.shared.recordTypoDiagnostic($0, state: $1) }
    /// 이어 세기 — 저장된 숫자 묶음.
    static var load: () -> Data? = defaultLoad
    static let defaultLoad: () -> Data? = { KeyboardSettings.shared.typoDiagnosticState }
    static var now: () -> Date = Date.init
    static let writeInterval: TimeInterval = 2
    private static var loaded = false
    private static var lastWrite: Date?
    private static var dirty = false

    // MARK: 세기

    /// 자음 키 긋기 · 탭 하나 (`KeyboardViewModel.noteHabitSample`).
    static func gestureNoted() {
        guard begin() else { return }
        counts.gestures += 1
        finish(force: false)
    }

    /// 짝짓기가 끝났다 (`GestureHabitTracker.onEpisodeEnded`).
    static func episodeEnded(_ end: GestureHabitTracker.EpisodeEnd) {
        guard isRecording() else { return }
        switch end {
        case .tooManyDeleted:
            guard begin() else { return }
            counts.tooManyDeleted += 1
        case .abandoned:
            guard begin() else { return }
            counts.abandoned += 1
        case let .compared(deleted, retyped):
            guard let kind = classify(deleted: deleted, retyped: retyped), begin() else { return }
            add(kind)
        }
        finish(force: true)
    }

    private static func add(_ kind: Kind) {
        switch kind {
        case let .vowelShort(from, to):
            counts.vowelShort += 1
            counts.vowelPairs[pairKey(from, to), default: 0] += 1
        case let .vowelCompound(from, to):
            counts.vowelCompound += 1
            counts.vowelPairs[pairKey(from, to), default: 0] += 1
        case .vowelTap: counts.vowelTap += 1
        case .consonantNear: counts.consonantNear += 1
        case .consonantFar: counts.consonantFar += 1
        case .batchimMissing: counts.batchimMissing += 1
        case .batchimAdded: counts.batchimAdded += 1
        case .batchimOther: counts.batchimOther += 1
        case .multiChar: counts.multiChar += 1
        case .multiPart: counts.multiPart += 1
        case .nonHangul: counts.nonHangul += 1
        }
    }

    static func pairKey(_ from: Jungseong, _ to: Jungseong) -> String {
        "\(from.compatibilityCharacter)→\(to.compatibilityCharacter)"
    }

    // MARK: 갈래 나누기

    /// 지운 글과 다시 친 글(같은 길이 앞부분)을 맞댄다. 같으면 nil — 세지 않는다.
    static func classify(deleted: [Character], retyped: [Character]) -> Kind? {
        let length = max(deleted.count, retyped.count)
        var differing: [Int] = []
        for i in 0..<length {
            let d: Character? = i < deleted.count ? deleted[i] : nil
            let r: Character? = i < retyped.count ? retyped[i] : nil
            if d != r { differing.append(i) }
        }
        guard let index = differing.first else { return nil }
        guard differing.count == 1, index < deleted.count, index < retyped.count else { return .multiChar }
        return classify(deleted[index], retyped[index])
    }

    /// 한 글자만 다를 때.
    static func classify(_ d: Character, _ r: Character) -> Kind {
        switch (HangulConstants.decomposeSyllable(d), HangulConstants.decomposeSyllable(r)) {
        case let (a?, b?):
            let choDiffers = a.0 != b.0
            let jungDiffers = a.1 != b.1
            let jongDiffers = a.2 != b.2
            switch (choDiffers, jungDiffers, jongDiffers) {
            case (false, true, false): return vowelKind(a.1, b.1)
            case (true, false, false): return consonantKind(a.0, b.0)
            case (false, false, true):
                if a.2 == Jongseong.none { return .batchimMissing }
                if b.2 == Jongseong.none { return .batchimAdded }
                return .batchimOther
            default: return .multiPart
            }
        case (nil, _?), (_?, nil):
            if GestureHabitTracker.isVowelOnlyChange(from: d, to: r) { return .vowelTap }
            let bare = HangulConstants.decomposeSyllable(d) == nil ? d : r
            return choseong(compatibility: bare) != nil || jungseong(compatibility: bare) != nil ? .multiPart : .nonHangul
        default:   // 둘 다 글자가 아님
            if let a = choseong(compatibility: d), let b = choseong(compatibility: r) { return consonantKind(a, b) }
            if let a = jungseong(compatibility: d), let b = jungseong(compatibility: r) { return vowelKind(a, b) }
            return .nonHangul
        }
    }

    static let shortVowels: Set<Jungseong> = [.ㅏ, .ㅓ, .ㅗ, .ㅜ, .ㅡ, .ㅣ]

    private static func vowelKind(_ from: Jungseong, _ to: Jungseong) -> Kind {
        shortVowels.contains(from) && shortVowels.contains(to)
            ? .vowelShort(from: from, to: to) : .vowelCompound(from: from, to: to)
    }

    private static func consonantKind(_ a: Choseong, _ b: Choseong) -> Kind {
        areAdjacentKeys(a, b) ? .consonantNear : .consonantFar
    }

    private static func choseong(compatibility c: Character) -> Choseong? {
        Choseong.allCases.first { $0.compatibilityCharacter == c }
    }

    private static func jungseong(compatibility c: Character) -> Jungseong? {
        Jungseong.allCases.first { $0.compatibilityCharacter == c }
    }

    /// 한글 자판에서 자음 키 자리(줄, 칸). 자음 자리는 모든 배치 프리셋이 같다(`KeyboardMetrics.koreanLayout(_:)`).
    static let consonantKeyPositions: [Choseong: [Int]] = {
        var positions: [Choseong: [Int]] = [:]
        // 같은 이름의 함수 `koreanLayout(_:)` 와 헷갈리지 않게 타입을 적는다.
        let layout: [[KeyContent]] = KeyboardMetrics.koreanLayout
        for (row, keys) in layout.enumerated() {
            for (column, content) in keys.enumerated() {
                if case .consonant(let c) = content { positions[c] = [row, column] }
            }
        }
        return positions
    }()

    /// 가로 · 세로 · 대각선으로 붙은 자음 키 (쌍자음 줄 포함).
    static func areAdjacentKeys(_ a: Choseong, _ b: Choseong) -> Bool {
        guard a != b, let p = consonantKeyPositions[a], let q = consonantKeyPositions[b] else { return false }
        return abs(p[0] - q[0]) <= 1 && abs(p[1] - q[1]) <= 1
    }

    // MARK: 쓰기

    private static func begin() -> Bool {
        guard isRecording() else { return false }
        if !loaded {
            loaded = true
            if let data = load(), let stored = try? JSONDecoder().decode(Counts.self, from: data) {
                counts = stored
            }
        }
        if counts.since == nil { counts.since = now() }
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
        write(line(), try? JSONEncoder().encode(counts))
    }

    /// 예: `2026. 12. 24.부터 · 긋기 1234 · 100번당 3.2 / 모음 30(단모음 10 · 복합 18 · 낱자음 2 · ㅣ→ㅘ 4 ㅗ→ㅘ 3) /
    /// 자음 5(옆 4 · 먼 1) / 받침 4(빠짐 2 · 더해짐 1 · 다름 1) / 그 밖 12(…, 10자 넘게 지움 3)`.
    /// 100번당 = (모음 + 자음 + 받침) ÷ 자음 키 긋기 · 탭 × 100.
    static func line() -> String {
        let c = counts
        var head: [String] = []
        if let since = c.since { head.append("\(formatter.string(from: since))부터") }
        head.append("긋기 \(c.gestures)")
        let typos = c.vowel + c.consonant + c.batchim
        let rate = c.gestures > 0 ? String(format: "%.1f", Double(typos) / Double(c.gestures) * 100) : "-"
        head.append("100번당 \(rate)")

        let topPairs = c.vowelPairs
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(5)
            .map { "\($0.key) \($0.value)" }
            .joined(separator: " ")
        var vowelParts = ["단모음 \(c.vowelShort)", "복합 \(c.vowelCompound)", "낱자음 \(c.vowelTap)"]
        if !topPairs.isEmpty { vowelParts.append(topPairs) }

        let groups = [
            head.joined(separator: " · "),
            "모음 \(c.vowel)(" + vowelParts.joined(separator: " · ") + ")",
            "자음 \(c.consonant)(옆 \(c.consonantNear) · 먼 \(c.consonantFar))",
            "받침 \(c.batchim)(빠짐 \(c.batchimMissing) · 더해짐 \(c.batchimAdded) · 다름 \(c.batchimOther))",
            "그 밖 \(c.other)(여러 글자 \(c.multiChar) · 한 글자 여러 곳 \(c.multiPart) · 한글 아님 \(c.nonHangul)"
                + " · 다 못 침 \(c.abandoned) · \(GestureHabitTracker.maxDeletedCharacters)자 넘게 지움 \(c.tooManyDeleted))",
        ]
        return groups.joined(separator: " / ")
    }

    /// 테스트용.
    static func resetForTesting(recording: Bool) {
        isRecording = { recording }
        write = defaultWrite
        load = { nil }
        now = Date.init
        counts = Counts()
        loaded = false
        lastWrite = nil
        dirty = false
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy. MM. dd."
        return f
    }()
}
