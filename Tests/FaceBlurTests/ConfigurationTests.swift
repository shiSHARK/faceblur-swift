// SPDX-License-Identifier: Apache-2.0
@testable import FaceBlur
import XCTest

/// ADR 0011 decision 2: every range is checked in Swift first; the internal unchecked path skips the Swift check and
/// gets the same case from the library, bound by bound.
final class ConfigurationTests: XCTestCase {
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

    /// The expansion range (0.1.3): 1.2 ... 3.0 for both shapes.
    func testMaskingBoundsMatchTheLibrary() {
        var rows: [(MaskShape, Float, Float, Float, String?)] = []
        for shape in MaskShape.allCases {
            rows += [
                (shape, 1.6, 1.8, 0.10, nil), (shape, 3.0, 3.0, 0.5, nil), (shape, 1.6, 1.8, 0, nil),
                (shape, 1.2, 1.2, 0.10, nil), (shape, 1.2, 3.0, 0.10, nil),
                (shape, 1.1999, 1.8, 0.10, "expandX"), (shape, Float(1.2).nextDown, 1.8, 0.10, "expandX"),
                (shape, 1.6, Float(1.2).nextDown, 0.10, "expandY"), (shape, 1.6, 1.1999, 0.10, "expandY"),
                (shape, 3.01, 1.8, 0.10, "expandX"), (shape, .nan, 1.8, 0.10, "expandX"),
                (shape, 1.6, 3.01, 0.10, "expandY"), (shape, 1.6, .nan, 0.10, "expandY"),
                (shape, 1.6, 1.8, -0.01, "feather"), (shape, 1.2, 1.2, 0.51, "feather"),
            ]
        }
        for (shape, x, y, f, parameter) in rows {
            let expected = parameter.map { FaceMaskError.invalidConfiguration(parameter: $0) }
            XCTAssertEqual(swiftError {
                _ = try MaskingConfiguration(shape: shape, expandX: x, expandY: y, feather: f)
            }, expected, "facade, \(shape) \(x) \(y) \(f)")
            let unchecked = MaskingConfiguration(unchecked: .solid, shape, x, y, f, .neutralGray, 0)
            XCTAssertEqual(swiftError { _ = try unchecked.kotlin() }, expected, "library, \(shape) \(x) \(y) \(f)")
        }
    }

    /// The mask expansion: default 1.6 / 1.8 for the masking and for the profile minimum; since 0.1.3 the profile
    /// minimum accepts 1.2 ... 3.0 for both shapes. Each value passes the facade's check and then the library's
    /// (`kotlin()` in the initialisers); the library side alone is in ErrorMappingTests.
    func testMaskExpansionDefaultsAndFloors() throws {
        XCTAssertEqual(MaskingConfiguration.default.expandX, 1.6)
        XCTAssertEqual(MaskingConfiguration.default.expandY, 1.8)
        XCTAssertEqual(try MaskingConfiguration(), MaskingConfiguration.default)
        let profile = try DetectorProfile(format: .yuNetLayout, inputWidth: 640, inputHeight: 640, scoreThreshold: 0.5,
                                          expectedSHA256: Fixture.yunetSha256)
        XCTAssertEqual(profile.minMaskExpandX, 1.6)
        XCTAssertEqual(profile.minMaskExpandY, 1.8)
        XCTAssertEqual(profile.minMaskExpandX, MaskingConfiguration.default.expandX)
        XCTAssertEqual(profile.minMaskExpandY, MaskingConfiguration.default.expandY)

        let rows: [(Float, Float, String?)] = [
            (1.6, 1.8, nil), (3.0, 3.0, nil), (1.2, 1.2, nil), (1.539, 1.35, nil),
            (1.1999, 1.8, "minMaskExpandX"), (Float(1.2).nextDown, 1.8, "minMaskExpandX"),
            (.nan, 1.8, "minMaskExpandX"), (3.01, 1.8, "minMaskExpandX"),
            (1.6, Float(1.2).nextDown, "minMaskExpandY"), (1.6, .nan, "minMaskExpandY"), (1.6, 3.01, "minMaskExpandY"),
        ]
        for (x, y, parameter) in rows {
            let expected = parameter.map { FaceMaskError.invalidConfiguration(parameter: $0) }
            XCTAssertEqual(swiftError {
                _ = try DetectorProfile(format: .yuNetLayout, inputWidth: 640, inputHeight: 640, scoreThreshold: 0.5,
                                        expectedSHA256: Fixture.yunetSha256, minMaskExpandX: x, minMaskExpandY: y)
            }, expected, "\(x) \(y)")
        }
    }

    /// Rounded corners (0.1.3): `cornerRadius` 0 ... 1 for both shapes, checked in Swift and again by the library.
    func testCornerRadiusBoundsMatchTheLibrary() {
        for shape in MaskShape.allCases {
            let rows: [(Float, String?)] = [
                (0, nil), (-0.0, nil), (0.25, nil), (1, nil), (Float(1).nextDown, nil),
                (Float(1).nextUp, "cornerRadius"), (-0.01, "cornerRadius"), (.nan, "cornerRadius"),
                (.infinity, "cornerRadius"),
            ]
            for (c, parameter) in rows {
                let expected = parameter.map { FaceMaskError.invalidConfiguration(parameter: $0) }
                XCTAssertEqual(swiftError { _ = try MaskingConfiguration(shape: shape, cornerRadius: c) }, expected,
                               "facade, \(shape) \(c)")
                let unchecked = MaskingConfiguration(unchecked: .solid, shape, 1.6, 1.8, 0.1, .neutralGray, c)
                XCTAssertEqual(swiftError { _ = try unchecked.kotlin() }, expected, "library, \(shape) \(c)")
            }
        }
        XCTAssertEqual(MaskingConfiguration.default.cornerRadius, 0)
    }

    /// A corner radius of -0 is accepted and stored as +0 in the facade and in the library (equal and same hash as 0).
    func testCornerRadiusMinusZeroIsStoredAsZero() throws {
        for shape in MaskShape.allCases {
            let minus = try MaskingConfiguration(shape: shape, cornerRadius: -0.0)
            let zero = try MaskingConfiguration(shape: shape)
            XCTAssertEqual(minus.cornerRadius.sign, .plus, "facade, \(shape)")
            XCTAssertEqual(minus.cornerRadius.bitPattern, Float(0).bitPattern, "facade, \(shape)")
            XCTAssertEqual(minus, zero)
            XCTAssertEqual(minus.hashValue, zero.hashValue)
            let k = try minus.kotlin()
            XCTAssertEqual(k.cornerRadius.bitPattern, Float(0).bitPattern, "library, \(shape)")
            XCTAssertEqual(MaskingConfiguration(k), zero)
            let unchecked = MaskingConfiguration(unchecked: .solid, shape, 1.6, 1.8, 0.1, .neutralGray, -0.0)
            XCTAssertEqual(unchecked.cornerRadius.bitPattern, Float(0).bitPattern, "unchecked, \(shape)")
        }
    }

    /// The corner radius crosses the bridge both ways: configuration, `Mask.manual`, `Mask.exact`.
    func testCornerRadiusRoundTrip() throws {
        let rounded = try MaskingConfiguration(shape: .rectangle, cornerRadius: 0.5)
        let k = try rounded.kotlin()
        XCTAssertEqual(k.cornerRadius, 0.5)
        XCTAssertEqual(MaskingConfiguration(k), rounded)
        XCTAssertNotEqual(rounded, try MaskingConfiguration(shape: .rectangle))
        XCTAssertEqual(MaskingConfiguration(try MaskingConfiguration().kotlin()), MaskingConfiguration.default)

        // A 120 x 140 box at the default expansion: radii 96 / 126, corner 0.5 x 96 (the cap does not bind).
        let m = try Mask.manual(left: 80, top: 80, right: 200, bottom: 220, masking: rounded)
        XCTAssertEqual(m.shape, .rectangle)
        XCTAssertEqual(m.cornerRadius, 48, accuracy: 1e-4)
        XCTAssertEqual(m.ref.value.cornerRadius, m.cornerRadius)
        let square = try Mask.manual(left: 80, top: 80, right: 200, bottom: 220,
                                     masking: try MaskingConfiguration(shape: .rectangle))
        XCTAssertEqual(square.cornerRadius, 0)
        XCTAssertNotEqual(m, square)
        // Ignored for the ellipse.
        let ellipse = try Mask.manual(left: 80, top: 80, right: 200, bottom: 220,
                                      masking: try MaskingConfiguration(cornerRadius: 1))
        XCTAssertEqual(ellipse.cornerRadius, 0)
        // The cap at 1.2 x 1.2: the corner never enters the box (well below the shorter radius).
        let small = try Mask.manual(left: 0, top: 0, right: 200, bottom: 200, masking: try MaskingConfiguration(
            shape: .rectangle, expandX: 1.2, expandY: 1.2, cornerRadius: 1))
        XCTAssertLessThan(small.cornerRadius, 0.2 * 200)
        XCTAssertGreaterThan(small.cornerRadius, 0)

        let exact = try Mask.exact(shape: .rectangle, centerX: 50, centerY: 60, radiusX: 30, radiusY: 20, cornerRadius: 20)
        XCTAssertEqual(exact.cornerRadius, 20)
        XCTAssertEqual(exact.origin, .manual)
        XCTAssertEqual(try Mask.exact(shape: .rectangle, centerX: 50, centerY: 60, radiusX: 30, radiusY: 20).cornerRadius, 0)
        XCTAssertEqual(try Mask.exact(shape: .ellipse, centerX: 50, centerY: 60, radiusX: 30, radiusY: 20,
                                      cornerRadius: 20).cornerRadius, 0)
        for bad: Float in [Float(20).nextUp, -0.01, .nan] {
            XCTAssertEqual(swiftError {
                _ = try Mask.exact(shape: .rectangle, centerX: 50, centerY: 60, radiusX: 30, radiusY: 20, cornerRadius: bad)
            }, .invalidConfiguration(parameter: "cornerRadius"), "\(bad)")
        }
        // A plan keeps the corner radius.
        let plan = try MaskPlan(width: 300, height: 300, masks: [m, exact])
        XCTAssertEqual(plan.masks.map(\.cornerRadius), [m.cornerRadius, 20])
    }

    func testThreadsBoundsMatchTheLibrary() {
        for (threads, ok) in [(0, true), (4, true), (-1, false), (5, false)] {
            let expected: FaceMaskError? = ok ? nil : .invalidConfiguration(parameter: "onnxThreads")
            XCTAssertEqual(swiftError { _ = try FaceMaskerConfiguration(onnxThreads: threads) }, expected)
            XCTAssertEqual(swiftError { _ = try FaceMaskerConfiguration(unchecked: .default, threads).kotlin() },
                           expected)
        }
    }

    /// The opt-in tile skip (0.1.3): `minScore` above 0 and below 1, `minFaceArea` 0.25 ... 1.0 (default 0.30), in the
    /// facade and in the library, bound by bound.
    func testLargeFaceTileSkipBoundsMatchTheLibrary() {
        let rows: [(Float, Float, String?)] = [
            (0.5, 0.30, nil), (Float(1).nextDown, 1.0, nil), (Float(0).nextUp, 0.25, nil),
            (0, 0.30, "minScore"), (1, 0.30, "minScore"), (-0.1, 0.30, "minScore"), (.nan, 0.30, "minScore"),
            (.infinity, 0.30, "minScore"),
            (0.5, Float(0.25).nextDown, "minFaceArea"), (0.5, 0.2, "minFaceArea"), (0.5, 1.0001, "minFaceArea"),
            (0.5, .nan, "minFaceArea"),
        ]
        for (score, area, parameter) in rows {
            let expected = parameter.map { FaceMaskError.invalidConfiguration(parameter: $0) }
            XCTAssertEqual(swiftError { _ = try LargeFaceTileSkip(minScore: score, minFaceArea: area) }, expected,
                           "\(score) \(area)")
            let unchecked = LargeFaceTileSkip(unchecked: score, area)
            XCTAssertEqual(swiftError { _ = try unchecked.kotlin() }, expected, "library, \(score) \(area)")
        }
        XCTAssertEqual(try LargeFaceTileSkip(minScore: 0.7).minFaceArea, 0.30)
    }

    func testFileOptionsBoundsMatchTheLibrary() {
        let rows: [(Int, Int, Int, Int, String?)] = [
            (3_500, 0, 25_000_000, 90, nil), (0, 64, 13_000_000, 1, nil), (9_000, 0, 100_000_000, 100, nil),
            (3_499, 0, 25_000_000, 90, "maxLongSide"), (1, 0, 25_000_000, 90, "maxLongSide"),
            (3_500, 63, 25_000_000, 90, "maxOutputLongSide"),
            (3_500, 0, 12_999_999, 90, "maxDecodedPixels"), (3_500, 0, 100_000_001, 90, "maxDecodedPixels"),
            (3_500, 0, 25_000_000, 0, "quality"), (3_500, 0, 25_000_000, 101, "quality"),
        ]
        for (side, out, pixels, quality, parameter) in rows {
            let expected = parameter.map { FaceMaskError.invalidConfiguration(parameter: $0) }
            XCTAssertEqual(swiftError {
                _ = try FileOptions(maxLongSide: side, maxOutputLongSide: out, maxDecodedPixels: pixels,
                                    format: .jpeg(quality: quality))
            }, expected)
            let unchecked = FileOptions(unchecked: side, out, pixels, .jpeg(quality: quality), .stripAll)
            XCTAssertEqual(swiftError { _ = try unchecked.kotlin() }, expected, "library, \(side) \(out) \(pixels)")
        }
        XCTAssertEqual(swiftError { _ = try FileOptions(metadata: .keepAllowlist()) },
                       .invalidConfiguration(parameter: "metadata"))
        XCTAssertNil(swiftError { _ = try FileOptions(metadata: .keepAllowlist(dateTime: true)) })
    }

    func testProfileHasNoDefaultHashAndChecksIt() {
        func make(_ sha: String, w: Int = 640, t: Float = 0.5) -> FaceMaskError? {
            swiftError { _ = try DetectorProfile(format: .yuNetLayout, inputWidth: w, inputHeight: 640,
                                                 scoreThreshold: t, expectedSHA256: sha) }
        }
        XCTAssertNil(make(Fixture.yunetSha256.uppercased()))
        XCTAssertEqual(make(String(Fixture.yunetSha256.dropLast())), .invalidConfiguration(parameter: "expectedSha256"))
        XCTAssertEqual(make(String(repeating: "g", count: 64)), .invalidConfiguration(parameter: "expectedSha256"))
        XCTAssertEqual(make(Fixture.yunetSha256, w: 650), .invalidConfiguration(parameter: "inputWidth"))
        XCTAssertEqual(make(Fixture.yunetSha256, t: 1), .invalidConfiguration(parameter: "scoreThreshold"))
        XCTAssertEqual(try? DetectorProfile(format: .yuNetLayout, inputWidth: 640, inputHeight: 640,
                                            scoreThreshold: 0.5, expectedSHA256: Fixture.yunetSha256.uppercased())
            .expectedSHA256, Fixture.yunetSha256)
    }

    func testColourIsOpaqueByConstruction() throws {
        XCTAssertEqual(MaskColor.neutralGray.argb, Int32(bitPattern: 0xFF7F_7F7F))
        XCTAssertEqual(MaskColor(red: 1, green: 2, blue: 3).argb, Int32(bitPattern: 0xFF01_0203))
        let k = try MaskingConfiguration(color: MaskColor(red: 1, green: 2, blue: 3)).kotlin()
        XCTAssertEqual(k.color, Int32(bitPattern: 0xFF01_0203))
        XCTAssertEqual(MaskingConfiguration.default, try MaskingConfiguration())
        XCTAssertEqual(FileOptions.default, try FileOptions())
        XCTAssertEqual(FaceMaskerConfiguration.default, try FaceMaskerConfiguration())
    }

    /// ADR 0011 decision 4: the facade never runs a bridge it does not know.
    func testRegistrationAndVersionRule() {
        var calls = 0
        XCTAssertTrue(Runtime.decide(register: { calls += 1; return true },
                                     libraryVersion: Runtime.expectedLibraryVersion))
        XCTAssertFalse(Runtime.decide(register: { calls += 1; return false },
                                      libraryVersion: Runtime.expectedLibraryVersion), "another factory first")
        XCTAssertFalse(Runtime.decide(register: { calls += 1; return true }, libraryVersion: "0.0.0"))
        XCTAssertEqual(calls, 2, "no registration for a library of another version")
    }
}
