// swift-tools-version: 6.2
import PackageDescription

let libraries: [(name: String, dependencies: [String])] = [
    ("MFCCore", []),
    ("IPPKit", ["MFCCore"]),
    ("PJLKit", ["MFCCore"]),
    ("DocumentKit", ["MFCCore"]),
    ("LocalScanKit", ["MFCCore"]),
    ("SetupKit", ["MFCCore", "IPPKit"]),
    ("ScanFeature", ["MFCCore"]),
    ("PrinterFeature", ["MFCCore"]),
    ("SetupFeature", ["MFCCore", "SetupKit", "IPPKit"]),
]

var targets: [Target] = []

for (name, dependencies) in libraries {
    targets.append(.target(name: name, dependencies: dependencies.map { Target.Dependency.target(name: $0) }))
    targets.append(
        .testTarget(
            name: "\(name)Tests",
            dependencies: [.target(name: name)] + dependencies.filter { $0 != name }.map { Target.Dependency.target(name: $0) }
        )
    )
}

targets.append(.executableTarget(name: "commandtobrpjl", dependencies: ["PJLKit"]))
targets.append(
    .executableTarget(
        name: "MFCDeskApp",
        dependencies: ["MFCCore", "IPPKit", "DocumentKit", "LocalScanKit", "SetupKit", "ScanFeature", "PrinterFeature", "SetupFeature"]
    )
)
targets.append(
    .testTarget(name: "MFCDeskAppTests", dependencies: ["MFCDeskApp", "MFCCore", "SetupFeature", "LocalScanKit"])
)

let package = Package(
    name: "MFCDesk",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "MFCDeskApp", targets: ["MFCDeskApp"]),
        .executable(name: "commandtobrpjl", targets: ["commandtobrpjl"]),
    ],
    targets: targets,
    swiftLanguageModes: [.v6]
)
