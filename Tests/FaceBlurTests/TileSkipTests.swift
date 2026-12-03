// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
@testable import FaceBlur
import Foundation
import XCTest

/// The opt-in tile skip on a large face (0.1.3) through the facade on the simulator, with the real ONNX Runtime 1.20.0
/// and the registered public fixture: off by default; on, a close portrait skips the tile passes and `detect`,
/// `maskInPlace`, `detectFile` and `maskFile` all report it; a given plan and `PlanMasker` never do; a trigger score
/// below the profile's threshold is refused when the masker is created.
final class TileSkipTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        PrivateTemp.install()
    }

    static let warning = "TILES_SKIPPED_LARGE_FACE"
    static let side = 1_300

    /// A close portrait of `side` x `side` px: the fixture's best face (found with the option off), cropped so that
    /// its box is about 40 % of the crop's area and scaled up. Larger than the model input, so it has tiles.
    static func portrait() async throws -> CGImage {
        let image = try Fixture.image()
        let masker = try await Fixture.masker()
        defer { masker.close() }
        let found = try await masker.detect(try Fixture.context(image))
        let face = try XCTUnwrap(found.faces.max { $0.score < $1.score }, "the fixture has a face")
        let half = Double(max(face.width, face.height)) / 2 * 1.6
        let cx = Double(face.left + face.right) / 2, cy = Double(face.top + face.bottom) / 2
        let crop = CGRect(x: cx - half, y: cy - half, width: 2 * half, height: 2 * half).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let cropped = try XCTUnwrap(image.cropping(to: crop))
        let ctx = try Fixture.context(cropped, size: side)
        return try XCTUnwrap(ctx.makeImage())
    }

    func testOffIsTheDefaultAndTheConfigurationKeepsTheOption() throws {
        XCTAssertNil(FaceMaskerConfiguration.default.largeFaceTileSkip)
        XCTAssertNil(try FaceMaskerConfiguration().largeFaceTileSkip)
        let skip = try LargeFaceTileSkip(minScore: 0.8)
        XCTAssertEqual(skip.minFaceArea, 0.30)
        let config = try FaceMaskerConfiguration(onnxThreads: 1, largeFaceTileSkip: skip)
        XCTAssertEqual(config.largeFaceTileSkip, skip)
        let k = try config.kotlin()
        XCTAssertEqual(k.largeFaceTileSkip?.minScore, 0.8)
        XCTAssertEqual(k.largeFaceTileSkip?.minFaceArea, 0.30)
        XCTAssertNil(try FaceMaskerConfiguration.default.kotlin().largeFaceTileSkip)
        XCTAssertNotEqual(config, try FaceMaskerConfiguration(onnxThreads: 1))
    }

    func testEveryCallKindReportsTheSkipAndTheOptionOffRunsTheTiles() async throws {
        let portrait = try await Self.portrait()
        let profile = try Fixture.profile()
        let model = try await DetectorModel(source: .data(try Fixture.modelData()), profile: profile)
        let on = try await FaceMasker(model: model, configuration: try FaceMaskerConfiguration(
            largeFaceTileSkip: try LargeFaceTileSkip(minScore: 0.5, minFaceArea: 0.25)))
        let off = try await FaceMasker(model: model)
        defer {
            on.close()
            off.close()
        }

        let d = try await on.detect(try Fixture.context(portrait))
        assertSkipped(d.tilePassesSkipped, d.timings.passes, d.warnings, "detect")
        let r = try await on.maskInPlace(try Fixture.context(portrait))
        assertSkipped(r.tilePassesSkipped, r.timings.passes, r.warnings, "maskInPlace")
        XCTAssertEqual(r.faces, d.faces)
        let dOff = try await off.detect(try Fixture.context(portrait))
        XCTAssertFalse(dOff.tilePassesSkipped)
        XCTAssertGreaterThan(dOff.timings.passes, 1, "the option off runs the tiles")
        XCTAssertFalse(dOff.warnings.contains(Self.warning))

        // A given plan does not detect, so it never reports a skip.
        let applied = try await on.applyMasks(try d.toMaskPlan(), to: try Fixture.context(portrait))
        XCTAssertFalse(applied.tilePassesSkipped)

        let out = try Fixture.outputFolder()
        defer { try? FileManager.default.removeItem(atPath: out) }
        let source = URL(fileURLWithPath: out + "/portrait.jpg")
        try Fixture.writeJpegWithMetadata(portrait, to: source)
        let options = try FileOptions(maxLongSide: 0)
        let df = try await on.detectFile(at: source, options: options)
        assertSkipped(df.tilePassesSkipped, df.timings.passes, df.warnings, "detectFile")
        let f = try await on.maskFile(at: source, to: .newFile(URL(fileURLWithPath: out + "/a.jpg")), options: options)
        assertSkipped(f.tilePassesSkipped, f.timings.passes, f.warnings, "maskFile")
        let fOff = try await off.maskFile(at: source, to: .newFile(URL(fileURLWithPath: out + "/b.jpg")),
                                          options: options)
        XCTAssertFalse(fOff.tilePassesSkipped)
        XCTAssertGreaterThan(fOff.timings.passes, 1)

        let planMasker = PlanMasker()
        let plan = try await planMasker.planFile(at: source, options: options)
        let p = try await planMasker.maskFile(at: source, to: .newFile(URL(fileURLWithPath: out + "/c.jpg")),
                                              plan: plan, options: options)
        XCTAssertFalse(p.tilePassesSkipped, "PlanMasker detects nothing")
    }

    func testATriggerScoreBelowTheProfileThresholdIsRefusedAtCreation() async throws {
        let model = try await Fixture.model() // threshold 0.5
        await assertThrows(.invalidConfiguration(parameter: "minScore")) {
            try await FaceMasker(model: model, configuration: try FaceMaskerConfiguration(
                largeFaceTileSkip: try LargeFaceTileSkip(minScore: 0.49)))
        }
        let atThreshold = try await FaceMasker(model: model, configuration: try FaceMaskerConfiguration(
            largeFaceTileSkip: try LargeFaceTileSkip(minScore: 0.5)))
        XCTAssertEqual(atThreshold.configuration.largeFaceTileSkip?.minScore, 0.5)
        atThreshold.close()
    }

    private func assertSkipped(_ skipped: Bool, _ passes: Int, _ warnings: [String], _ what: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(skipped, "\(what): tilePassesSkipped", file: file, line: line)
        XCTAssertEqual(passes, 1, "\(what): the whole-photo pass only", file: file, line: line)
        XCTAssertTrue(warnings.contains(Self.warning), "\(what): the warning", file: file, line: line)
    }
}
