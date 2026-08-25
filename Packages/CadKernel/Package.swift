// swift-tools-version:5.9
import PackageDescription

// CadKernel: the Swift-side half of the architecture in cad-app-design.md
// SS2 -- "Kernel Translator: Document -> OCCT, pure function". Builds and
// tests headlessly on macOS (no device/simulator needed, per ROADMAP.md's
// Phase 1 validation gate) as well as on iOS device/simulator via the
// OCCTKernel xcframework produced by Vendor/build-occt.sh.

let occtHeaders = "../../Vendor/OCCT-build/macos-arm64/install/include/opencascade"

// planegcs (SS5.2) needs C++20 (std::numbers, the source's own
// CMakeLists.txt pins CMAKE_CXX_STANDARD 20) -- newer than OCCT's C++17, so
// CSketchBridge gets its own cxxSettings rather than sharing COCCTBridge's.
// Header path mirrors occtHeaders' rationale: redundant fallback alongside
// the xcframework's bundled headers, pointing at the macOS install since
// content is identical across platform slices (see Vendor/build-planegcs.sh).
let planegcsHeaders = "../../Vendor/planegcs-build/macos-arm64/install/include"
// GCS.h/SubSystem.h/qp_eq.h pull in Eigen, and Geo.h pulls in the
// boost/math shim -- both needed transitively by anything that includes the
// public planegcs headers, not just when compiling planegcs's own sources.
let eigenHeaders = "../../Vendor/eigen"
let planegcsShimHeaders = "../../Vendor/planegcs-shim"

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
        .binaryTarget(
            name: "PlanegcsKernel",
            path: "../../Vendor/planegcs.xcframework"
        ),
        .target(
            name: "CSketchBridge",
            dependencies: ["PlanegcsKernel"],
            cxxSettings: [
                .unsafeFlags(["-I", planegcsHeaders]),
                .unsafeFlags(["-I", eigenHeaders]),
                .unsafeFlags(["-I", planegcsShimHeaders]),
                .unsafeFlags(["-std=c++20"]),
            ]
        ),
        .target(
            name: "CadKernel",
            dependencies: ["COCCTBridge", "CSketchBridge"]
        ),
        .testTarget(
            name: "CadKernelTests",
            dependencies: ["CadKernel"]
        ),
    ],
    cxxLanguageStandard: .cxx20
)
