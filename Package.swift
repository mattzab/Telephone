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
        // A few tests live next to the production sources in the Xcode project.
        .testTarget(
            name: "DomainColocatedTests",
            dependencies: ["Domain", "DomainTestDoubles"],
            path: "Domain",
            sources: ["SystemAudioDevicesTests.swift"],
            swiftSettings: approachable
        ),
        .testTarget(
            name: "UseCasesColocatedTests",
            dependencies: ["UseCases", "Domain", "DomainTestDoubles", "UseCasesTestDoubles"],
            path: "UseCases",
            sources: ["DayChangeEventTargetsTests.swift", "NormalizedLowercasedStringTests.swift"],
            swiftSettings: approachable
        ),
    ]
)
