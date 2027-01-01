// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SkillScope",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SkillScopeCore", targets: ["SkillScopeCore"]),
        .executable(name: "SkillScope", targets: ["SkillScopeApp"]),
        .executable(name: "SkillScopeCLI", targets: ["SkillScopeCLI"]),
        .executable(name: "SkillScopeTests", targets: ["SkillScopeTests"])
    ],
    targets: [
        .target(
            name: "SkillScopeCore",
            path: "Sources/SkillScopeCore"
        ),
        .executableTarget(
            name: "SkillScopeApp",
            dependencies: ["SkillScopeCore"],
            path: "Sources/SkillScopeApp"
        ),
        .executableTarget(
            name: "SkillScopeCLI",
            dependencies: ["SkillScopeCore"],
            path: "Sources/SkillScopeCLI"
        ),
        .executableTarget(
            name: "SkillScopeTests",
            dependencies: ["SkillScopeCore"],
            path: "Sources/SkillScopeTests"
        )
    ]
)
