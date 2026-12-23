// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "WhatGrew", platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "WhatGrew", resources: [.copy("rules"), .copy("sprites")]),
        .testTarget(name: "WhatGrewTests", dependencies: ["WhatGrew"])
    ]
)
