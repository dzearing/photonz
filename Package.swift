// swift-tools-version: 6.0
import PackageDescription

// The engine modules and every test target are compiled OPTIMISED in the debug
// build too. The tests push pixels and meshes in loops of their own, and
// unoptimised that was 11,000 CPU seconds a run on this Mac (17.6 minutes with
// all sixteen cores full, 2026-12-24). It is also the code people get: the
// app ships optimised, and the first optimised run found a stack overflow the
// unoptimised one could never see. Nothing here uses `assert`, and overflow
// and bounds checks stay on. The app target stays unoptimised, so a change to
// a view still builds quickly. Stepping through engine code in the debugger:
// take the flag out for the session.
let optimised: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .unsafeFlags(["-O"], .when(configuration: .debug)),
]

let package = Package(
    name: "Photonz",
    platforms: [
        .macOS("26.0")
    ],
    targets: [
        // The one third-party dependency in the whole project: libwebp's
        // encoder, vendored as source so a clean checkout builds with nothing
        // installed on the machine. macOS can READ a WebP through ImageIO and
        // cannot write one, so only the encoder is here. See
        // Vendor/libwebp/VERSION for the pinned release and
        // Scripts/vendor-libwebp.sh for how it is updated.
        .target(
            name: "CWebP",
            path: "Vendor/libwebp",
            exclude: ["COPYING", "PATENTS", "AUTHORS", "VERSION"],
            publicHeadersPath: "src/webp",
            cSettings: [
                // libwebp includes its own headers from the library root
                // ("src/dsp/dsp.h"), the way its own build system does.
                .headerSearchPath("."),
                // Encoding a 12 megapixel picture on one core is not a time
                // worth waiting for; libwebp splits the work when this is on.
                .define("WEBP_USE_THREAD"),
                .unsafeFlags(["-O2"], .when(configuration: .debug)),
            ]
        ),
        // Pure-Swift document model: layers, geometry, commands, undo.
        // No UI imports allowed here — keep it fully unit-testable.
        .target(
            name: "PhotonzCore",
            swiftSettings: optimised
        ),
        // Core Image / Metal compositing of a PhotonzCore document.
        .target(
            name: "PhotonzRender",
            dependencies: ["PhotonzCore", "CWebP"],
            swiftSettings: optimised
        ),
        // AVFoundation / ImageIO media IO for recordings: poster frames, MP4
        // re-encode, animated GIF/HEIC, and committing a save into the stored
        // asset. No UI imports — it lives outside the app target so the
        // "a saved recording IS the trimmed file" promise is unit-testable.
        .target(
            name: "PhotonzMedia",
            dependencies: ["PhotonzCore"],
            swiftSettings: optimised
        ),
        // Where each build of the app listens for agents, shared by the app and
        // the MCP bridge (`docs/design/agent-mcp.md`). Its own module, Foundation
        // only, so the bridge builds in seconds without the document model.
        .target(
            name: "PhotonzAgentLink",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The MCP bridge an agent runs (`Scripts/photonz-mcp.sh`): finds the
        // running app, launches it if need be, and copies lines both ways.
        .executableTarget(
            name: "PhotonzMCP",
            dependencies: ["PhotonzAgentLink"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // SwiftUI app shell. Assembled into Photonz.app by Scripts/build-app.sh.
        .executableTarget(
            name: "Photonz",
            dependencies: ["PhotonzCore", "PhotonzRender", "PhotonzMedia", "PhotonzAgentLink"],
            // Docs that live next to the code they describe, not resources.
            exclude: [
                "Releases/README.md",
                "Releases/Legacy/README.md",
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Dev tool: composites a showcase document through the real engine and
        // writes the marketing-site hero image. Run with `swift run SiteAssets`.
        // Not part of the shipping app; safe to ignore in CI/release.
        .executableTarget(
            name: "SiteAssets",
            dependencies: ["PhotonzCore", "PhotonzRender"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Dev tool: writes the reference edit every video speed fix measures
        // against (`ReferenceEdit`), its recordings first, as a project the app
        // opens. Run by `Scripts/perf/reference-edit.sh 6|20|60`.
        .executableTarget(
            name: "ReferenceEditTool",
            dependencies: ["PhotonzCore", "PhotonzRender", "PhotonzMedia"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Every target lists EVERY module of ours it imports, not just the one
        // that brings the rest along. The build decides whether a target is up
        // to date by looking only at the modules it lists, so a test target
        // reaching PhotonzCore through PhotonzRender alone was never recompiled
        // when a core type changed shape: it kept writing a field at its old
        // offset and failed on correct code until its file was touched
        // (2026-09-25, 2026-10-02). `Scripts/check-direct-imports.mjs` holds
        // this rule and `Scripts/stale-build-drill.sh` shows why.
        .testTarget(
            name: "PhotonzCoreTests",
            dependencies: ["PhotonzCore", "PhotonzAgentLink"],
            swiftSettings: optimised
        ),
        .testTarget(
            name: "PhotonzRenderTests",
            dependencies: ["PhotonzCore", "PhotonzRender"],
            // A real 2x screenshot of a settings pane whose CSS geometry is
            // known, so element detection is pinned against measured truth
            // rather than against a synthetic drawing of what we expect.
            resources: [.copy("Fixtures")],
            swiftSettings: optimised
        ),
        .testTarget(
            name: "PhotonzMediaTests",
            // ...and the renderer, because the one claim a video export has to
            // make is that the frame on disk is the frame the canvas draws, and
            // the only way to check it is to draw one and then write it.
            dependencies: ["PhotonzCore", "PhotonzMedia", "PhotonzRender"],
            swiftSettings: optimised
        ),
    ]
)
