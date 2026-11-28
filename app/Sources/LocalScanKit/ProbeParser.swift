import Foundation
import MFCCore

enum ProbeParser {
    private struct Area: Decodable {
        var width: Double
        var height: Double
    }

    private struct Probe: Decodable {
        var device: String
        var sources: [String]
        var modes: [String]
        var resolutions: [Int]
        var maxAreaMm: Area
    }

    static func unitsPerMillimeter() -> Double { 300.0 / 25.4 }

    static func maxAreaMm(from data: Data) -> (width: Double, height: Double)? {
        guard let probe = try? JSONDecoder().decode(Probe.self, from: data) else { return nil }
        return (probe.maxAreaMm.width, probe.maxAreaMm.height)
    }

    static func capabilities(from data: Data) -> ScannerCapabilities? {
        guard let probe = try? JSONDecoder().decode(Probe.self, from: data) else { return nil }
        let colors = probe.modes.compactMap { ScanColor(rawValue: $0.lowercased()) }
        var sources: [ScanSource: SourceCapabilities] = [:]
        for name in probe.sources {
            let lowered = name.lowercased()
            let source: ScanSource
            if lowered.contains("flatbed") {
                source = .platen
            } else if lowered.contains("adf") || lowered.contains("feeder") || lowered.contains("document") {
                source = .feeder
            } else {
                continue
            }
            sources[source] = SourceCapabilities(
                maxWidth: Int((probe.maxAreaMm.width * unitsPerMillimeter()).rounded()),
                maxHeight: Int((probe.maxAreaMm.height * unitsPerMillimeter()).rounded()),
                resolutions: probe.resolutions,
                colors: colors,
                formats: ["image/png"]
            )
        }
        guard !sources.isEmpty else { return nil }
        return ScannerCapabilities(makeAndModel: probe.device, sources: sources)
    }
}
