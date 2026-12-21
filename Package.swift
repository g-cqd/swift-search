// swift-tools-version: 6.4
import PackageDescription

let strictSwiftSettings: [SwiftSetting] = [
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .strictMemorySafety(),
]

let package = Package(
    name: "swift-search",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SwiftSearch", targets: ["SwiftSearch"]),
        .library(name: "SwiftSearchLSP", targets: ["SwiftSearchLSP"]),
        .library(name: "SwiftSearchMCP", targets: ["SwiftSearchMCP"]),
        .executable(name: "swift-search", targets: ["swift-search"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "604.0.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2"),
        .package(
            url: "https://github.com/g-cqd/AnalyzerKit.git", revision: "114dee7636bc44b45cecabaf2dd0b7f8a6c074ac"),
        .package(url: "https://github.com/g-cqd/Aemi.git", from: "0.1.14"),
        .package(url: "https://github.com/g-cqd/AemiLSP.git", from: "0.1.5"),
        .package(url: "https://github.com/g-cqd/AemiJSON.git", from: "0.2.12"),
        .package(
            url: "https://github.com/g-cqd/AemiMCP.git", from: "0.1.7",
            traits: []),
        .package(url: "https://github.com/g-cqd/AemiRegex.git", from: "0.1.2"),
        .package(url: "https://github.com/g-cqd/AemiSearch.git", from: "0.2.6"),
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.2", traits: []),
        .package(url: "https://github.com/apple/swift-system.git", from: "1.5.0"),
        .package(
            url: "https://github.com/swiftlang/indexstore-db.git", revision: "0390867818c28241af4650eb4ef29af5669335a3"),
    ],
    targets: [
        .target(
            name: "SwiftSearch",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SourceCorpus", package: "AnalyzerKit"),
                .product(name: "CorpusScan", package: "AnalyzerKit"),
                .product(name: "ControlFlow", package: "AnalyzerKit"),
                .product(name: "SymbolFacts", package: "AnalyzerKit"),
                .product(name: "ProjectModel", package: "AnalyzerKit"),
                .product(name: "IndexStoreSupport", package: "AnalyzerKit"),
                .product(name: "ReportSupport", package: "AnalyzerKit"),
                .product(name: "AemiRegex", package: "AemiRegex"),
                .product(name: "AemiSearch", package: "AemiSearch"),
                .product(name: "AemiText", package: "Aemi"),
                .product(name: "IndexStoreDB", package: "indexstore-db", condition: .when(platforms: [.macOS])),
            ],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "SwiftSearchLSP",
            dependencies: [
                .product(name: "AemiLSP", package: "AemiLSP"),
                "SwiftSearch",
                .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AemiJSONRPC", package: "AemiJSON"),
                .product(name: "IndexStoreSupport", package: "AnalyzerKit"),
                .product(name: "SourceCorpus", package: "AnalyzerKit"),
                .product(name: "Subprocess", package: "swift-subprocess"),
            ],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "SwiftSearchMCP",
            dependencies: [
                "SwiftSearch", "SwiftSearchLSP",
                .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AemiJSONRPC", package: "AemiJSON"),
                .product(name: "AemiMCP", package: "AemiMCP"),
                .product(name: "ProjectModel", package: "AnalyzerKit"),
                .product(name: "ReportSupport", package: "AnalyzerKit"),
                .product(name: "AemiIO", package: "Aemi"),
                .product(name: "AemiRuntime", package: "Aemi"),
                .product(name: "SymbolFacts", package: "AnalyzerKit"),
                .product(name: "SystemPackage", package: "swift-system", condition: .when(platforms: [.linux])),
            ],
            swiftSettings: strictSwiftSettings
        ),
        .executableTarget(
            name: "swift-search",
            dependencies: [
                "SwiftSearch", "SwiftSearchLSP", "SwiftSearchMCP",
                .product(name: "AnalyzerCLI", package: "AnalyzerKit"),
                .product(name: "CorpusScan", package: "AnalyzerKit"),
                .product(name: "ProjectModel", package: "AnalyzerKit"),
                .product(name: "ReportSupport", package: "AnalyzerKit"),
                .product(name: "SourceCorpus", package: "AnalyzerKit"),
                .product(name: "SymbolFacts", package: "AnalyzerKit"),
                .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "SystemPackage", package: "swift-system", condition: .when(platforms: [.linux])),
            ],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "SwiftSearchTests",
            dependencies: [
                "SwiftSearch", .product(name: "ReportSupport", package: "AnalyzerKit"),
                .product(name: "SymbolFacts", package: "AnalyzerKit"),
            ],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "SwiftSearchLSPTests",
            dependencies: [
                "SwiftSearchLSP", .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AemiJSONRPC", package: "AemiJSON"),
                .product(name: "IndexStoreSupport", package: "AnalyzerKit"),
            ],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "SwiftSearchMCPTests",
            dependencies: [
                "SwiftSearchMCP", "SwiftSearch", "SwiftSearchLSP", .product(name: "AemiJSON", package: "AemiJSON"),
            ],
            swiftSettings: strictSwiftSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)

let aemiLockTargets: Set<String> = ["SwiftSearchLSP", "SwiftSearchLSPTests", "SwiftSearchMCP"]
for target in package.targets where aemiLockTargets.contains(target.name) {
    let hasKernel = target.dependencies.contains {
        if case .productItem(name: "AemiKernel", _, _, _) = $0 { return true }
        if case .productItem(name: "Aemi", _, _, _) = $0 { return true }
        return false
    }
    if !hasKernel {
        target.dependencies.append(.product(name: "AemiKernel", package: "Aemi"))
    }
}
