// swift-tools-version: 6.0
import PackageDescription

// Strongroom's core: no interface code. Crypto primitives, the Cryptomator vault format 8 and a
// file-system-like interface over an unlocked vault (list, read range, write, move, delete), so a
// Finder location (File Provider) can sit on top of it later without a rewrite.
let package = Package(
    name: "StrongroomCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "StrongroomCrypto", targets: ["StrongroomCrypto"]),
        .library(name: "StrongroomVault", targets: ["StrongroomVault"]),
    ],
    targets: [
        // scrypt (RFC 7914) in plain C: Apple's frameworks have no scrypt.
        .target(name: "CScrypt", cSettings: [.unsafeFlags(["-O3"])]),
        .target(name: "StrongroomCrypto", dependencies: ["CScrypt"]),
        .target(name: "StrongroomVault", dependencies: ["StrongroomCrypto"]),
        .testTarget(
            name: "StrongroomCoreTests",
            dependencies: ["StrongroomCrypto", "StrongroomVault"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
