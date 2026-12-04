// SPDX-License-Identifier: Apache-2.0
internal import FaceBlurCore
import Foundation

// Masking and file-mode configuration (ADR 0002 decision 10, ADR 0011 decision 2). Every range is checked in Swift
// first and again by the library; a value outside its range throws `invalidConfiguration` with the library's
// parameter name. Opaque styles only: there is no blur, pixelation or transparency anywhere.

/// How a mask is filled. Every style is opaque.
public enum MaskStyle: Sendable, Hashable, CaseIterable { case gradientOval, smoothFill, solid }

/// The outline of a mask.
public enum MaskShape: Sendable, Hashable, CaseIterable { case ellipse, rectangle }

/// A mask colour. It has no alpha component, so a mask is opaque by construction.
public struct MaskColor: Sendable, Hashable {
    public var red: UInt8, green: UInt8, blue: UInt8
    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// (127, 127, 127), the default.
    public static let neutralGray = MaskColor(red: 127, green: 127, blue: 127)

    /// The library's ARGB form: `0xFF000000 | r << 16 | g << 8 | b`.
    var argb: Int32 {
        Int32(bitPattern: 0xFF00_0000 | UInt32(red) << 16 | UInt32(green) << 8 | UInt32(blue))
    }
}

/// How masks are drawn. Masks are 1.6 times the box width and 1.8 times its height by default (up to 3.0); they can be
/// made smaller than the default down to 1.2 × 1.2. Below the default 1.6 × 1.8 a mask can leave forehead, chin, ears
/// or hair visible. At 1.2 × 1.2 an `.ellipse` leaves the corners of the detected face box uncovered; a `.rectangle`
/// covers the whole box. Lower the expansion only after checking your photos with faceblur-eval; detected faces get the
/// larger of this and the profile's `minMaskExpandX`/`minMaskExpandY`, so those must be lowered as well. The feather
/// grows outward only. A `.rectangle` can have rounded corners (`cornerRadius`, since 0.1.3).
public struct MaskingConfiguration: Sendable, Hashable {
    public static let `default` = MaskingConfiguration(
        unchecked: .gradientOval, .ellipse, defaultExpandX, defaultExpandY, 0.10, .neutralGray, 0)
    static let defaultExpandX: Float = 1.6
    static let defaultExpandY: Float = 1.8
    /// The smallest expansion (0.1.3), both shapes and the profile minimum.
    static let minExpand: Float = 1.2
    static let maxExpand: Float = 3.0
    static let maxFeather: Float = 0.5
    static let maxCornerRadius: Float = 1

    public let style: MaskStyle
    public let shape: MaskShape
    /// Default 1.6; range 1.2 ... 3.0.
    public let expandX: Float
    /// Default 1.8; range 1.2 ... 3.0.
    public let expandY: Float
    /// Default 0.10; range 0 ... 0.5 (outward only).
    public let feather: Float
    public let color: MaskColor
    /// Rounds the corners of `.rectangle` masks: the corner radius as a fraction of the mask's shorter half-side,
    /// default 0 (square corners); range 0 ... 1. The library reduces the radius of a mask where needed so that the
    /// corner never cuts into the detected face box; the mask never covers less than `.ellipse` with the same expansion.
    /// Ignored for `.ellipse` (kept as given, drawn as 0). A given -0 is stored as 0. Since 0.1.3.
    public let cornerRadius: Float

    /// - Throws: ``FaceMaskError/invalidConfiguration(parameter:)`` for a value outside its range.
    public init(style: MaskStyle = .gradientOval, shape: MaskShape = .ellipse,
                expandX: Float = 1.6, expandY: Float = 1.8, feather: Float = 0.10,
                color: MaskColor = .neutralGray, cornerRadius: Float = 0) throws(FaceMaskError) {
        try Check.range("expandX", expandX, Self.minExpand, Self.maxExpand)
        try Check.range("expandY", expandY, Self.minExpand, Self.maxExpand)
        try Check.range("feather", feather, 0, Self.maxFeather)
        try Check.range("cornerRadius", cornerRadius, 0, Self.maxCornerRadius)
        self.init(unchecked: style, shape, expandX, expandY, feather, color, cornerRadius)
        _ = try kotlin()
    }

    init(unchecked style: MaskStyle, _ shape: MaskShape, _ expandX: Float, _ expandY: Float, _ feather: Float,
         _ color: MaskColor, _ cornerRadius: Float) {
        self.style = style
        self.shape = shape
        self.expandX = expandX
        self.expandY = expandY
        self.feather = feather
        self.color = color
        // -0 is stored as 0, as in the library.
        self.cornerRadius = cornerRadius == 0 ? 0 : cornerRadius
    }

    func kotlin() throws(FaceMaskError) -> MaskingConfig {
        try kotlinCall {
            try MaskingConfig(style: style.kotlin, shape: shape.kotlin, expandX: expandX, expandY: expandY,
                              feather: feather, color: color.argb, cornerRadius: cornerRadius)
        }
    }

    init(_ k: MaskingConfig) {
        let argb = UInt32(bitPattern: k.color)
        self.init(unchecked: MaskStyle(k.style), MaskShape(k.shape), k.expandX, k.expandY, k.feather,
                  MaskColor(red: UInt8(truncatingIfNeeded: argb >> 16), green: UInt8(truncatingIfNeeded: argb >> 8),
                            blue: UInt8(truncatingIfNeeded: argb)),
                  k.cornerRadius)
    }
}

/// Opt-in, **weakens protection**: skip the tile passes of a photo when its whole-photo pass finds one large face
/// (``FaceMaskerConfiguration/largeFaceTileSkip``; off by default).
///
/// When one box of the whole-photo pass has a score of at least `minScore` and, clipped to the image, covers at least
/// `minFaceArea` of the image area, no tile pass runs: the call is faster for close portraits, and `timings.passes` is
/// 1.
///
/// What is lost: when it triggers, only the whole-photo pass runs, so smaller faces (for example people in the
/// background) that only the tile passes would find stay unmasked. At a 3,500 px working size and a 640 px model input
/// the whole-photo pass finds faces of about 55 to 88 px or more, if the detector needs faces of 10 to 16 px at its
/// input (an estimate: 10 to 16 px x 3,500 / 640); a model that needs larger faces needs more. A false large face with a high score also turns the tile passes off. Every result says
/// when the tile passes were skipped (`tilePassesSkipped` on ``Detection``, ``MaskResult`` and ``FileResult``, and the
/// warning `TILES_SKIPPED_LARGE_FACE`): show it to the user.
///
/// The trigger uses the box's own score; it does not move with the profile's `scoreThreshold`, so a lower threshold
/// still never removes or shrinks a mask. A photo that fits the model input is not affected.
public struct LargeFaceTileSkip: Sendable, Hashable {
    static let minimumFaceArea: Float = 0.25

    /// The smallest score of the large face: above 0, below 1, and at least the profile's `scoreThreshold` (checked
    /// when the ``FaceMasker`` is created). Required: there is no default.
    public let minScore: Float
    /// The smallest area of the large face's box, clipped to the image, as a fraction of the image area: 0.25 ... 1.0
    /// (default 0.30).
    public let minFaceArea: Float

    /// - Throws: ``FaceMaskError/invalidConfiguration(parameter:)`` (`minScore`, `minFaceArea`) for a value outside its
    ///   range. Creating a ``FaceMasker`` throws `invalidConfiguration(parameter: "minScore")` when `minScore` is below
    ///   the profile's `scoreThreshold`.
    public init(minScore: Float, minFaceArea: Float = 0.30) throws(FaceMaskError) {
        guard minScore > 0 && minScore < 1 else { throw .invalidConfiguration(parameter: "minScore") }
        try Check.range("minFaceArea", minFaceArea, Self.minimumFaceArea, 1)
        self.init(unchecked: minScore, minFaceArea)
        _ = try kotlin()
    }

    init(unchecked minScore: Float, _ minFaceArea: Float) {
        self.minScore = minScore
        self.minFaceArea = minFaceArea
    }

    func kotlin() throws(FaceMaskError) -> FaceBlurCore.LargeFaceTileSkip {
        try kotlinCall { try FaceBlurCore.LargeFaceTileSkip(minScore: minScore, minFaceArea: minFaceArea) }
    }
}

/// Configuration of a ``FaceMasker``.
public struct FaceMaskerConfiguration: Sendable, Hashable {
    public static let `default` = FaceMaskerConfiguration(unchecked: .default, 0)
    public let masking: MaskingConfiguration
    /// Threads of the ONNX Runtime; default 0 (automatic), range 0 ... 4.
    public let onnxThreads: Int
    /// Opt-in, **weakens protection**: skip the tile passes when the whole-photo pass finds one large face (see
    /// ``LargeFaceTileSkip`` for what is lost); `nil` (off) by default. When it triggers, faces that only the tile
    /// passes would find, such as people in the background, stay unmasked; every result reports it, so show it to the
    /// user.
    public let largeFaceTileSkip: LargeFaceTileSkip?

    /// - Throws: ``FaceMaskError/invalidConfiguration(parameter:)`` for a value outside its range.
    public init(masking: MaskingConfiguration = .default, onnxThreads: Int = 0,
                largeFaceTileSkip: LargeFaceTileSkip? = nil) throws(FaceMaskError) {
        guard (0...4).contains(onnxThreads) else { throw .invalidConfiguration(parameter: "onnxThreads") }
        self.init(unchecked: masking, onnxThreads, largeFaceTileSkip)
        _ = try kotlin()
    }

    init(unchecked masking: MaskingConfiguration, _ onnxThreads: Int, _ largeFaceTileSkip: LargeFaceTileSkip? = nil) {
        self.masking = masking
        self.onnxThreads = onnxThreads
        self.largeFaceTileSkip = largeFaceTileSkip
    }

    func kotlin() throws(FaceMaskError) -> FaceMaskerConfig {
        let m = try masking.kotlin()
        let skip = try largeFaceTileSkip?.kotlin()
        return try kotlinCall {
            try FaceMaskerConfig(masking: m, onnxThreads: Int32(clamping: onnxThreads), largeFaceTileSkip: skip)
        }
    }
}

/// The output format of file mode. JPEG only.
public enum OutputFormat: Sendable, Hashable {
    /// Quality 1 ... 100; the default is 90.
    case jpeg(quality: Int)
}

/// Which metadata of the source is kept in the output.
public enum MetadataPolicy: Sendable, Hashable {
    /// Remove all metadata (the default).
    case stripAll
    /// Keep only the named groups. An opt-in: GPS, date and time and camera data can identify a person or a place.
    case keepAllowlist(gps: Bool = false, dateTime: Bool = false, camera: Bool = false)
}

/// Options of file mode (ADR 0005).
public struct FileOptions: Sendable, Hashable {
    public static let `default` = FileOptions(unchecked: 3_500, 0, 25_000_000, .jpeg(quality: 90), .stripAll)
    /// Default 3,500; 0 (source size) or at least 3,500 (the detection floor).
    public let maxLongSide: Int
    /// Default 0 (output = working size); 0 or at least 64.
    public let maxOutputLongSide: Int
    /// Default 25,000,000; the limit on the decoded working image.
    public let maxDecodedPixels: Int
    /// Default `.jpeg(quality: 90)`.
    public let format: OutputFormat
    /// Default `.stripAll`.
    public let metadata: MetadataPolicy

    /// - Throws: ``FaceMaskError/invalidConfiguration(parameter:)`` for a value outside its range.
    public init(maxLongSide: Int = 3_500, maxOutputLongSide: Int = 0, maxDecodedPixels: Int = 25_000_000,
                format: OutputFormat = .jpeg(quality: 90), metadata: MetadataPolicy = .stripAll) throws(FaceMaskError) {
        guard maxLongSide == 0 || (3_500...Int(Int32.max)).contains(maxLongSide) else {
            throw .invalidConfiguration(parameter: "maxLongSide")
        }
        guard maxOutputLongSide == 0 || (64...Int(Int32.max)).contains(maxOutputLongSide) else {
            throw .invalidConfiguration(parameter: "maxOutputLongSide")
        }
        guard (13_000_000...100_000_000).contains(maxDecodedPixels) else {
            throw .invalidConfiguration(parameter: "maxDecodedPixels")
        }
        if case let .jpeg(quality) = format, !(1...100).contains(quality) {
            throw .invalidConfiguration(parameter: "quality")
        }
        if case let .keepAllowlist(gps, dateTime, camera) = metadata, !(gps || dateTime || camera) {
            throw .invalidConfiguration(parameter: "metadata")
        }
        self.init(unchecked: maxLongSide, maxOutputLongSide, maxDecodedPixels, format, metadata)
        _ = try kotlin()
    }

    init(unchecked maxLongSide: Int, _ maxOutputLongSide: Int, _ maxDecodedPixels: Int, _ format: OutputFormat,
         _ metadata: MetadataPolicy) {
        self.maxLongSide = maxLongSide
        self.maxOutputLongSide = maxOutputLongSide
        self.maxDecodedPixels = maxDecodedPixels
        self.format = format
        self.metadata = metadata
    }

    func kotlin() throws(FaceMaskError) -> FaceBlurCore.FileOptions {
        try kotlinCall {
            let f: FaceBlurCore.OutputFormat
            switch format {
            case let .jpeg(quality): f = try FaceBlurCore.OutputFormat.Jpeg(quality: Int32(clamping: quality))
            }
            let m: FaceBlurCore.MetadataPolicy
            switch metadata {
            case .stripAll: m = FaceBlurCore.MetadataPolicy.StripAll.shared
            case let .keepAllowlist(gps, dateTime, camera):
                m = try FaceBlurCore.MetadataPolicy.KeepAllowlist(gps: gps, dateTime: dateTime, camera: camera)
            }
            return try FaceBlurCore.FileOptions(
                maxLongSide: Int32(clamping: maxLongSide), maxOutputLongSide: Int32(clamping: maxOutputLongSide),
                maxDecodedPixels: Int32(clamping: maxDecodedPixels), format: f, metadata: m)
        }
    }
}

/// Where file mode writes the masked JPEG.
public enum OutputTarget: Sendable, Hashable {
    /// A new file (file URLs only). With `replaceExisting: false` an existing file is an error.
    case newFile(URL, replaceExisting: Bool = false)
    /// Replace the source file atomically.
    case overwriteSource
}

/// Range checks shared by the configuration types.
enum Check {
    static func range(_ parameter: String, _ value: Float, _ min: Float, _ max: Float) throws(FaceMaskError) {
        guard value >= min && value <= max else { throw .invalidConfiguration(parameter: parameter) }
    }
}

// MARK: - Enum conversions

extension MaskStyle {
    var kotlin: FaceBlurCore.MaskStyle {
        switch self {
        case .gradientOval: .gradientOval
        case .smoothFill: .smoothFill
        case .solid: .solid
        }
    }

    init(_ k: FaceBlurCore.MaskStyle) {
        self = k == .solid ? .solid : k == .smoothFill ? .smoothFill : .gradientOval
    }
}

extension MaskShape {
    var kotlin: FaceBlurCore.MaskShape { self == .ellipse ? .ellipse : .rectangle }
    init(_ k: FaceBlurCore.MaskShape) { self = k == .rectangle ? .rectangle : .ellipse }
}
