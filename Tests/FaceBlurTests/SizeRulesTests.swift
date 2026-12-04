// SPDX-License-Identifier: Apache-2.0
@testable import FaceBlur
import FaceBlurCore
import XCTest

// The facade's names; FaceBlurCore has types of the same names.
private typealias Rule = FaceBlur.ScoreSizeRule
private typealias Profile = FaceBlur.DetectorProfile

/// `DetectorProfile.sizeRules` (0.1.3): the facade checks every bound in Swift first and the library refuses the same
/// values with the same case; valid rules reach the library unchanged; without rules the 0.1.2 initialiser is used.
final class SizeRulesTests: XCTestCase {
    // Before any NSTemporaryDirectory() call of this process (see PrivateTemp).
    override class func setUp() {
        super.setUp()
        PrivateTemp.install()
    }

    private func swiftError(_ body: () throws -> Void) -> FaceMaskError? {
        do {
            try body()
            return nil
        } catch let e as FaceMaskError {
            return e
        } catch {
            XCTFail("only FaceMaskError may cross, got \(type(of: error))")
            return nil
        }
    }

    private func profile(_ rules: [Rule], width: Int = 640, height: Int = 480,
                         threshold: Float = 0.5) throws -> Profile {
        try Profile(format: .yuNetLayout, inputWidth: width, inputHeight: height, scoreThreshold: threshold,
                            expectedSHA256: Fixture.yunetSha256, sizeRules: rules)
    }

    /// The library's own check of the same values, bypassing the facade's (direct library call, mapped error).
    private func libraryError(_ rules: [Rule], width: Int = 640, height: Int = 480,
                              threshold: Float = 0.5) -> FaceMaskError? {
        swiftError {
            let k = rules.map {
                FaceBlurCore.ScoreSizeRule(maxFaceSide: Int32(clamping: $0.maxFaceSide),
                                           scoreThreshold: $0.scoreThreshold)
            }
            _ = try kotlinCall {
                try FaceBlurCore.DetectorProfile(
                    format: FaceBlurCore.DetectionFormat.YuNetLayout(), inputWidth: Int32(width),
                    inputHeight: Int32(height), scoreThreshold: threshold, expectedSha256: Fixture.yunetSha256,
                    minMaskExpandX: 1.6, minMaskExpandY: 1.8, sizeRules: k)
            }
        }
    }

    private func r(_ side: Int, _ t: Float) -> Rule { Rule(maxFaceSide: side, scoreThreshold: t) }

    func testNoRulesByDefaultUsesThe012Initialiser() throws {
        let p = try Profile(format: .yuNetLayout, inputWidth: 640, inputHeight: 480, scoreThreshold: 0.5,
                                    expectedSHA256: Fixture.yunetSha256)
        XCTAssertEqual(p.sizeRules, [])
        XCTAssertEqual(p, try profile([]))
        let k = try p.kotlin()
        XCTAssertEqual(k.sizeRules.count, 0)
        let plain = try kotlinCall {
            try FaceBlurCore.DetectorProfile(
                format: FaceBlurCore.DetectionFormat.YuNetLayout(), inputWidth: 640, inputHeight: 480,
                scoreThreshold: 0.5, expectedSha256: Fixture.yunetSha256, minMaskExpandX: 1.6, minMaskExpandY: 1.8)
        }
        XCTAssertTrue(k.isEqual(plain), "the same library profile as the 0.1.2 initialiser")
    }

    func testValidRulesReachTheLibraryUnchanged() throws {
        let rules = [r(4, 0.1), r(16, 0.3), r(32, 0.3), r(480, 0.5)]
        let p = try profile(rules)
        XCTAssertEqual(p.sizeRules, rules)
        let k = try p.kotlin()
        XCTAssertEqual(k.sizeRules.count, 4)
        for (i, rule) in rules.enumerated() {
            XCTAssertEqual(Int(k.sizeRules[i].maxFaceSide), rule.maxFaceSide)
            XCTAssertEqual(k.sizeRules[i].scoreThreshold, rule.scoreThreshold)
        }
        XCTAssertNotEqual(p, try profile([r(16, 0.3)]))
        XCTAssertEqual(Set([p, try profile(rules)]).count, 1)
    }

    func testEveryBoundIsCheckedInSwiftAndByTheLibrary() throws {
        let bad = FaceMaskError.invalidConfiguration(parameter: "sizeRules")
        // (rules, width, height, expected): every edge, valid on one side and refused on the other.
        let rows: [([Rule], Int, Int, FaceMaskError?)] = [
            ([r(8, 0.1), r(16, 0.2), r(32, 0.3), r(64, 0.4)], 640, 480, nil),
            ([r(8, 0.1), r(16, 0.2), r(32, 0.3), r(64, 0.4), r(128, 0.45)], 640, 480, bad),
            ([r(4, 0.3)], 640, 480, nil),
            ([r(3, 0.3)], 640, 480, bad),
            ([r(0, 0.3)], 640, 480, bad),
            ([r(-4, 0.3)], 640, 480, bad),
            ([r(480, 0.3)], 640, 480, nil),
            ([r(481, 0.3)], 640, 480, bad),
            ([r(480, 0.3)], 480, 640, nil),
            ([r(481, 0.3)], 480, 640, bad),
            ([r(16, 0.3), r(16, 0.3)], 640, 480, bad),
            ([r(32, 0.3), r(16, 0.3)], 640, 480, bad),
            ([r(16, 0.3), r(17, 0.3)], 640, 480, nil),
            ([r(16, 0)], 640, 480, bad),
            ([r(16, -0.1)], 640, 480, bad),
            ([r(16, .nan)], 640, 480, bad),
            ([r(16, .infinity)], 640, 480, bad),
            ([r(16, Float(0.5).nextUp)], 640, 480, bad),
            ([r(16, 0.5)], 640, 480, nil),
            ([r(16, .leastNonzeroMagnitude)], 640, 480, nil),
            ([r(16, 0.3), r(32, 0.2)], 640, 480, bad),
            ([r(16, 0.3), r(32, Float(0.3).nextDown)], 640, 480, bad),
        ]
        for (rules, w, h, expected) in rows {
            let what = "\(rules) \(w)x\(h)"
            XCTAssertEqual(swiftError { _ = try profile(rules, width: w, height: h) }, expected, "facade \(what)")
            XCTAssertEqual(libraryError(rules, width: w, height: h), expected, "library \(what)")
        }
    }
}
