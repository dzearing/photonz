#!/bin/bash
# Builds the Photonz app bundle (arm64 release) into dist/.
#
# Usage: Scripts/build-app.sh [--probe|--release|--dmg|--dmg-only]
#   --probe     build the task loop's own bundle instead of the dev one
#   --release   build dist/Photonz.app with no DMG and no signing identity —
#               what CI wants: the shipping bundle, as an artifact
#   --dmg       also produce dist/Photonz.dmg
#   --dmg-only  skip the build and package the EXISTING dist/Photonz.app into
#               the DMG — the release pipeline uses this after notarizing and
#               stapling the app, so the DMG contains the stapled bundle
#
# Variants — three bundles must coexist on one machine, each with its own
# bundle id so each holds its own TCC grants / defaults / LaunchServices
# identity:
#   dev (default)        → "dist/Photonz Dev.app", bundle id
#                          com.dzearing.photonz.dev, display name "Photonz (Dev)".
#                          Runs side by side with the installed release app, and
#                          a release re-sign can never invalidate the dev Screen
#                          Recording grant again (the 2026-07-07 prompt-loop bug).
#                          This is the app a PERSON uses; see the playtest guard
#                          below for why it is not always rebuildable.
#   probe (--probe)      → "dist/Photonz Probe.app", com.dzearing.photonz.probe,
#                          display name "Photonz (Probe)". The unmanned task loop
#                          builds and relaunches THIS one to check its own work,
#                          as often as it likes, because nobody is using it.
#                          Prefer Scripts/probe-app.sh, which builds, relaunches
#                          and reports in one step.
#   release (--release)  → dist/Photonz.app, com.dzearing.photonz. Also chosen
#                          when CODESIGN_IDENTITY is set (the release pipeline)
#                          or a DMG is requested (a DMG is always a release
#                          artifact; the local release preflight runs `--dmg`
#                          without the identity).
set -euo pipefail

# The header comment above is the usage. Print it for -h/--help, and refuse
# anything else unrecognised: falling through to the default would rebuild the
# dev app, which quits it under the person using it.
usage() { sed -n '2,/^set -euo/{/^#/s/^# \{0,1\}//p;}' "$0"; }
case "${1:-}" in
  ""|--probe|--release|--dmg|--dmg-only) ;;
  -h|--help) usage; exit 0 ;;
  *) echo "build-app.sh: unknown option '$1'" >&2; usage >&2; exit 2 ;;
esac
if (( $# > 1 )); then
  echo "build-app.sh: takes at most one option, got: $*" >&2; usage >&2; exit 2
fi

cd "$(dirname "$0")/.."

VERSION="$(cat VERSION)"
DIST="dist"

if [[ -n "${CODESIGN_IDENTITY:-}" || "${1:-}" == "--release" || "${1:-}" == "--dmg" || "${1:-}" == "--dmg-only" ]]; then
  VARIANT="release"
  APP_NAME="Photonz"
  DISPLAY_NAME="Photonz"
  BUNDLE_ID="com.dzearing.photonz"
elif [[ "${1:-}" == "--probe" ]]; then
  VARIANT="probe"
  APP_NAME="Photonz Probe"
  DISPLAY_NAME="Photonz (Probe)"
  BUNDLE_ID="com.dzearing.photonz.probe"
else
  VARIANT="dev"
  APP_NAME="Photonz Dev"
  DISPLAY_NAME="Photonz (Dev)"
  BUNDLE_ID="com.dzearing.photonz.dev"
fi
APP="$DIST/$APP_NAME.app"

# Playtest guard. While queue/playtest.lock exists someone is using
# "dist/Photonz Dev.app" right now, and rebuilding it under them ends their
# session AND makes macOS re-ask for Screen Recording, because a screen-capture
# client whose binary changed has to be re-authorized. This has bitten a real
# session, so it is enforced here rather than left to whoever remembers.
# The probe and release variants are untouched by this: they are different
# bundles that nobody is playtesting.
LOCK="queue/playtest.lock"
if [[ "$VARIANT" == "dev" && -f "$LOCK" && -z "${PHOTONZ_ALLOW_DEV_BUILD:-}" ]]; then
  cat >&2 <<GUARD
!! Refusing to rebuild "$APP": a playtest is in progress ($LOCK).

   Someone is using that exact app. Replacing its binary quits it under them
   and re-triggers the Screen Recording prompt.

   If you are the task loop and need a running app to check your work:
       Scripts/probe-app.sh              # builds + launches "Photonz Probe.app"
       Scripts/probe-app.sh <file>       # ...and opens a file in it

   If you are the person playtesting and you DO want your app rebuilt:
       rm $LOCK                          # ends the playtest, or
       PHOTONZ_ALLOW_DEV_BUILD=1 Scripts/build-app.sh
GUARD
  exit 2
fi

make_dmg() {
  echo "==> Creating dist/Photonz.dmg"
  STAGING="$DIST/dmg-staging"
  rm -rf "$STAGING" "$DIST/Photonz.dmg"
  mkdir -p "$STAGING"
  cp -R "$APP" "$STAGING/"
  ln -s /Applications "$STAGING/Applications"
  hdiutil create -volname "Photonz $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DIST/Photonz.dmg"
  rm -rf "$STAGING"
}

if [[ "${1:-}" == "--dmg-only" ]]; then
  [[ -d "$APP" ]] || { echo "--dmg-only: $APP does not exist; build first" >&2; exit 1; }
  make_dmg
  echo "==> Done: $DIST/Photonz.dmg"
  exit 0
fi

echo "==> Building Photonz $VERSION ($VARIANT, arm64)"
# Non-shipping builds carry the scripted playtest harness
# (Sources/Photonz/Playtest, docs/design/playtest-harness.md). Only the probe
# switches it on at runtime; the dev app carries it so dev and probe share one
# compiled product and flipping between them never rebuilds. The release build
# compiles it out, so the shipping binary cannot be driven by a script at all.
SWIFT_FLAGS=()
if [[ "$VARIANT" != "release" ]]; then
  SWIFT_FLAGS+=(-Xswiftc -DPHOTONZ_PLAYTEST)
fi
# PHOTONZ_QUICK_PROBE=1 makes the probe from a debug build in a folder of its
# own: about a minute after a change where the release build takes twelve, and
# it never waits for a test run's build. The engine is optimised in debug too
# (Package.swift); the window's own code is not, so nothing is timed on one.
PRODUCTS=.build/arm64-apple-macosx/release
if [[ "$VARIANT" == "probe" && "${PHOTONZ_QUICK_PROBE:-0}" == "1" ]]; then
  PRODUCTS=.build/quick/arm64-apple-macosx/debug
  swift build -c debug --arch arm64 --scratch-path .build/quick ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
else
  swift build -c release --arch arm64 ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
fi

# The bundle is assembled and signed BESIDE the live one and swapped into its
# place in one atomic rename at the end (publish_bundle), so the path a running
# copy was launched from never holds a half-built, unsigned app. It used to be
# rm -rf'd and rebuilt in place, and for the seconds between copying the
# freshly linked binary and signing it, macOS judged every Screen Recording
# check for a probe ALREADY RUNNING from that path against the unsigned file
# on disk: denied, and up came "Photonz Probe would like to record this
# computer's screen and audio" in front of the person, while the Privacy pane
# plainly showed the probe allowed (reproduced 2026-12-01 by rebuilding the
# probe under a walk; task the-probe-never-puts-a-screen-recording-dialog-i).
FINAL_APP="$APP"
ASSEMBLY="$DIST/.assembling"
APP="$ASSEMBLY/$APP_NAME.app"
echo "==> Assembling $FINAL_APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# The executable carries the variant name too, so `ps`/Activity Monitor make
# unmistakable which build is running.
cp "$PRODUCTS/Photonz" "$APP/Contents/MacOS/$APP_NAME"

# The model server Ask runs inside Photonz (docs/design/ask.md, "The model"):
# Photonz starts it when Ask first needs it and stops it when Ask is idle or
# Photonz quits, so nobody installs or opens another program. Its libraries
# sit beside it, where its @loader_path rpath looks.
ASK_SERVER_SRC=$("$(dirname "$0")/vendor-llama-server.sh")
mkdir -p "$APP/Contents/Helpers/AskModel"
cp "$ASK_SERVER_SRC"/* "$APP/Contents/Helpers/AskModel/"
# Its licence goes in Resources, never Helpers: Helpers holds only code, and a
# plain file there fails a Developer ID signing with "code object is not signed
# at all" (the v0.19.0 release run, 2026-10-25; an ad-hoc --deep signing hides
# it by signing the file into an extended attribute).
mkdir -p "$APP/Contents/Resources/AskModel"
cp Vendor/llama-server/LICENSE "$APP/Contents/Resources/AskModel/llama-server-LICENSE.txt"

# The picture model Ask paints with (docs/design/ask.md, "The picture model"):
# uv, which Settings > Ask runs once to build a private Python environment in
# Application Support, and the server it runs there, which Photonz starts and
# stops itself. The scripts sit in Resources, where codesign expects plain files.
UV_SRC=$("$(dirname "$0")/vendor-uv.sh")
mkdir -p "$APP/Contents/Helpers/PictureModel" "$APP/Contents/Resources/PictureModel"
cp "$UV_SRC/uv" "$APP/Contents/Helpers/PictureModel/uv"
cp Vendor/uv/LICENSE "$APP/Contents/Resources/PictureModel/uv-LICENSE.txt"
cp Scripts/picture-model/server.py Scripts/picture-model/layers.py "$APP/Contents/Resources/PictureModel/"
# The server that reads the shape in pictures (ShapeModelPlan), run by the same uv's Python.
mkdir -p "$APP/Contents/Resources/ShapeModel"
cp Scripts/shape-model/server.py Scripts/shape-model/shape.py Scripts/shape-model/empty-prompt.npy "$APP/Contents/Resources/ShapeModel/"
# The music model's server (docs/design/music-model.md), run by the same uv,
# with the licences its weights come under: Stability AI's asks for its copy
# and its notice to travel with any product that uses the model.
mkdir -p "$APP/Contents/Resources/MusicModel"
cp Scripts/music-model/server.py Scripts/music-model/compose.py Scripts/music-model/apart.py Scripts/music-model/master.py Scripts/music-model/produce.py Scripts/music-model/coherence.py Scripts/music-model/crackle.py Scripts/music-model/register.py Scripts/music-model/shape.py Scripts/music-model/split.py Scripts/music-model/styles.json \
   Scripts/music-model/LICENSE-Stability-AI-Community.md Scripts/music-model/LICENSE-Gemma.md Scripts/music-model/LICENSE-Demucs.md \
   Scripts/music-model/NOTICE "$APP/Contents/Resources/MusicModel/"

# The ready made music presets (Scripts/music-presets/climb.py export): their
# audio and the manifest the Library's Music shelf and place_music_preset read.
# Made with the same model, so its notice travels beside them.
rm -rf "$APP/Contents/Resources/MusicPresets"
if [[ -f Resources/MusicPresets/presets.json ]]; then
  mkdir -p "$APP/Contents/Resources/MusicPresets"
  cp Resources/MusicPresets/presets.json Resources/MusicPresets/*.m4a "$APP/Contents/Resources/MusicPresets/" 2>/dev/null || true
  cp Scripts/music-model/NOTICE "$APP/Contents/Resources/MusicPresets/NOTICE"
fi

# The agent server and skill (docs/design/agent-mcp.md, "Install"): the small
# bridge program an agent's MCP client runs, and the Photonz skill, which
# Settings > Agents installs into Claude Code and Copilot. Built by the same
# `swift build` as the app, so a first agent session compiles nothing. The
# bridge reaches the app it ships in.
MCP_BIN="$PRODUCTS/PhotonzMCP"
[[ -x "$MCP_BIN" ]] \
  || { echo "==> FAILED: the build did not make the agent bridge ($MCP_BIN)" >&2; exit 1; }
mkdir -p "$APP/Contents/Helpers" "$APP/Contents/Resources/AgentSkill"
cp "$MCP_BIN" "$APP/Contents/Helpers/photonz-mcp"
cp -R plugin/skills/photonz "$APP/Contents/Resources/AgentSkill/photonz"
# When the skill last changed, in seconds since 1970: every launch puts this
# build's skill in place of an older copy it installed (AgentSkillRefresh), and
# the stamp is how two builds tell which skill is newer. Uncommitted changes to
# the skill are newer than any commit, so they stamp the build's own time.
SKILL_STAMP="$(git log -1 --format=%ct -- plugin/skills/photonz 2>/dev/null || true)"
if [[ -z "$SKILL_STAMP" ]] || [[ -n "$(git status --porcelain -- plugin/skills/photonz 2>/dev/null)" ]]; then
  SKILL_STAMP="$(date +%s)"
fi
echo "$SKILL_STAMP" > "$APP/Contents/Resources/AgentSkill/photonz/.photonz-skill-stamp"

# The type a component tile carries while it is being dragged. EVERY variant
# declares it, the probe included: a type identifier the system has never heard
# of is written onto the drag pasteboard with ZERO BYTES behind it, so the
# canvas sees the type arrive, reads nothing, and refuses the drop — which is
# exactly how Library drag and drop looked broken until 2026-09-03. It carries
# no filename extension and conforms to `public.item` rather than `public.data`,
# so it claims no files and offers no file promise to the Finder.
DRAG_TYPE=$(cat <<'TYPES'
        <dict>
            <key>UTTypeIdentifier</key><string>com.photonz.component-id</string>
            <key>UTTypeDescription</key><string>Photonz Component</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.item</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict/>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key><string>com.photonz.paint</string>
            <key>UTTypeDescription</key><string>Photonz Color</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.item</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict/>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key><string>com.photonz.text-style</string>
            <key>UTTypeDescription</key><string>Photonz Text Style</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.item</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict/>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key><string>com.photonz.transition</string>
            <key>UTTypeDescription</key><string>Photonz Transition</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.item</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict/>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key><string>com.photonz.title-preset</string>
            <key>UTTypeDescription</key><string>Photonz Title Preset</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.item</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict/>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key><string>com.photonz.catalog-background</string>
            <key>UTTypeDescription</key><string>Photonz Moving Background</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.item</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict/>
        </dict>
TYPES
)

# Only the shipping and dev bundles EXPORT the .photonz DOCUMENT type. The probe
# is a throwaway the loop rebuilds all day; letting a third claimant into the
# default-handler race could hand a person's own files to it. It still DECLARES
# the document types, which is what `open -a "Photonz Probe.app" <file>` needs.
if [[ "$VARIANT" == "probe" ]]; then
  DOCUMENT_TYPE=""
else
  DOCUMENT_TYPE=$(cat <<'TYPES'
        <dict>
            <key>UTTypeIdentifier</key><string>com.photonz.document</string>
            <key>UTTypeDescription</key><string>Photonz Document</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>com.apple.package</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>photonz</string>
                </array>
            </dict>
        </dict>
TYPES
)
fi

EXPORTED_TYPES="    <key>UTExportedTypeDeclarations</key>
    <array>
${DRAG_TYPE}
${DOCUMENT_TYPE}
    </array>"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key><string>${DISPLAY_NAME}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleExecutable</key><string>${APP_NAME}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 David Zearing. MIT License.</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <!-- This build gives the capture shortcuts to the Photonz opened last, so
         two copies never both answer (CaptureShortcutOwner). Without it, a
         running copy is taken for one from before that rule. -->
    <key>PhotonzCaptureShortcutsStepAside</key><true/>
    <!-- Screen recording (phase 12): TCC requires a microphone usage string when
         the user opts to record mic audio, or the app is killed on first access. -->
    <key>NSMicrophoneUsageDescription</key><string>Photonz records microphone audio when you include it in a screen recording.</string>
    <!-- Resident menu-bar agent (phase 11): no Dock icon; stays alive with no
         editor window open. AppCoordinator also sets .accessory at runtime so
         plain `swift build` dev runs behave the same. -->
    <key>LSUIElement</key><true/>
    <!-- Memory (2026-10-23, docs/design/memory.md): the system allocator keeps
         every large block Photonz frees, so after one 12-megapixel picture
         closed Photonz never came back below its peak (a 3 to 4 percent
         slower full render buys memory that really goes back). -->
    <key>LSEnvironment</key>
    <dict>
        <key>MallocLargeCache</key><string>0</string>
    </dict>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Image</string>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.png</string>
                <string>public.jpeg</string>
                <string>public.tiff</string>
                <string>public.heic</string>
                <string>com.compuserve.gif</string>
            </array>
        </dict>
        <dict>
            <!-- A recording. Alternate rank on purpose: Photonz appears under
                 Finder's "Open With" for a movie and can never take .mp4 or
                 .mov off whatever opens it today just by being installed. -->
            <key>CFBundleTypeName</key><string>Recording</string>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.mpeg-4</string>
                <string>com.apple.quicktime-movie</string>
                <string>com.apple.m4v-video</string>
            </array>
        </dict>
        <dict>
            <!-- A drawing: Photonz joins Finder's "Open With" for an .svg, and
                 declaring it is what lets the Dock icon take one, while
                 whatever opens SVGs today goes on opening them. Viewer as well
                 as Alternate, and that is measured: as an Editor at Alternate
                 rank Launch Services made this the default over a browser's
                 Viewer claim, and rank None drops it from the list. -->
            <key>CFBundleTypeName</key><string>SVG Drawing</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.svg-image</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>Photonz Document</string>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>LSTypeIsPackage</key><true/>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.photonz.document</string>
            </array>
        </dict>
    </array>
${EXPORTED_TYPES}
</dict>
</plist>
PLIST

if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
# Ask carries no stored drawings: anything left from an older build goes.
rm -rf "$APP/Contents/Resources/Drawings"

# Signing priority:
#  1. Developer ID (CODESIGN_IDENTITY set) — CI/release. Hardened runtime +
#     secure timestamp are notarization requirements.
#  2. "Photonz Dev" self-signed identity — stable local signature so TCC
#     permissions (Screen Recording) survive rebuilds. Auto-created on the first
#     dev build (keychain-wide, shared by every worktree). See
#     Scripts/dev-codesign-setup.sh.
#  3. Ad-hoc — last resort only if the identity can't be created (e.g. no
#     openssl@3); permissions reset every rebuild.
#
# Path 2 is for a PERSON's machine only, and the two conditions below say so.
# The whole point of the stable identity is that macOS remembers a TCC grant
# for it, which is meaningless on a build machine — and worse than meaningless,
# because a freshly imported private key makes codesign ask the keychain for
# permission with a dialog nobody is there to answer. On CI that is not an
# error, it is a hang: run 34740281542 sat on `codesign` for twelve minutes and
# died at the job timeout. So a release bundle never uses it (it is not a dev
# app), and no build uses it under CI.
DEV_IDENTITY="Photonz Dev"
DEV_SIGNING_WANTED=1
[[ "$VARIANT" == "release" ]] && DEV_SIGNING_WANTED=0
[[ -n "${CI:-}" ]] && DEV_SIGNING_WANTED=0
# The entitlements go on every release bundle, signed or not. Under the hardened
# runtime the microphone is refused outright without
# com.apple.security.device.audio-input (no prompt, and the app never appears in
# Privacy & Security > Microphone): v0.17.0 shipped that way. Dev and probe
# builds are not hardened, so they never needed it and are left as they are.
ENTITLEMENTS="Resources/Photonz.entitlements"
# Ask's model server and its libraries, the picture model's uv and the agent
# bridge are signed first, inside out, with the
# same identity as the app: notarization wants every Mach-O in the bundle
# signed (hardened, timestamped), and a helper signed by someone else would not
# load its libraries under the app's runtime.
sign_ask_server() {
  local identity="$1"; shift
  for f in "$APP/Contents/Helpers/AskModel/"*.dylib "$APP/Contents/Helpers/AskModel/llama-server" \
           "$APP/Contents/Helpers/PictureModel/uv" "$APP/Contents/Helpers/photonz-mcp"; do
    codesign --force "$@" --sign "$identity" "$f"
  done
}
if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
  echo "==> Codesigning (Developer ID)"
  sign_ask_server "$CODESIGN_IDENTITY" --options runtime --timestamp
  codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" \
    --sign "$CODESIGN_IDENTITY" "$APP"
elif [[ "$DEV_SIGNING_WANTED" == "0" ]]; then
  echo "==> Codesigning (ad-hoc — unsigned $VARIANT build, no identity to keep stable)"
  if [[ "$VARIANT" == "release" ]]; then
    sign_ask_server -
    codesign --force --deep --entitlements "$ENTITLEMENTS" --sign - "$APP"
  else
    sign_ask_server -
    codesign --force --deep --sign - "$APP"
  fi
else
  # Self-heal: a fresh machine/worktree won't have the stable dev cert yet.
  # Create it once rather than ad-hoc signing (which changes the code identity
  # every build and forces re-granting Screen Recording). The cert lives in the
  # login keychain, so all worktrees on this machine share it thereafter.
  if ! security find-identity -p codesigning 2>/dev/null | grep -q "$DEV_IDENTITY"; then
    echo "==> '$DEV_IDENTITY' signing identity missing — creating it once…"
    "$(dirname "$0")/dev-codesign-setup.sh" || echo "    (setup failed — ad-hoc signing this build)"
  fi
  if security find-identity -p codesigning 2>/dev/null | grep -q "$DEV_IDENTITY"; then
    echo "==> Codesigning (stable self-signed: $DEV_IDENTITY)"
    sign_ask_server "$DEV_IDENTITY"
    codesign --force --deep --sign "$DEV_IDENTITY" "$APP"
  else
    echo "==> Codesigning (ad-hoc — stable identity unavailable; Screen Recording resets each build)"
    sign_ask_server -
    codesign --force --deep --sign - "$APP"
  fi
fi

if [[ "$VARIANT" == "release" ]]; then
  "$(dirname "$0")/check-entitlements.sh" "$APP"
fi

# Without it a closed picture's memory stays counted against Photonz for good
# (docs/design/memory.md).
if [[ "$(/usr/libexec/PlistBuddy -c "Print :LSEnvironment:MallocLargeCache" "$APP/Contents/Info.plist" 2>/dev/null)" != "0" ]]; then
  echo "==> FAILED: Info.plist does not turn off the allocator's large cache (LSEnvironment MallocLargeCache)" >&2
  exit 1
fi

# A pasteboard type the bundle does not declare carries no data, and the only
# symptom is a feature that silently stops working (Library drag and drop, fixed
# 2026-09-03). Cheaper to fail the build than to find that again by hand.
if ! /usr/libexec/PlistBuddy -c "Print :UTExportedTypeDeclarations" "$APP/Contents/Info.plist" 2>/dev/null \
     | grep -q "com.photonz.component-id"; then
  echo "==> FAILED: Info.plist does not declare com.photonz.component-id;" >&2
  echo "    dragging a component out of the Library would land nothing." >&2
  exit 1
fi

if ! /usr/libexec/PlistBuddy -c "Print :UTExportedTypeDeclarations" "$APP/Contents/Info.plist" 2>/dev/null \
     | grep -q "com.photonz.paint"; then
  echo "==> FAILED: Info.plist does not declare com.photonz.paint;" >&2
  echo "    a colour dragged from one swatch to another would carry no gradient." >&2
  exit 1
fi

if ! /usr/libexec/PlistBuddy -c "Print :UTExportedTypeDeclarations" "$APP/Contents/Info.plist" 2>/dev/null \
     | grep -q "com.photonz.text-style"; then
  echo "==> FAILED: Info.plist does not declare com.photonz.text-style;" >&2
  echo "    a text style dragged off the Library shelf would land on nothing." >&2
  exit 1
fi

if ! /usr/libexec/PlistBuddy -c "Print :UTExportedTypeDeclarations" "$APP/Contents/Info.plist" 2>/dev/null \
     | grep -q "com.photonz.transition"; then
  echo "==> FAILED: Info.plist does not declare com.photonz.transition;" >&2
  echo "    a transition tile dragged onto a cut would land on nothing." >&2
  exit 1
fi

if ! /usr/libexec/PlistBuddy -c "Print :UTExportedTypeDeclarations" "$APP/Contents/Info.plist" 2>/dev/null \
     | grep -q "com.photonz.title-preset"; then
  echo "==> FAILED: Info.plist does not declare com.photonz.title-preset;" >&2
  echo "    a title tile dragged onto a track would land on nothing." >&2
  exit 1
fi

# Swap the finished, signed bundle into place in one rename (renamex_np with
# RENAME_SWAP), so the live path goes straight from the old signed app to the
# new one. The old bundle is kept under dist/.replaced while anything launched
# from it still runs: macOS finds a running app's code by the path it was
# launched from, and deleting it under a running probe is the same unsigned
# moment by another name. A replaced bundle nothing runs from any more is
# cleared on the next build.
# Whether any running process has a file open (its executable, a dylib, a
# helper) under bundle $1.
bundle_in_use() { [[ -n "$(lsof -t +D "$1" 2>/dev/null | head -1)" ]]; }

publish_bundle() {
  local replaced="$DIST/.replaced"
  mkdir -p "$replaced"
  local old
  for old in "$replaced"/*.app; do
    [[ -d "$old" ]] || continue
    bundle_in_use "$old" || rm -rf "$old"
  done
  if [[ ! -d "$FINAL_APP" ]]; then
    mv "$APP" "$FINAL_APP"
  elif /usr/bin/python3 - "$APP" "$FINAL_APP" <<'PY'
import ctypes, sys
libc = ctypes.CDLL(None, use_errno=True)
RENAME_SWAP = 0x00000002
r = libc.renamex_np(sys.argv[1].encode(), sys.argv[2].encode(), RENAME_SWAP)
sys.exit(0 if r == 0 else 1)
PY
  then
    # $APP now holds the OLD bundle.
    if bundle_in_use "$APP"; then
      mv "$APP" "$replaced/$APP_NAME-$(date +%Y%m%d-%H%M%S)-$$.app"
    else
      rm -rf "$APP"
    fi
  else
    echo "==> (atomic swap unavailable; replacing $FINAL_APP with two renames)" >&2
    local aside="$replaced/$APP_NAME-$(date +%Y%m%d-%H%M%S)-$$.app"
    mv "$FINAL_APP" "$aside" && mv "$APP" "$FINAL_APP"
  fi
  APP="$FINAL_APP"
}
publish_bundle

if [[ "${1:-}" == "--dmg" ]]; then
  make_dmg
fi

echo "==> Done: $APP"
