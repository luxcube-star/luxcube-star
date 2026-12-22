import XCTest

/// 예전 판으로 되돌려도 새 판이 쓴 학습 자료를 지우지 않는다 (사용자 결정 131, 2026-12-23).
/// 판 번호가 이 판보다 높은 파일은 읽지도 덮어쓰지도 않고, 앱에서 일부러 지운 것(학습 데이터 지우기 ·
/// 처음으로)만 그 파일을 지운다.
final class StoreNewerVersionTests: XCTestCase {
    private var dir: URL!
    private var shared: URL!
    private var local: URL!

    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("StoreNewerVersion-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        shared = dir.appendingPathComponent("shared.json")
        local = dir.appendingPathComponent("local.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func put(_ json: String, _ url: URL) throws {
        try XCTUnwrap(json.data(using: .utf8)).write(to: url)
    }

    private func loadPrediction() -> PredictionStore.Loaded {
        PredictionStore.load(urls: [(shared, false), (local, true)])
    }

    // MARK: - 학습형 단어 추천

    func test_currentVersionFile_isReadAndWritable() throws {
        var model = PredictionModel()
        model.tick = 7
        try JSONEncoder().encode(model).write(to: shared)
        let loaded = loadPrediction()
        XCTAssertTrue(loaded.isWritable)
        XCTAssertEqual(loaded.model.tick, 7)
        XCTAssertTrue(loaded.newerVersionFiles.isEmpty)
    }

    func test_newerSharedFile_blocksSaving_andIsNotLoaded() throws {
        try put(#"{"version": \#(PredictionModel.currentVersion + 1), "tick": 99, "appliedResetToken": "T1"}"#, shared)
        let loaded = loadPrediction()
        XCTAssertFalse(loaded.isWritable, "새 판 파일이 있으면 저장하지 않는다 — 빈 모델로 덮어쓰지 않게")
        XCTAssertEqual(loaded.model.tick, 0, "새 판 파일은 읽지 않는다")
        XCTAssertEqual(loaded.newerVersionFiles.first?.appliedResetToken, "T1")
        XCTAssertFalse(loaded.hasUnreadableLocal)
    }

    func test_newerLocalFile_thatDoesNotDecode_stillBlocks() throws {
        try put(#"{"version": 9, "words": 123, "tick": "x", "appliedResetToken": {"a": 1}}"#, local)
        let loaded = loadPrediction()
        XCTAssertFalse(loaded.isWritable, "해석하지 못하는 새 형식도 판 번호만 읽어 막는다")
        XCTAssertEqual(loaded.newerVersionFiles.first?.version, 9)
    }

    func test_garbageFile_doesNotBlock() throws {
        try put("not json", local)
        XCTAssertTrue(loadPrediction().isWritable, "판 번호도 못 읽는 깨진 파일은 덮어써도 된다")
    }

    func test_fileWithoutVersion_isReadAsOld() throws {
        try put(#"{"tick": 3}"#, local)
        let loaded = loadPrediction()
        XCTAssertTrue(loaded.isWritable)
        XCTAssertEqual(loaded.model.tick, 3)
    }

    func test_resetToken_deletesNewerFile_onlyWhenNewerVersionDidNotApplyIt() throws {
        try put(#"{"version": \#(PredictionModel.currentVersion + 1), "appliedResetToken": "T1"}"#, local)
        let files = loadPrediction().newerVersionFiles
        XCTAssertEqual(PredictionStore.deleteNewerVersionFiles(files, forResetToken: "T1").count, 1,
                       "새 판이 이미 반영한 지우기면 그 뒤에 배운 자료다 — 남긴다")
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.path))
        XCTAssertTrue(PredictionStore.deleteNewerVersionFiles(files, forResetToken: "T2").isEmpty,
                      "앱에서 새로 지웠으면 새 판 파일도 지운다")
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.path))
    }

    // MARK: - 긋기 버릇 맞추기

    func test_habit_newerFile_isNotLoaded() throws {
        try put(#"{"version": \#(GestureHabitModel.currentVersion + 1), "appliedEditId": 4, "observedCount": 50}"#, shared)
        let loaded = GestureHabitStore.loadChecked(urls: [shared, local])
        XCTAssertEqual(loaded.model.observedCount, 0)
        XCTAssertEqual(loaded.newerVersionFiles.first?.appliedEditId, 4)
    }

    func test_habit_resetAfterNewerVersion_deletesFile_otherEditsDoNot() throws {
        try put(#"{"version": \#(GestureHabitModel.currentVersion + 1), "appliedEditId": 4}"#, shared)
        let files = GestureHabitStore.loadChecked(urls: [shared, local]).newerVersionFiles
        XCTAssertEqual(GestureHabitStore.deleteNewerVersionFiles(
            files, for: [GestureHabitEditRequest(id: 3, edit: .resetAll)]).count, 1, "새 판이 반영한 처음으로")
        XCTAssertEqual(GestureHabitStore.deleteNewerVersionFiles(
            files, for: [GestureHabitEditRequest(id: 5, edit: .revert(eventId: 1))]).count, 1, "되돌리기는 지우지 않음")
        XCTAssertTrue(GestureHabitStore.deleteNewerVersionFiles(
            files, for: [GestureHabitEditRequest(id: 5, edit: .resetAll)]).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shared.path))
    }

    func test_habit_currentFile_isLoaded() throws {
        try put(#"{"version": \#(GestureHabitModel.currentVersion), "observedCount": 8}"#, shared)
        let loaded = GestureHabitStore.loadChecked(urls: [shared, local])
        XCTAssertTrue(loaded.newerVersionFiles.isEmpty)
        XCTAssertEqual(loaded.model.observedCount, 8)
    }
}
