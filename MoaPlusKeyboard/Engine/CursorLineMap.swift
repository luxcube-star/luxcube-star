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

/// 스페이스바 위아래 끌기 한 번 동안 커서를 줄 단위로 옮긴다 (제보 2027-01-01 「문장이 끝나지 않으면 아래로 안 감」).
///
/// iOS 가 주는 앞뒤 글은 문장 · 문단에서 잘려 온다. 받은 글만 보면 아래 줄이 없는 것처럼 보이고, 줄의 시작도 모른다.
/// 그래서 모자라면 커서를 받은 글의 끝으로 잠깐 옮겨 그 너머 글을 더 읽어 붙인 뒤, 셈한 자리로 간다.
/// 읽는 동안 다른 키가 눌리면 `cancel()` 이 커서를 원래 자리로 되돌린다. 글은 메모리에만 있다.
final class CursorLineMover {
    struct Host {
        let before: () -> String
        let after: () -> String
        let jump: (Int) -> Void
        let later: (TimeInterval, @escaping () -> Void) -> Void
    }

    static let pollInterval: TimeInterval = 0.02
    /// 이만큼 기다려도 앞뒤 글이 그대로면 더 갈 곳이 없는 것(글의 처음 · 끝).
    static let pollLimit = 8
    static let maxProbes = 24
    static let maxBlankSteps = 4
    static let maxText = 3000

    private let host: Host
    private let lineWidth: CGFloat?
    private let font: CTFont

    private var text: [Character]
    /// 사용자가 보는 커서 자리. 읽는 동안 실제 커서(`caret`)는 다른 곳에 있다.
    private var home: Int
    private var caret: Int
    private var startKnown = false
    private var endKnown = false
    private var goalX: CGFloat?
    private var pending = 0
    private var total = 0
    private var probes = 0
    private var justPlaced = false
    private var generation = 0
    private var onFinish: ((Bool) -> Void)?
    private var crossing: (old: [String], direction: Int)?
    private(set) var isBusy = false

    init(host: Host, lineWidth: CGFloat?, font: CTFont) {
        self.host = host
        self.lineWidth = lineWidth
        self.font = font
        let head = Array(host.before().suffix(CursorLineMap.contextLimit))
        text = head + Array(host.after().prefix(CursorLineMap.contextLimit))
        home = head.count
        caret = head.count
    }

    /// 음수 = 위. `onFinish` 는 커서가 움직였는지를 받는다.
    func move(lines: Int, onFinish: @escaping (Bool) -> Void) {
        guard lines != 0 else { return }
        pending += lines
        total += lines
        self.onFinish = onFinish
        guard !isBusy else { return }
        isBusy = true
        step()
    }

    /// 읽던 중이면 커서를 원래 자리로 되돌리고 그만둔다.
    func cancel() {
        generation += 1
        guard isBusy else { return }
        isBusy = false
        pending = 0
        // 줄바꿈을 넘어 보던 참이면 그 한 글자도 셈에 넣는다.
        if let crossing, snapshot() != crossing.old { caret += crossing.direction }
        crossing = nil
        jump(to: home)
    }

    // MARK: - 셈

    private func step() {
        guard pending != 0 else { isBusy = false; return }
        let canProbe = probes < Self.maxProbes && text.count < Self.maxText
        // 글 맨 끝에서 아래로 — 아래에 글이 있는지부터 본다(없으면 위쪽을 읽으러 가지 않는다).
        if pending > 0, home == text.count {
            if endKnown { return place() }
            if canProbe { return expandForward() }
        }
        let map = CursorLineMap.layout(text, width: lineWidth, font: font)
        let current = map.lastIndex { $0.start <= home } ?? 0
        let target = current + pending
        let first = min(current, target)
        // 그 줄이 든 문단의 처음을 알아야 어디서 접히는지 셀 수 있다.
        if canProbe, !startKnown, first < 0 || !text[..<map[first].start].contains(where: \.isNewline) {
            return expandBackward()
        }
        // 마지막 줄은 뒤가 잘린 것일 수 있다.
        if canProbe, !endKnown, pending > 0, target >= map.count - 1 { return expandForward() }
        place()
    }

    private func place() {
        let map = CursorLineMap.layout(text, width: lineWidth, font: font)
        let current = map.lastIndex { $0.start <= home } ?? 0
        let target = max(0, min(map.count - 1, current + pending))
        let old = home
        if target != current {
            let here = map[current]
            let x = goalX ?? CursorLineMap.xPosition(of: home - here.start, in: CursorLineMap.slice(text, here), font: font)
            goalX = x
            home = CursorLineMap.position(at: x, on: map[target], in: text, font: font)
        } else if pending > 0 {
            // 마지막 줄에서 아래 = 글 끝으로 (iOS 의 ↓ 키와 같음). 폭 어림이 넓어 접힌 줄을 놓쳤을 때도 내려간다.
            home = text.count
        } else if total <= -2 {
            // 첫 줄에서 위 = 글 처음으로. 치다가 살짝 미끄러진 것(한 줄 몫)으로는 가지 않는다.
            home = 0
        }
        pending = 0
        jump(to: home)
        justPlaced = true
        isBusy = false
        onFinish?(home != old)
    }

    // MARK: - 더 읽기

    private func expandBackward() {
        probe(to: 0) { [weak self] in
            guard let self else { return }
            if self.prepend(Array(self.host.before().suffix(CursorLineMap.contextLimit))) { return self.step() }
            self.cross(-1) { [weak self] crossed in
                guard let self else { return }
                if crossed > 0 {
                    _ = self.prepend([self.host.after().first ?? "\n"] + Array(repeating: "\n", count: crossed - 1))
                    self.caret = 0
                    _ = self.prepend(Array(self.host.before().suffix(CursorLineMap.contextLimit)))
                } else {
                    self.startKnown = true
                }
                self.step()
            }
        }
    }

    private func expandForward() {
        probe(to: text.count) { [weak self] in
            guard let self else { return }
            if self.append(Array(self.host.after().prefix(CursorLineMap.contextLimit))) { return self.step() }
            self.cross(1) { [weak self] crossed in
                guard let self else { return }
                if crossed > 0 {
                    _ = self.append(Array(repeating: "\n", count: crossed - 1) + [self.host.before().last ?? "\n"])
                    self.caret = self.text.count
                    _ = self.append(Array(self.host.after().prefix(CursorLineMap.contextLimit)))
                } else {
                    self.endKnown = true
                }
                self.step()
            }
        }
    }

    private func prepend(_ characters: [Character]) -> Bool {
        text.insert(contentsOf: characters, at: 0)
        home += characters.count
        caret += characters.count
        return !characters.isEmpty
    }

    private func append(_ characters: [Character]) -> Bool {
        text += characters
        return !characters.isEmpty
    }

    /// 커서를 읽은 글의 끝으로 옮기고, 앞뒤 글이 바뀐 뒤 부른다.
    private func probe(to index: Int, then: @escaping () -> Void) {
        probes += 1
        // 바로 앞 이동이 아직 앱에 닿지 않았을 수 있다.
        guard !justPlaced else {
            justPlaced = false
            return wait(0.08) { [weak self] in
                self?.probes -= 1
                self?.probe(to: index, then: then)
            }
        }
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
