// swift-tools-version: 5.9
// As Flutter's own darwin plugin template (flutter_tools templates/plugin_darwin_spm).

import PackageDescription

let package = Package(
  name: "readalong_coreml",
  platforms: [
    .iOS("15.0"),
    .macOS("12.0"),
  ],
  products: [
    .library(name: "readalong-coreml", targets: ["readalong_coreml"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "readalong_coreml",
      dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework")
      ]
    )
  ]
)
