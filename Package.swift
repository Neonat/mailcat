// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mail-sorter",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "mail-sorter", targets: ["MailSorter"])],
    targets: [
        .executableTarget(name: "MailSorter", path: "Sources/MailSorter"),
        .testTarget(name: "MailSorterTests", dependencies: ["MailSorter"])
    ],
    swiftLanguageModes: [.v5]
)
