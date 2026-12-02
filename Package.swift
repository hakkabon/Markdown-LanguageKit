// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Markdown-LanguageKit",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "RenderedTextCore", targets: ["RenderedTextCore"]),
        .library(name: "MarkdownLanguage", targets: ["MarkdownLanguage"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.6.0"),
    ],
    targets: [
        .target(name: "RenderedTextCore"),
        .target(name: "MarkdownLanguage", dependencies: [
            "RenderedTextCore", .product(name: "Markdown", package: "swift-markdown"),
        ]),
        .testTarget(name: "MarkdownLanguageTests", dependencies: ["MarkdownLanguage", "RenderedTextCore"]),
    ])
