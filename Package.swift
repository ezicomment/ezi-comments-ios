// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EziComments",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "EziComments", targets: ["EziComments"]),
    ],
    targets: [
        .target(
            name: "EziComments",
            resources: [
                .copy("Resources/PrivacyInfo.xcprivacy"),
                .process("Resources/GoogleSignIn.xcassets"),
            ]
        ),
    ]
)
