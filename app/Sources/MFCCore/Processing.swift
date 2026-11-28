import Foundation

public struct Adjustments: Codable, Sendable, Equatable {
    public var brightness: Double
    public var contrast: Double
    public var threshold: Double?
    public var rotation: Int
    public var crop: ScanRegion?
    public var autoCrop: Bool
    public var deskew: Bool
    public var gamma: Double

    public static let identity = Adjustments()

    public init(brightness: Double = 0, contrast: Double = 1, threshold: Double? = nil, rotation: Int = 0,
                crop: ScanRegion? = nil, autoCrop: Bool = false, deskew: Bool = false, gamma: Double = 1) {
        self.brightness = brightness
        self.contrast = contrast
        self.threshold = threshold
        self.rotation = rotation
        self.crop = crop
        self.autoCrop = autoCrop
        self.deskew = deskew
        self.gamma = gamma
    }

    private enum CodingKeys: String, CodingKey {
        case brightness, contrast, threshold, rotation, crop, autoCrop, deskew, gamma
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        brightness = try container.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try container.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
        threshold = try container.decodeIfPresent(Double.self, forKey: .threshold)
        rotation = try container.decodeIfPresent(Int.self, forKey: .rotation) ?? 0
        crop = try container.decodeIfPresent(ScanRegion.self, forKey: .crop)
        autoCrop = try container.decodeIfPresent(Bool.self, forKey: .autoCrop) ?? false
        deskew = try container.decodeIfPresent(Bool.self, forKey: .deskew) ?? false
        gamma = try container.decodeIfPresent(Double.self, forKey: .gamma) ?? 1
    }

    public var isIdentity: Bool { self == .identity }
}

public struct DocumentOptions: Codable, Sendable, Equatable {
    public static let defaultLanguages = ["ru-RU", "pl-PL", "en-US"]

    public var searchable: Bool
    public var languages: [String]
    public var jpegQuality: Double

    public init(searchable: Bool = false, languages: [String] = DocumentOptions.defaultLanguages, jpegQuality: Double = 0.9) {
        self.searchable = searchable
        self.languages = languages
        self.jpegQuality = jpegQuality
    }
}

public struct ProcessedPage: Sendable, Equatable {
    public var data: Data
    public var format: TransferFormat
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var dpi: Int
    public var color: ScanColor
    public var isUnmodifiedJPEG: Bool

    public init(data: Data, format: TransferFormat, pixelWidth: Int, pixelHeight: Int, dpi: Int, color: ScanColor,
                isUnmodifiedJPEG: Bool = false) {
        self.data = data
        self.format = format
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.dpi = dpi
        self.color = color
        self.isUnmodifiedJPEG = isUnmodifiedJPEG
    }
}

public struct CopySettings: Codable, Sendable, Equatable {
    public static let copiesRange = 1...20

    public var copies: Int
    public var source: ScanSource
    public var lighten: Double
    public var resolution: Int

    public init(copies: Int = 1, source: ScanSource = .platen, lighten: Double = 0, resolution: Int = 300) {
        self.copies = min(max(copies, CopySettings.copiesRange.lowerBound), CopySettings.copiesRange.upperBound)
        self.source = source
        self.lighten = min(max(lighten, 0), 1)
        self.resolution = resolution
    }

    private enum CodingKeys: String, CodingKey {
        case copies, source, lighten, resolution
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            copies: try container.decodeIfPresent(Int.self, forKey: .copies) ?? 1,
            source: try container.decodeIfPresent(ScanSource.self, forKey: .source) ?? .platen,
            lighten: try container.decodeIfPresent(Double.self, forKey: .lighten) ?? 0,
            resolution: try container.decodeIfPresent(Int.self, forKey: .resolution) ?? 300
        )
    }
}
