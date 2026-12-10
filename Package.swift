// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Markdown-LanguageKit",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "RenderedTextCore", targets: ["RenderedTextCore"]),
        .library(name: "MarkdownLanguage", targets: ["MarkdownLanguage"]),
        .library(name: "MarkdownLanguageTooling", targets: ["MarkdownLanguageTooling"]),
        .executable(name: "markdown-language-server", targets: ["MarkdownLanguageServerCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hakkabon/YAML-LanguageKit.git", .upToNextMinor(from: "0.1.0")),
        .package(url: "https://github.com/hakkabon/Language-Tooling.git", .upToNextMinor(from: "0.10.7")),
        .package(url: "https://github.com/hakkabon/Incremental-Parsing.git", .upToNextMinor(from: "0.33.0")),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.6.0"),
    ],
    targets: [
        .target(name: "RenderedTextCore"),
        .target(name: "MarkdownLanguageTooling", dependencies: ["MarkdownLanguage",
            .product(name: "YAMLMetadata", package: "YAML-LanguageKit"),
            .product(name: "LanguageTooling", package: "Language-Tooling"),
            .product(name: "IncrementalParsing", package: "Incremental-Parsing")]),
        .executableTarget(name: "MarkdownLanguageServerCLI", dependencies: ["MarkdownLanguageTooling",
            .product(name: "LanguageToolingLSP", package: "Language-Tooling")]),
        .testTarget(name: "MarkdownLanguageToolingTests", dependencies: ["MarkdownLanguageTooling",
            .product(name: "LanguageToolingLSP", package: "Language-Tooling"),
            .product(name: "IncrementalParsing", package: "Incremental-Parsing")]),
        .target(name: "MarkdownLanguage", dependencies: [
            "RenderedTextCore", .product(name: "Markdown", package: "swift-markdown"),
        ]),
        .testTarget(name: "MarkdownLanguageTests", dependencies: ["MarkdownLanguage", "RenderedTextCore"]),
    ])
