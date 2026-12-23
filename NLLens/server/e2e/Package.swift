// swift-tools-version: 6.0
import PackageDescription

// The app's own code against the server's own code, with real signatures.
// Apart from the app's package so that swift-crypto is never part of the app:
// on an iPhone, CryptoKit and the Secure Enclave do this work.
//
//   ./run.sh
let package = Package(
    name: "e2e",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "NLLensCore", path: "../.."),
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "3.12.3"),
    ],
    targets: [
        .executableTarget(
            name: "e2e",
            dependencies: [
                .product(name: "NLLensCore", package: "NLLensCore"),
                .product(name: "Crypto", package: "swift-crypto"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
