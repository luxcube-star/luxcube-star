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

    private struct Line {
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
        let limit = line.endsParagraph ? line.count : max(0, line.count - 1)
        let column = min(limit, index(at: x, in: slice(text, line), font: font))
        return Move(offset: line.start + column - caret, x: x)
    }

    // MARK: - 줄 나누기

    private static func layout(_ text: [Character], width: CGFloat?, font: CTFont) -> [Line] {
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

    private static func slice(_ text: [Character], _ line: Line) -> [Character] {
        Array(text[line.start..<(line.start + line.count)])
    }

    private static func xPosition(of column: Int, in line: [Character], font: CTFont) -> CGFloat {
        let ctLine = CTLineCreateWithAttributedString(attributed(String(line), font))
        let utf16 = line.prefix(column).reduce(0) { $0 + $1.utf16.count }
        return CTLineGetOffsetForStringIndex(ctLine, utf16, nil)
    }

    private static func index(at x: CGFloat, in line: [Character], font: CTFont) -> Int {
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
