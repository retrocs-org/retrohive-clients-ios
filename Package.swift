// swift-tools-version: 5.9
import PackageDescription

// The library, not the app.
//
// A Swift package cannot build an iOS app bundle - no Info.plist, no
// entitlements, no simulator target - so the app itself is an Xcode target that
// depends on this, and App/RetroHiveApp.swift belongs to that target rather than
// to this package. See BUILD.md.
//
// Keeping the .xcodeproj out of git is deliberate: Xcode generates it, it names
// your paths and team id, and a change to one is unreadable in a diff.
let package = Package(
    name: "RetroHive",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "RetroHive", targets: ["RetroHive"]),
    ],
    // None.
    //
    // GRDB was here for the local database the sync engine kept. The app reads
    // everything live now, so there is nothing to store and nothing to store it
    // with - and URLSession and Codable were always enough for the rest.
    dependencies: [],
    targets: [
        .target(name: "RetroHive", path: "RetroHive"),
        .testTarget(name: "RetroHiveTests",
                    dependencies: ["RetroHive"],
                    path: "Tests"),
    ]
)
