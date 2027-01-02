import XCTest

/// 스페이스바 위아래 끌기 — 줄 이동을 글자 수로 바꾸기 (새모아 2027-01-01).
final class CursorLineMapTests: XCTestCase {
    private let font = CursorLineMap.font(size: 17)

    private func move(_ before: String, _ after: String, _ lines: Int, x: CGFloat? = nil, perLine: Int? = nil) -> CursorLineMap.Move? {
        CursorLineMap.move(before: before, after: after, lines: lines, goalX: x,
                           lineWidth: perLine.map { CursorLineMap.width(forHangulCount: $0, font: font) }, font: font)
    }

    func test_newlines_keepColumn() {
        XCTAssertEqual(move("가나다라\n마바", "사아\n자차카", -1)?.offset, -5)
        XCTAssertEqual(move("가나다라\n마바", "사아\n자차카", 1)?.offset, 5)
    }

    func test_shortLine_clampsButRemembersPosition() {
        let first = move("가나다라\n마\n바사아", "", -1)
        XCTAssertEqual(first?.offset, -4)
        XCTAssertEqual(move("가나다라\n마", "\n바사아", -1, x: first?.x)?.offset, -3)
    }

    func test_emptyLines_manyLines_andNoLine() {
        XCTAssertEqual(move("가나\n\n", "", -1)?.offset, -1)
        XCTAssertEqual(move("가나\n다라\n마", "", -9)?.offset, -6, "줄이 모자라면 있는 데까지")
        XCTAssertEqual(move("", "가\n나\n다", 2)?.offset, 4)
        XCTAssertNil(move("가나다", "라\n마", -1))
        XCTAssertNil(move("가\n나", "", 1))
        XCTAssertNil(move(String(repeating: "가", count: 50), "", -1), "폭을 모르면 줄바꿈으로만")
    }

    func test_wrappedLines_moveOneVisualLine() {
        let before = String(repeating: "가", count: 25)
        XCTAssertEqual(move(before, "", -1, perLine: 10)?.offset, -10)
        XCTAssertEqual(move(before, "", -2, perLine: 10)?.offset, -20)
        XCTAssertEqual(move("가가가", String(repeating: "가", count: 20), 1, perLine: 10)?.offset, 10)
        XCTAssertNil(move("가가가", "", -1, perLine: 10))
    }

    func test_wrappedLineEnd_staysOnTargetLine() {
        // 10자 줄 위에서 넓은 자리(10칸째)로 와도 접힌 줄의 끝은 다음 줄 맨 앞과 같은 자리라 한 칸 앞.
        let text = String(repeating: "가", count: 15)
        let far = CursorLineMap.width(forHangulCount: 30, font: font)
        XCTAssertEqual(move(text, "", -1, x: far, perLine: 10)?.offset, 9 - 15)
    }

    func test_emoji_countsAsOneCharacter() {
        XCTAssertEqual(move("👨‍👩‍👧가\n나", "", -1, x: 1000)?.offset, -2)
    }

    // MARK: - 지금 치는 문단 기억 (제보 2027-01-02)

    func test_paragraphMemory_joinsTruncatedContext() {
        var memory = ParagraphMemory()
        let text = "오늘은 비가 왔다. 내일은 맑다고 한다. 모레는 아직 모른다. 글피에는 바람이 분다."
        let sentences = [0, 11, 23, 35]
        for end in 1...text.count {
            let start = sentences.filter { $0 < end }.suffix(2).first ?? 0   // 앱은 문장 둘까지만 준다
            memory.note(before: String(Array(text)[start..<end]))
        }
        let tail = String(text.suffix(20))
        XCTAssertEqual(memory.paragraph(before: tail).map { String($0) }, text)
        // 지우고 다시 쳐도 이어진다.
        let kept = String(Array(text)[23...].dropLast(4))
        for cut in 1...4 { memory.note(before: String(Array(text)[23...].dropLast(cut))) }
        memory.note(before: kept + "멎")
        XCTAssertEqual(memory.paragraph(before: kept + "멎")?.count, text.count - 3)
        // 다른 글로 가면 버린다.
        memory.note(before: "전혀 다른 글의 첫 문장이다. 이어지는 둘째 문장이 길게 온다. 그리고")
        XCTAssertNil(memory.paragraph(before: tail))
    }
}
