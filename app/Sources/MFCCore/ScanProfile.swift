import Foundation

public enum PaperSize: String, Codable, Sendable, Equatable, CaseIterable {
    case a4, a5, letter, fullBed

    public var size: (width: Int, height: Int)? {
        switch self {
        case .a4: (2480, 3508)
        case .a5: (1748, 2480)
        case .letter: (2550, 3300)
        case .fullBed: nil
        }
    }

    public func region(clampedTo capabilities: SourceCapabilities) -> ScanRegion? {
        guard let size else { return nil }
        let width = min(size.width, capabilities.maxWidth)
        let height = min(size.height, capabilities.maxHeight)
        return ScanRegion(x: 0, y: 0, width: width, height: height)
    }
}

public struct ScanProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var nameKey: String?
    public var isBuiltIn: Bool
    public var source: ScanSource
    public var color: ScanColor
    public var resolution: Int
    public var paper: PaperSize
    public var transfer: TransferFormat
    public var output: OutputFormat
    public var adjustments: Adjustments
    public var document: DocumentOptions
    public var nameTemplate: String
    public var destinationPath: String?
    public var skipBlankPages: Bool

    public init(id: String = UUID().uuidString, name: String, nameKey: String? = nil, isBuiltIn: Bool = false,
                source: ScanSource = .platen, color: ScanColor = .gray, resolution: Int = 300,
                paper: PaperSize = .a4, transfer: TransferFormat = .jpeg, output: OutputFormat = .pdf,
                adjustments: Adjustments = .identity, document: DocumentOptions = DocumentOptions(),
                nameTemplate: String = NameTemplate.defaultPattern, destinationPath: String? = nil,
                skipBlankPages: Bool = false) {
        self.id = id
        self.name = name
        self.nameKey = nameKey
        self.isBuiltIn = isBuiltIn
        self.source = source
        self.color = color
        self.resolution = resolution
        self.paper = paper
        self.transfer = transfer
        self.output = output
        self.adjustments = adjustments
        self.document = document
        self.nameTemplate = nameTemplate
        self.destinationPath = destinationPath
        self.skipBlankPages = skipBlankPages
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, nameKey, isBuiltIn, source, color, resolution, paper, transfer, output, adjustments, document
        case nameTemplate, destinationPath, skipBlankPages
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        nameKey = try container.decodeIfPresent(String.self, forKey: .nameKey)
        isBuiltIn = try container.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        source = try container.decodeIfPresent(ScanSource.self, forKey: .source) ?? .platen
        color = try container.decodeIfPresent(ScanColor.self, forKey: .color) ?? .gray
        resolution = try container.decodeIfPresent(Int.self, forKey: .resolution) ?? 300
        paper = try container.decodeIfPresent(PaperSize.self, forKey: .paper) ?? .a4
        transfer = try container.decodeIfPresent(TransferFormat.self, forKey: .transfer) ?? .jpeg
        output = try container.decodeIfPresent(OutputFormat.self, forKey: .output) ?? .pdf
        adjustments = try container.decodeIfPresent(Adjustments.self, forKey: .adjustments) ?? .identity
        document = try container.decodeIfPresent(DocumentOptions.self, forKey: .document) ?? DocumentOptions()
        nameTemplate = try container.decodeIfPresent(String.self, forKey: .nameTemplate) ?? NameTemplate.defaultPattern
        destinationPath = try container.decodeIfPresent(String.self, forKey: .destinationPath)
        skipBlankPages = try container.decodeIfPresent(Bool.self, forKey: .skipBlankPages) ?? false
    }

    public func request(capabilities: SourceCapabilities? = nil) -> ScanRequest {
        let region = capabilities.flatMap { paper.region(clampedTo: $0) }
            ?? paper.size.map { ScanRegion(x: 0, y: 0, width: $0.width, height: $0.height) }
        return ScanRequest(source: source, color: color, resolution: resolution, region: region, format: transfer)
    }

    public static let defaultDestination = "~/Documents/Scans"

    public var destinationURL: URL {
        let path = (destinationPath ?? ScanProfile.defaultDestination) as NSString
        return URL(fileURLWithPath: path.expandingTildeInPath, isDirectory: true)
    }

    public static let documentID = "builtin.document"
    public static let textID = "builtin.text"
    public static let colorDocumentID = "builtin.color-document"
    public static let photoID = "builtin.photo"

    public static let builtIn: [ScanProfile] = [
        ScanProfile(id: documentID, name: "Document", nameKey: "profile.document", isBuiltIn: true,
                    color: .gray, resolution: 300, output: .pdf,
                    document: DocumentOptions(searchable: true)),
        ScanProfile(id: textID, name: "Text B/W", nameKey: "profile.text", isBuiltIn: true,
                    color: .gray, resolution: 300, output: .pdf,
                    adjustments: Adjustments(threshold: 0.5)),
        ScanProfile(id: colorDocumentID, name: "Color document", nameKey: "profile.colorDocument", isBuiltIn: true,
                    color: .color, resolution: 200, output: .pdf),
        ScanProfile(id: photoID, name: "Photo", nameKey: "profile.photo", isBuiltIn: true,
                    color: .color, resolution: 600, paper: .fullBed, output: .jpeg),
    ]
}
