import Foundation
import CoreText

/// 커서 앞뒤 글을 화면 줄로 나눠 「위아래 줄 이동」을 글자 수로 바꾼다 (스페이스바 위아래 끌기, 새모아 2027-01-01).
///
/// iOS 는 키보드에 줄 이동을 주지 않고, 글이 화면 어디에서 접혔는지도 알려 주지 않는다. 줄바꿈은 정확히 알지만
/// 접힌 줄은 **어림**이다 — 입력란 폭(`lineWidth`)을 짐작해 iOS 의 줄 나누기(CoreText)로 접어 본다.
/// 칸은 글자 수가 아니라 가로 자리(pt)로 맞춘다 — 띄어쓰기 · 영문은 한글보다 좁다.
enum CursorLineMap {
    struct Move: Equatable {
        /// 옮길 글자 수 (음수 = 앞).
        let offset: Int
        /// 지키려는 가로 자리. 짧은 줄을 지나도 원래 자리로 돌아오게 다음 이동에 다시 넘긴다.
        let x: CGFloat
    }

    fileprivate struct Line {
        let start: Int
        let count: Int
        /// 문단의 마지막 줄 — 아니면 줄 끝 자리는 다음 줄 맨 앞과 같은 자리라 한 칸 앞까지만.
        let endsParagraph: Bool
    }

    /// 앞뒤로 이만큼만 본다 — 문서 전체를 주는 앱에서 키보드가 느려지지 않게.
    static let contextLimit = 1500

    static func font(size: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(.system, size, "ko" as CFString)
            ?? CTFontCreateWithName("AppleSDGothicNeo-Regular" as CFString, size, nil)
    }

    /// 한글 `characters` 자가 들어가는 폭. 끝자리 반올림으로 한 자 덜 들어가지 않게 조금 넉넉히.
    static func width(forHangulCount characters: Int, font: CTFont) -> CGFloat {
        let ten = CTLineCreateWithAttributedString(attributed(String(repeating: "가", count: 10), font))
        return CGFloat(CTLineGetTypographicBounds(ten, nil, nil, nil)) / 10 * (CGFloat(characters) + 0.1)
    }

    /// `lines` 음수 = 위. 줄이 모자라면 있는 데까지, 옮길 줄이 없으면 nil.
    /// `lineWidth` 가 nil 이면 줄바꿈으로만 나눈다.
    static func move(before: String, after: String, lines: Int, goalX: CGFloat? = nil,
                     lineWidth: CGFloat?, font: CTFont) -> Move? {
        guard lines != 0 else { return nil }
        let head = Array(before.suffix(contextLimit))
        let text = head + Array(after.prefix(contextLimit))
        let caret = head.count
        let map = layout(text, width: lineWidth, font: font)
        guard let current = map.lastIndex(where: { $0.start <= caret }) else { return nil }
        let target = max(0, min(map.count - 1, current + lines))
        guard target != current else { return nil }

        let here = map[current]
        let x = goalX ?? xPosition(of: caret - here.start, in: slice(text, here), font: font)
        let line = map[target]
        return Move(offset: position(at: x, on: line, in: text, font: font) - caret, x: x)
    }

    fileprivate static func position(at x: CGFloat, on line: Line, in text: [Character], font: CTFont) -> Int {
        let limit = line.endsParagraph ? line.count : max(0, line.count - 1)
        return line.start + min(limit, index(at: x, in: slice(text, line), font: font))
    }

    // MARK: - 줄 나누기

    fileprivate static func layout(_ text: [Character], width: CGFloat?, font: CTFont) -> [Line] {
        var result: [Line] = []
        var start = 0
        while true {
            let end = text[start...].firstIndex(where: \.isNewline) ?? text.count
            appendParagraph(Array(text[start..<end]), start: start, width: width, font: font, to: &result)
            guard end < text.count else { return result }
            start = end + 1
        }
    }

    private static func appendParagraph(_ paragraph: [Character], start: Int, width: CGFloat?, font: CTFont,
                                        to result: inout [Line]) {
        guard let width, width > 0, !paragraph.isEmpty else {
            result.append(Line(start: start, count: paragraph.count, endsParagraph: true))
            return
        }
        let typesetter = CTTypesetterCreateWithAttributedString(attributed(String(paragraph), font))
        var utf16 = 0
        var index = 0
        while index < paragraph.count {
            let lineStart = index
            let breakAt = utf16 + max(1, CTTypesetterSuggestLineBreak(typesetter, utf16, Double(width)))
            while index < paragraph.count, utf16 < breakAt {
                utf16 += paragraph[index].utf16.count
                index += 1
            }
            result.append(Line(start: start + lineStart, count: index - lineStart,
                               endsParagraph: index == paragraph.count))
        }
    }

    // MARK: - 줄 안의 자리

    fileprivate static func slice(_ text: [Character], _ line: Line) -> [Character] {
        Array(text[line.start..<(line.start + line.count)])
    }

    fileprivate static func xPosition(of column: Int, in line: [Character], font: CTFont) -> CGFloat {
        let ctLine = CTLineCreateWithAttributedString(attributed(String(line), font))
        let utf16 = line.prefix(column).reduce(0) { $0 + $1.utf16.count }
        return CTLineGetOffsetForStringIndex(ctLine, utf16, nil)
    }

    fileprivate static func index(at x: CGFloat, in line: [Character], font: CTFont) -> Int {
        guard !line.isEmpty else { return 0 }
        let ctLine = CTLineCreateWithAttributedString(attributed(String(line), font))
        let utf16 = CTLineGetStringIndexForPosition(ctLine, CGPoint(x: x, y: 0))
        guard utf16 != kCFNotFound else { return 0 }
        var passed = 0
        for (i, character) in line.enumerated() {
            if passed >= utf16 { return i }
            passed += character.utf16.count
        }
        return line.count
    }

    private static func attributed(_ string: String, _ font: CTFont) -> CFAttributedString {
        NSAttributedString(string: string,
                           attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
    }
}

/// 지금 치는 문단을 처음부터 기억한다 — 앱이 앞 문장 두엇만 줘도 문단이 어디서 접히는지 정확히 셀 수 있게.
/// 키를 칠 때마다 받은 앞 글을 겹쳐 잇는다. 메모리에만 있고 문단 하나(`limit` 자)뿐이며, 이어지지 않으면 버린다.
struct ParagraphMemory {
    static let limit = 3000
    private static let anchorLength = 16
    private var text: [Character] = []

    mutating func note(before: String) {
        // 줄바꿈까지 주는 앱은 그 글로 문단 처음을 안다.
        guard !before.isEmpty, !before.contains(where: \.isNewline) else { return }
        let seen = Array(before)
        if seen.count > Self.limit { text = []; return }
        let anchor = seen.prefix(Self.anchorLength)
        if let at = lastMatch(of: anchor) ?? tailMatch(anchor) {
            if text[at...].count <= seen.count, seen.starts(with: text[at...]) {
                text += seen[text[at...].count...]
            } else if !text[at...].starts(with: seen) {
                text = text[..<at] + seen
            }
            if text.count > Self.limit { text = [] }
        } else {
            text = CursorLineMover.looksWhole(before) ? seen : []
        }
    }

    /// 커서 앞 글이 기억한 문단 안이면 문단 처음부터 커서까지. 같은 글이 되풀이되면 마지막 자리로 본다.
    func paragraph(before: String) -> [Character]? {
        guard !before.isEmpty, before.count <= text.count, let at = lastMatch(of: ArraySlice(before)) else { return nil }
        return Array(text[..<(at + before.count)])
    }

    /// 기억한 글의 꼬리가 받은 글의 머리와 겹치는 자리 — 둘 중 하나가 아직 짧을 때.
    private func tailMatch(_ anchor: ArraySlice<Character>) -> Int? {
        guard !anchor.isEmpty else { return nil }
        for length in (1...anchor.count).reversed() where length <= text.count {
            let at = text.count - length
            if length < 3, at > 0 { return nil }
            if text[at...].elementsEqual(anchor.prefix(length)) { return at }
        }
        return nil
    }

    private func lastMatch(of part: ArraySlice<Character>) -> Int? {
        guard !part.isEmpty, part.count <= text.count else { return nil }
        return (0...(text.count - part.count)).last { text[$0...].starts(with: part) }
    }
}

/// 스페이스바로 끄는 동안 커서를 줄 단위로 옮긴다 (제보 2027-01-02 「바로 위가 아니라 훨씬 앞으로 감」).
///
/// iOS 가 주는 앞뒤 글은 문장 두엇에서 잘려 온다. 예전에는 접힌 자리를 정확히 세려고 커서를 문단 · 글 처음까지
/// 보내 읽고 돌아왔다 — 그 왕복이 그대로 화면에 보였다(가상 아이폰 실측: 한 줄 올리는 데 600 → 0 → 571).
/// 그래서 지금은 **가는 쪽으로, 한 줄 안에서만** 읽는다:
/// - 문단 처음을 알면(짧은 문단 · 이미 읽은 문단) iOS 와 똑같이 접어 같은 가로 자리로.
/// - 모르면 줄 시작을 찾으러 가지 않고 글자 폭으로 한 줄 폭만큼 — 접힌 글에서 한 줄 폭 앞은 바로 윗줄 같은 자리다.
/// - 받은 글이 한 줄이 안 되면 그 끝(= 한 줄 안)까지만 가서 이어 읽는다.
/// 읽는 동안 다른 키가 눌리면 `cancel()` 이 커서를 되돌린다. 글은 메모리에만 있다.
final class CursorLineMover {
    struct Host {
        let before: () -> String
        let after: () -> String
        let jump: (Int) -> Void
        let later: (TimeInterval, @escaping () -> Void) -> Void
        /// 커서 앞 글 → 기억해 둔 문단 처음부터의 글 (`ParagraphMemory`).
        var recall: (String) -> [Character]? = { _ in nil }
    }

    static let pollInterval: TimeInterval = 0.02
    /// 이만큼 기다려도 앞뒤 글이 그대로면 더 갈 곳이 없는 것(글의 처음 · 끝).
    static let pollLimit = 10
    /// 한 번 옮길 때마다 새로 센다.
    static let maxProbes = 24
    static let maxBlankSteps = 4
    static let maxText = 6000
    /// 폭을 잴 때 이만큼만 본다 — 아이패드 한 줄 영문보다 넉넉히.
    private static let rulerLimit = 400

    private enum Step { case moved(Int), readBackward, readForward, edge }

    private let host: Host
    private let lineWidth: CGFloat?
    private let font: CTFont

    private var text: [Character] = []
    /// 셈한 커서 자리. 읽는 동안 실제 커서(`caret`)는 가는 쪽으로 한 줄 안에서 앞서 있을 수 있다.
    private var home = 0
    private var caret = 0
    /// 이번 이동을 시작한 자리 — 끊기면 여기로 되돌린다.
    private var origin = 0
    /// `text` 의 맨 앞이 문단의 처음인가.
    private var headIsParagraphStart = false
    private var atStart = false
    private var atEnd = false
    private var goalX: CGFloat?
    private var pending = 0
    private var pendingShift = 0
    private var total = 0
    private var probes = 0
    private var isLoaded = false
    private var justMoved: Bool
    private var generation = 0
    private var onFinish: ((Bool) -> Void)?
    private var crossing: (old: [String], direction: Int)?
    private(set) var isBusy = false

    /// `afterMove` — 바로 앞에 커서를 옮겼다. 앞뒤 글이 아직 옛것일 수 있어 조금 기다렸다 읽는다.
    init(host: Host, lineWidth: CGFloat?, font: CTFont, afterMove: Bool = false) {
        self.host = host
        self.lineWidth = lineWidth
        self.font = font
        justMoved = afterMove
    }

    /// 음수 = 위. `onFinish` 는 커서가 움직였는지를 받는다.
    func move(lines: Int, onFinish: @escaping (Bool) -> Void) {
        guard lines != 0 else { return }
        pending += lines
        total += lines
        self.onFinish = onFinish
        guard !isBusy else { return }
        isBusy = true
        probes = 0
        guard isLoaded else { return load() }
        origin = home
        step()
    }

    /// 같은 끌기에서 좌우로. 읽은 글 밖이면 false — 부른 쪽이 직접 옮기고 새로 시작한다.
    func shift(by offset: Int) -> Bool {
        if isBusy { pendingShift += offset; return true }
        guard isLoaded, (0...text.count).contains(home + offset) else { return false }
        home += offset
        goalX = nil
        jump(to: home)
        justMoved = true
        return true
    }

    /// 읽던 중이면 커서를 원래 자리로 되돌리고 그만둔다.
    func cancel() {
        generation += 1
        guard isBusy else { return }
        isBusy = false
        pending = 0
        pendingShift = 0
        guard isLoaded else { return }
        // 줄바꿈을 넘어 보던 참이면 그 한 글자도 셈에 넣는다.
        if let crossing, snapshot() != crossing.old { caret += crossing.direction }
        crossing = nil
        jump(to: origin)
    }

    private func load() {
        guard !justMoved else {
            justMoved = false
            return wait(0.08) { [weak self] in self?.load() }
        }
        let head = host.before()
        if let paragraph = host.recall(head) {
            text = paragraph
            headIsParagraphStart = true
        } else {
            text = Array(head.suffix(CursorLineMap.contextLimit))
            headIsParagraphStart = Self.looksWhole(head)
        }
        home = text.count
        caret = home
        origin = home
        text += Array(host.after().prefix(CursorLineMap.contextLimit))
        isLoaded = true
        step()
    }

    /// 앱은 커서 앞 글을 「앞 문장 + 지금 문장」까지 준다(가상 아이폰 iOS 27.3 실측). 문장이 하나뿐이면 문단 처음까지 온 것.
    /// 틀려도 그 너머를 읽는 순간 바로잡힌다.
    static func looksWhole(_ before: String) -> Bool {
        guard before.count <= CursorLineMap.contextLimit else { return false }
        var sentences = 0
        before.enumerateSubstrings(in: before.startIndex..., options: [.bySentences, .substringNotRequired]) { _, _, _, stop in
            sentences += 1
            if sentences > 1 { stop = true }
        }
        return sentences <= 1
    }

    // MARK: - 셈

    private func step() {
        while pending != 0 {
            switch pending < 0 ? up() : down() {
            case .moved(let index):
                home = index
                pending -= pending.signum()
            case .readBackward:
                guard canProbe else { pending = 0; break }
                return expandBackward()
            case .readForward:
                guard canProbe else { pending = 0; break }
                return expandForward()
            case .edge:
                if pending > 0 {
                    // 마지막 줄에서 아래 = 글 끝으로 (iOS 의 ↓ 키와 같음).
                    home = text.count
                } else if total <= -2 {
                    // 첫 줄에서 위 = 글 처음으로. 치다가 살짝 미끄러진 것(한 줄 몫)으로는 가지 않는다.
                    home = 0
                }
                pending = 0
            }
        }
        let moved = home != origin
        var rest = 0
        if pendingShift != 0 {
            let target = max(0, min(text.count, home + pendingShift))
            rest = home + pendingShift - target
            home = target
            goalX = nil
            pendingShift = 0
        }
        jump(to: home)
        justMoved = true
        isBusy = false
        if rest != 0 {
            // 읽은 글 밖으로 나가는 몫 — 옮기고 다음 줄 이동 때 새로 읽는다.
            host.jump(rest)
            isLoaded = false
            headIsParagraphStart = false
            atStart = false
            atEnd = false
        }
        onFinish?(moved)
    }

    private var canProbe: Bool { probes < Self.maxProbes && text.count < Self.maxText }

    private func up() -> Step {
        let start = paragraphStart(at: home)
        guard isKnown(start) else {
            if let width = lineWidth, let index = backward(from: home, atLeast: start, by: width) { return .moved(index) }
            return .readBackward
        }
        let (lines, current, x) = place(in: start..<paragraphEnd(at: home))
        if current > 0 { return .moved(position(x, lines[current - 1], start)) }
        guard start > 0 else { return atStart ? .edge : .readBackward }
        let previousEnd = start - 1
        let previousStart = paragraphStart(at: previousEnd)
        // 긴 앞 문단의 처음을 모르면 마지막 줄이 어디서 시작하는지 모른다 — 그 줄 끝은 확실하다.
        guard isKnown(previousStart) else { return .moved(previousEnd) }
        return .moved(position(x, layout(previousStart..<previousEnd).last!, previousStart))
    }

    private func down() -> Step {
        let start = paragraphStart(at: home), end = paragraphEnd(at: home)
        let isOpen = end == text.count && !atEnd
        if !isKnown(start) {
            if let width = lineWidth, let index = forward(from: home, atMost: end, by: width) { return .moved(index) }
            if isOpen { return .readForward }
            if home < end { return .moved(end) }
        }
        let (lines, current, x) = place(in: start..<end)
        if current + 1 < lines.count {
            let next = lines[current + 1]
            // 다음 줄이 읽은 글의 끝이라 가려는 칸에 못 미치면 더 읽는다.
            if isOpen, next.endsParagraph, width(of: next, start) < x { return .readForward }
            return .moved(position(x, next, start))
        }
        if isOpen { return .readForward }
        guard end < text.count else { return .edge }
        let nextStart = end + 1, nextEnd = paragraphEnd(at: nextStart)
        let first = layout(nextStart..<nextEnd)[0]
        if nextEnd == text.count, !atEnd, first.endsParagraph, width(of: first, nextStart) < x { return .readForward }
        return .moved(position(x, first, nextStart))
    }

    private func isKnown(_ start: Int) -> Bool { start > 0 || headIsParagraphStart || atStart }

    private func paragraphStart(at index: Int) -> Int {
        text[..<index].lastIndex(where: \.isNewline).map { $0 + 1 } ?? 0
    }

    private func paragraphEnd(at index: Int) -> Int {
        text[index...].firstIndex(where: \.isNewline) ?? text.count
    }

    private func layout(_ range: Range<Int>) -> [CursorLineMap.Line] {
        CursorLineMap.layout(Array(text[range]), width: lineWidth, font: font)
    }

    /// 문단을 줄로 나누고 커서가 든 줄과 지킬 가로 자리를 정한다.
    private func place(in range: Range<Int>) -> (lines: [CursorLineMap.Line], current: Int, x: CGFloat) {
        let lines = layout(range)
        let column = home - range.lowerBound
        let current = lines.lastIndex { $0.start <= column } ?? 0
        let x = goalX ?? CursorLineMap.xPosition(of: column - lines[current].start,
                                                 in: slice(lines[current], range.lowerBound), font: font)
        goalX = x
        return (lines, current, x)
    }

    private func slice(_ line: CursorLineMap.Line, _ start: Int) -> [Character] {
        Array(text[(start + line.start)..<(start + line.start + line.count)])
    }

    private func width(of line: CursorLineMap.Line, _ start: Int) -> CGFloat {
        CursorLineMap.xPosition(of: line.count, in: slice(line, start), font: font)
    }

    private func position(_ x: CGFloat, _ line: CursorLineMap.Line, _ start: Int) -> Int {
        let limit = line.endsParagraph ? line.count : max(0, line.count - 1)
        return start + line.start + min(limit, CursorLineMap.index(at: x, in: slice(line, start), font: font))
    }

    /// 접힌 줄에 실제로 차는 폭 — 줄 끝에는 글자 하나 · 낱말 하나 못 들어간 자리가 남는다. 이 글을 접어 본 평균.
    private func filledWidth(_ ruler: [Character], _ width: CGFloat) -> CGFloat {
        let lines = CursorLineMap.layout(ruler, width: width, font: font).dropLast()
        guard !lines.isEmpty else { return width }
        let total = lines.reduce(CGFloat(0)) { $0 + CursorLineMap.xPosition(of: $1.count, in: Array(ruler[$1.start..<($1.start + $1.count)]), font: font) }
        return min(width, total / CGFloat(lines.count))
    }

    /// 한 줄 폭만큼 앞 자리. 글이 모자라면 nil.
    private func backward(from index: Int, atLeast start: Int, by width: CGFloat) -> Int? {
        let from = max(start, index - Self.rulerLimit)
        let ruler = Array(text[from..<index])
        let length = CursorLineMap.xPosition(of: ruler.count, in: ruler, font: font)
        guard length >= width else { return nil }
        return from + CursorLineMap.index(at: length - filledWidth(ruler, width), in: ruler, font: font)
    }

    private func forward(from index: Int, atMost end: Int, by width: CGFloat) -> Int? {
        let ruler = Array(text[index..<min(end, index + Self.rulerLimit)])
        guard CursorLineMap.xPosition(of: ruler.count, in: ruler, font: font) >= width else { return nil }
        return index + CursorLineMap.index(at: filledWidth(ruler, width), in: ruler, font: font)
    }

    // MARK: - 더 읽기

    private func expandBackward() {
        probe(to: 0) { [weak self] in
            guard let self else { return }
            if self.prepend(self.host.before()) { return self.step() }
            self.cross(-1) { [weak self] crossed in
                guard let self else { return }
                if crossed > 0 {
                    self.insertHead([self.host.after().first(where: \.isNewline) ?? "\n"]
                                    + Array(repeating: "\n", count: crossed - 1))
                    self.caret = 0
                    self.headIsParagraphStart = self.host.before().isEmpty
                    _ = self.prepend(self.host.before())
                } else {
                    self.atStart = true
                }
                self.step()
            }
        }
    }

    private func expandForward() {
        probe(to: text.count) { [weak self] in
            guard let self else { return }
            if self.append(self.host.after()) { return self.step() }
            self.cross(1) { [weak self] crossed in
                guard let self else { return }
                if crossed > 0 {
                    self.text += Array(repeating: "\n", count: crossed)
                    self.caret = self.text.count
                    _ = self.append(self.host.after())
                } else {
                    self.atEnd = true
                }
                self.step()
            }
        }
    }

    private func prepend(_ before: String) -> Bool {
        guard !before.isEmpty else { return false }
        insertHead(Array(before.suffix(CursorLineMap.contextLimit)))
        headIsParagraphStart = Self.looksWhole(before)
        return true
    }

    private func insertHead(_ characters: [Character]) {
        text.insert(contentsOf: characters, at: 0)
        home += characters.count
        caret += characters.count
        origin += characters.count
    }

    private func append(_ after: String) -> Bool {
        text += Array(after.prefix(CursorLineMap.contextLimit))
        return !after.isEmpty
    }

    /// 커서를 읽은 글의 끝으로 옮기고, 앞뒤 글이 바뀐 뒤 부른다.
    private func probe(to index: Int, then: @escaping () -> Void) {
        // 바로 앞 이동이 아직 앱에 닿지 않았을 수 있다.
        guard !justMoved else {
            justMoved = false
            return wait(0.08) { [weak self] in self?.probe(to: index, then: then) }
        }
        probes += 1
        guard caret != index else { return then() }
        let old = snapshot()
        jump(to: index)
        waitForChange(from: old) { _ in then() }
    }

    /// 읽은 글 끝에서 한 글자 더 — 문단 경계(줄바꿈)를 넘는다. 넘은 글자 수를 주고, 0 이면 글의 처음 · 끝이다.
    /// 빈 줄이 이어지면 넘어도 앞뒤 글이 똑같이 비어 있어, 그때만 몇 번 더 가 본다.
    private func cross(_ direction: Int, steps: Int = 1, then: @escaping (Int) -> Void) {
        let old = snapshot()
        let isBlank = old.allSatisfy { $0.allSatisfy(\.isNewline) }
        crossing = (old, direction * steps)
        host.jump(direction)
        waitForChange(from: old) { [weak self] changed in
            guard let self else { return }
            if !changed, isBlank, steps < Self.maxBlankSteps {
                return self.cross(direction, steps: steps + 1, then: then)
            }
            self.crossing = nil
            then(changed ? steps : 0)
        }
    }

    private func jump(to index: Int) {
        if index != caret { host.jump(index - caret) }
        caret = index
    }

    private func snapshot() -> [String] { [host.before(), host.after()] }

    private func waitForChange(from old: [String], tries: Int = 0, then: @escaping (Bool) -> Void) {
        wait(Self.pollInterval) { [weak self] in
            guard let self else { return }
            if self.snapshot() != old { return self.wait(Self.pollInterval) { then(true) } }
            guard tries + 1 < Self.pollLimit else { return then(false) }
            self.waitForChange(from: old, tries: tries + 1, then: then)
        }
    }

    private func wait(_ delay: TimeInterval, _ block: @escaping () -> Void) {
        let started = generation
        host.later(delay) { [weak self] in
            guard let self, self.generation == started else { return }
            block()
        }
    }
}
