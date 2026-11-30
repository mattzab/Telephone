// swift-tools-version:6.0
//
//  Package.swift
//  Telephone
//
//  Swift Package Manager manifest used to build Telephone on Linux.
//  The macOS app is still built with Telephone.xcodeproj.
//

import PackageDescription

let approachable: [SwiftSetting] = [
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
    name: "Telephone",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "UseCases", targets: ["UseCases"]),
    ],
    targets: [
        .target(
            name: "Domain",
            path: "Domain",
            exclude: ["Info.plist", "SystemAudioDevicesTests.swift"],
            swiftSettings: approachable
        ),
        .target(
            name: "UseCases",
            dependencies: ["Domain"],
            path: "UseCases",
            exclude: ["Info.plist", "DayChangeEventTargetsTests.swift", "NormalizedLowercasedStringTests.swift"],
            swiftSettings: approachable
        ),
        .target(
            name: "DomainTestDoubles",
            dependencies: ["Domain"],
            path: "DomainTestDoubles",
            exclude: ["Info.plist", "DomainTestDoubles.h"],
            swiftSettings: approachable
        ),
        .target(
            name: "UseCasesTestDoubles",
            dependencies: ["UseCases", "Domain", "DomainTestDoubles"],
            path: "UseCasesTestDoubles",
            exclude: ["Info.plist", "UseCasesTestDoubles.h"],
            swiftSettings: approachable
        ),
        .testTarget(
            name: "DomainTests",
            dependencies: ["Domain", "DomainTestDoubles"],
            path: "DomainTests",
            exclude: ["Info.plist"],
            swiftSettings: approachable
        ),
        .testTarget(
            name: "UseCasesTests",
            dependencies: ["UseCases", "Domain", "DomainTestDoubles", "UseCasesTestDoubles"],
            path: "UseCasesTests",
            exclude: ["Info.plist"],
            swiftSettings: approachable
        ),
        // A few tests live next to the production sources in the Xcode project; these directories symlink to them.
        .testTarget(
            name: "DomainColocatedTests",
            dependencies: ["Domain", "DomainTestDoubles"],
            path: "Linux/Tests/DomainColocatedTests",
            swiftSettings: approachable
        ),
        .testTarget(
            name: "UseCasesColocatedTests",
            dependencies: ["UseCases", "Domain", "DomainTestDoubles", "UseCasesTestDoubles"],
            path: "Linux/Tests/UseCasesColocatedTests",
            swiftSettings: approachable
        ),
    ]
)

#if os(Linux)
// The Linux app: a C facade over PJSIP, a Swift SIP adapter implementing the use case protocols, and a GTK 4 GUI.
// Build PJSIP first with scripts/linux/build-pjsip.sh, or just run scripts/linux/build.sh.
let linuxSwiftSettings: [SwiftSetting] = [.swiftLanguageMode(.v5)]

package.products += [
    .executable(name: "telephone", targets: ["TelephoneLinux"]),
]

package.targets += [
    .systemLibrary(name: "CPJSIP", path: "Linux/Sources/CPJSIP", pkgConfig: "libpjproject"),
    .systemLibrary(name: "CGtk", path: "Linux/Sources/CGtk", pkgConfig: "gtk4"),
    .target(
        name: "CTelephoneSIP",
        dependencies: ["CPJSIP"],
        path: "Linux/Sources/CTelephoneSIP",
        cSettings: [.unsafeFlags(["-Wno-deprecated-declarations"])]
    ),
    .target(
        name: "CTelephoneTray",
        dependencies: ["CGtk"],
        path: "Linux/Sources/CTelephoneTray"
    ),
    .target(
        name: "TelephoneLinuxCore",
        dependencies: ["CTelephoneSIP", "Domain", "UseCases"],
        path: "Linux/Sources/TelephoneLinuxCore",
        swiftSettings: linuxSwiftSettings
    ),
    .executableTarget(
        name: "TelephoneLinux",
        dependencies: ["TelephoneLinuxCore", "CGtk", "CTelephoneTray", "Domain", "UseCases"],
        path: "Linux/Sources/TelephoneLinux",
        swiftSettings: linuxSwiftSettings
    ),
    .testTarget(
        name: "TelephoneLinuxCoreTests",
        dependencies: ["TelephoneLinuxCore", "Domain", "UseCases"],
        path: "Linux/Tests/TelephoneLinuxCoreTests",
        swiftSettings: linuxSwiftSettings
    ),
]
#endif
