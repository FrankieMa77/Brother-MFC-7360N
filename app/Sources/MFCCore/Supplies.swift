import Foundation

public enum SupplyPart: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case toner, drum
}

public struct SupplyModel: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var part: SupplyPart
    public var ratedPages: Int

    public init(id: String, part: SupplyPart, ratedPages: Int) {
        self.id = id
        self.part = part
        self.ratedPages = ratedPages
    }
}

public enum SupplyCatalog {
    public static let models: [SupplyModel] = [
        SupplyModel(id: "TN-2210", part: .toner, ratedPages: 1200),
        SupplyModel(id: "TN-2220", part: .toner, ratedPages: 2600),
        SupplyModel(id: "DR-2200", part: .drum, ratedPages: 12000),
    ]

    public static let maxPage = 10_000_000

    public static func model(id: String) -> SupplyModel? {
        models.first { $0.id == id }
    }

    public static func models(for part: SupplyPart) -> [SupplyModel] {
        models.filter { $0.part == part }
    }
}

public struct SupplyRecord: Codable, Sendable, Equatable {
    public var part: SupplyPart
    public var modelID: String
    public var installedAtPage: Int
    public var installedAt: Date

    public init(part: SupplyPart, modelID: String, installedAtPage: Int, installedAt: Date) {
        self.part = part
        self.modelID = modelID
        self.installedAtPage = installedAtPage
        self.installedAt = installedAt
    }
}

public struct SupplyEstimate: Sendable, Equatable {
    public static let lowThreshold = 0.1

    public var part: SupplyPart
    public var modelID: String
    public var ratedPages: Int
    public var remainingPages: Int
    public var fraction: Double

    public init(part: SupplyPart, modelID: String, ratedPages: Int, remainingPages: Int, fraction: Double) {
        self.part = part
        self.modelID = modelID
        self.ratedPages = ratedPages
        self.remainingPages = remainingPages
        self.fraction = fraction
    }

    public var isLow: Bool { fraction < SupplyEstimate.lowThreshold }
}

public struct SuppliesState: Codable, Sendable, Equatable {
    public var records: [SupplyRecord]

    public init(records: [SupplyRecord] = []) {
        self.records = records
    }

    public func latest(part: SupplyPart) -> SupplyRecord? {
        records.last { $0.part == part }
    }

    public func estimate(part: SupplyPart, currentPages: Int) -> SupplyEstimate? {
        guard let record = latest(part: part), let model = SupplyCatalog.model(id: record.modelID), model.part == part,
              model.ratedPages > 0 else { return nil }
        let used = max(0, currentPages - record.installedAtPage)
        let remaining = max(0, model.ratedPages - used)
        return SupplyEstimate(part: part, modelID: model.id, ratedPages: model.ratedPages, remainingPages: remaining,
                              fraction: Double(remaining) / Double(model.ratedPages))
    }
}
