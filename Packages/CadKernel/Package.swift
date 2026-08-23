// swift-tools-version:5.9
import PackageDescription

// CadKernel: the Swift-side half of the architecture in cad-app-design.md
// SS2 -- "Kernel Translator: Document -> OCCT, pure function". Builds and
// tests headlessly on macOS (no device/simulator needed, per ROADMAP.md's
// Phase 1 validation gate) as well as on iOS device/simulator via the
// OCCTKernel xcframework produced by Vendor/build-occt.sh.

let occtHeaders = "../../Vendor/OCCT-build/macos-arm64/install/include/opencascade"

let package = Package(
    name: "CadKernel",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "CadKernel", targets: ["CadKernel"]),
    ],
    targets: [
        .binaryTarget(
            name: "OCCTKernel",
            path: "../../Vendor/OCCT.xcframework"
        ),
        .target(
            name: "COCCTBridge",
            dependencies: ["OCCTKernel"],
            cxxSettings: [
                // Redundant fallback alongside the xcframework's own bundled
                // headers (see Vendor/build-occt.sh make_xcframework) in case
                // SPM's header propagation for a library-style (non-.framework)
                // XCFramework binaryTarget doesn't pick them up automatically.
                // Header content is identical across the macOS/iOS-device/
                // iOS-simulator installs, so pointing at the macOS copy is
                // correct regardless of which destination is compiling.
                .unsafeFlags(["-I", occtHeaders]),
                .unsafeFlags(["-std=c++17"]),
            ]
        ),
        .target(
            name: "CadKernel",
            dependencies: ["COCCTBridge"]
        ),
        .testTarget(
            name: "CadKernelTests",
            dependencies: ["CadKernel"]
        ),
    ],
    cxxLanguageStandard: .cxx17
)
