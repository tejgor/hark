import XCTest
@testable import HarkCore

final class ModelCatalogTests: XCTestCase {
    func testSpeedLogMedianNeedsMinimumRuns() {
        var log = ModelSpeedLog()
        log.record(0.05, for: "m")
        log.record(0.07, for: "m")
        XCTAssertNil(log.median(for: "m"))
        log.record(0.30, for: "m")
        XCTAssertEqual(log.median(for: "m")?.seconds, 0.07)
        XCTAssertEqual(log.median(for: "m")?.runs, 3)
    }

    func testSpeedLogKeepsRecentAndIgnoresJunk() {
        var log = ModelSpeedLog()
        for i in 0..<(ModelSpeedLog.keep + 10) { log.record(Double(i + 1), for: "m") }
        log.record(0, for: "m")
        log.record(.infinity, for: "m")
        XCTAssertEqual(log.samples["m"]?.count, ModelSpeedLog.keep)
        XCTAssertEqual(log.samples["m"]?.first, 11)
        log.forget("m")
        XCTAssertNil(log.samples["m"])
    }

    func testSpeedLogRoundTrips() throws {
        var log = ModelSpeedLog()
        log.record(0.1, for: "a")
        let back = try JSONDecoder().decode(ModelSpeedLog.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(back, log)
    }

    func testTiers() {
        XCTAssertEqual(SpeedTier(milliseconds: 60), .instant)
        XCTAssertEqual(SpeedTier(milliseconds: 180), .fast)
        XCTAssertEqual(SpeedTier(milliseconds: 280), .moderate)
        XCTAssertEqual(SpeedTier(milliseconds: 900), .slow)
        XCTAssertEqual(SpeedTier(milliseconds: 45, bounds: SpeedTier.speechBounds), .fast)
    }

    func testCatalogIsOrderedFastestFirstAndComplete() {
        XCTAssertEqual(ModelCatalog.cleanup.map(\.typicalMs), ModelCatalog.cleanup.map(\.typicalMs).sorted())
        XCTAssertEqual(Set(ModelCatalog.speech.map(\.id)), Set(SpeechModelID.allCases))
        XCTAssertNotNil(ModelCatalog.cleanupSpec(for: HarkSettings().mlxModelID), "the default model should be in the catalog")
    }

    func testOldSettingsDefaultToParakeetUltra() throws {
        let old = #"{"mlxModelID":"mlx-community/Qwen3-1.7B-4bit"}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(HarkSettings.self, from: old)
        XCTAssertEqual(s.speechModel, .parakeetUltra)
        XCTAssertEqual(s.mlxModelID, "mlx-community/Qwen3-1.7B-4bit")
        var changed = s
        changed.speechModel = .parakeetV2
        let back = try JSONDecoder().decode(HarkSettings.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(back.speechModel, .parakeetV2)
    }

    /// A pin must be a full commit hash: a branch name or a short hash would
    /// let the repo's owner change what a release downloads.
    func testEveryCatalogModelIsPinnedToACommit() {
        func isHex(_ s: String, _ n: Int) -> Bool { s.count == n && s.allSatisfy { $0.isHexDigit && !$0.isUppercase } }
        for spec in ModelCatalog.cleanup {
            XCTAssertTrue(isHex(spec.revision, 40), "\(spec.id) revision")
            XCTAssertEqual(ModelCatalog.cleanupRevision(for: spec.id), spec.revision)
        }
        XCTAssertEqual(ModelCatalog.cleanupRevision(for: "someone/their-own-model"), "main")
        for (repo, revision) in ModelCatalog.speechRevisions { XCTAssertTrue(isHex(revision, 40), "\(repo) revision") }
        XCTAssertTrue(isHex(ModelCatalog.phonon2.revision, 40))
        XCTAssertFalse(ModelCatalog.phonon2.files.isEmpty)
        for file in ModelCatalog.phonon2.files { XCTAssertTrue(isHex(file.sha256, 64), "\(file.path) checksum") }
    }
}
