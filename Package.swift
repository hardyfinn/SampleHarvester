// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SampleHarvester",
    platforms: [.macOS(.v13)],
    targets: [
        // All the listening, sorting and file work. No user interface.
        .target(name: "HarvestCore", path: "Sources/HarvestCore"),
        // The point-and-click Mac app.
        .executableTarget(name: "SampleHarvester", dependencies: ["HarvestCore"], path: "Sources/SampleHarvester"),
        // A small command-line runner used by the automatic build to test the finder.
        .executableTarget(name: "HarvestCLI", dependencies: ["HarvestCore"], path: "Sources/HarvestCLI"),
    ]
)
