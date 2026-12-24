// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "WhatGrew", platforms: [.macOS(.v14)],
    products: [.library(name: "AlmostDesign", targets: ["AlmostDesign"])],
    targets: [
        .target(name: "AlmostDesign"),
        .executableTarget(name: "WhatGrew", dependencies: ["AlmostDesign"], resources: [.copy("rules"), .copy("sprites")]),
        .testTarget(name: "WhatGrewTests", dependencies: ["WhatGrew", "AlmostDesign"])
    ]
)
