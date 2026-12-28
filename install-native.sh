#!/usr/bin/env bash
set -euo pipefail

# Build Vision Native (apps/native/, ADR-204) in Release, stage its runtime payload
# (the SQLite migrations and the Apple Foundation Models helper) into the app, and install
# it to /Applications. The build uses only Xcode, XcodeGen and shell tools: no Bun, Node,
# JavaScript or TypeScript (ADR-280). The Demo generates its synthetic data in-process.
#
# VISION_NATIVE_VARIANT picks the build (phase 1e):
#   demo (default) -> /Applications/Vision Native Demo.app, data in
#                     ~/Library/Application Support/Vision Native Demo
#   standard       -> /Applications/Vision Native.app, data in
#                     ~/Library/Application Support/Vision Native
#
# VISION_NATIVE_SKIP_PAYLOAD=1 builds without a payload (the app then explains how to
# provide one).
#
# Options:
#   --debug    build the Debug configuration.
#   --package <dir>
#              do not install: write the app as Vision-Native-<version>-arm64.dmg and .zip into
#              <dir>. The release workflow uses it with the standard variant.
#   --copy-real-data
#              standard variant only: after installing, copy Vision's database and attachments
#              into Vision Native (`vision-native-data copy-real --execute`). Vision is only
#              read; Vision Native's previous data is kept as a `.previous-<hex>` generation.

CONFIGURATION=Release
COPY_REAL_DATA=0
PACKAGE_DIR=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --debug) CONFIGURATION=Debug ;;
    --copy-real-data) COPY_REAL_DATA=1 ;;
    --package)
      PACKAGE_DIR="${2:-}"
      if [ -z "$PACKAGE_DIR" ]; then
        echo "ERROR: --package needs a directory."
        exit 1
      fi
      shift
      ;;
    *)
      echo "ERROR: unknown option $1 (use --debug, --package <dir> or --copy-real-data)."
      exit 1
      ;;
  esac
  shift
done
if [ -n "$PACKAGE_DIR" ] && [ "$COPY_REAL_DATA" = "1" ]; then
  echo "ERROR: --package does not install the app, so it cannot copy data into it."
  exit 1
fi

REPO_PATH="$(cd "$(dirname "$0")" && pwd)"
NATIVE_PATH="$REPO_PATH/apps/native"
APPLE_AI_SOURCE="$NATIVE_PATH/AppleAI/main.swift"
VARIANT="${VISION_NATIVE_VARIANT:-demo}"
case "$VARIANT" in
  demo) APP_NAME="Vision Native Demo" ;;
  standard) APP_NAME="Vision Native" ;;
  *)
    echo "ERROR: VISION_NATIVE_VARIANT must be demo or standard (got: $VARIANT)."
    exit 1
    ;;
esac
APP_DEST="/Applications/$APP_NAME.app"
# The one place the version is set; the app's Info.plist gets it from the same setting.
APP_VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)" *$/\1/p' "$NATIVE_PATH/project.yml")"
if ! [[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "ERROR: project.yml must set MARKETING_VERSION to MAJOR.MINOR.PATCH once (got: $APP_VERSION)."
  exit 1
fi
DERIVED_DATA="$NATIVE_PATH/build"
PAYLOAD_DIR="$NATIVE_PATH/build/payload"
LOCAL_XCCONFIG="$NATIVE_PATH/Config/Local.xcconfig"
VISION_INSTALLER_COMMAND="./install-native.sh"
export VISION_INSTALLER_COMMAND
TEAM_ID="${VISION_NATIVE_TEAM_ID:-}"
NATIVE_DATA="swift run --package-path apps/native/Tools vision-native-data"

# shellcheck source=scripts/lib/mac-install.sh
source "$REPO_PATH/scripts/lib/mac-install.sh"

echo "==> Vision Native builder"
echo "    Repo: $REPO_PATH"
echo "    Variant: $VARIANT ($APP_NAME), $CONFIGURATION"
if [ "$COPY_REAL_DATA" = "1" ] && [ "$VARIANT" != "standard" ]; then
  echo "ERROR: --copy-real-data needs VISION_NATIVE_VARIANT=standard."
  exit 1
fi

# The documented Local.xcconfig line `VISION_NATIVE_TEAM_ID = <id>` must win over the
# ad-hoc fallback below, which would otherwise override it on the command line.
if [ -z "$TEAM_ID" ] && [ -f "$LOCAL_XCCONFIG" ]; then
  TEAM_ID="$(sed -n 's/^[[:space:]]*VISION_NATIVE_TEAM_ID[[:space:]]*=[[:space:]]*\([A-Za-z0-9]*\)[[:space:]]*$/\1/p' "$LOCAL_XCCONFIG" | head -n 1)"
  if [ -n "$TEAM_ID" ]; then
    echo "==> Using VISION_NATIVE_TEAM_ID from $LOCAL_XCCONFIG"
  fi
fi

for tool in xcodegen xcodebuild; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "ERROR: $tool is required (xcodegen: brew install xcodegen; xcodebuild: install Xcode)."
    exit 1
  fi
done

# The runtime payload: db/ (the migrations the app applies in-process), the Apple Foundation
# Models helper, and manifest.json (version 1: each file's path, size and SHA-256), which
# RuntimePayload.swift verifies at launch. Built in a temporary directory, then swapped in.
prepare_runtime_payload() {
  local staging manifest relative file bytes sha256 separator
  staging="$(mktemp -d "${TMPDIR:-/tmp}/vision-native-runtime.XXXXXX")"
  manifest="$staging.manifest"
  # shellcheck disable=SC2064 # expand now: the trap must remove this run's directory
  trap "rm -rf '$staging' '$manifest'" EXIT

  ditto --norsrc "$REPO_PATH/db" "$staging/db"
  find "$staging" -name .DS_Store -delete

  # FoundationModels needs the macOS 26 SDK; the helper only runs on macOS 26, and the app
  # treats a helper that cannot start as "Apple model unavailable".
  /usr/bin/xcrun swiftc -O -parse-as-library -target arm64-apple-macos26.0 \
    "$APPLE_AI_SOURCE" -o "$staging/vision-apple-ai"
  /usr/bin/codesign --force --sign - "$staging/vision-apple-ai"
  /usr/bin/codesign --verify --strict "$staging/vision-apple-ai"

  {
    printf '{\n  "version": 1,\n  "appVersion": "%s",\n' "$APP_VERSION"
    printf '  "platform": "darwin",\n  "architecture": "arm64",\n  "entries": ['
    separator=""
    # Byte order (LC_ALL=C) keeps the manifest identical across machines.
    while IFS= read -r relative; do
      if ! [[ "$relative" =~ ^[A-Za-z0-9._/-]+$ ]]; then
        echo "ERROR: payload path would need JSON escaping: $relative" >&2
        return 1
      fi
      file="$staging/$relative"
      if [ -L "$file" ] || [ ! -f "$file" ]; then
        echo "ERROR: payload contains an unsupported entry: $relative" >&2
        return 1
      fi
      bytes="$(/usr/bin/stat -f %z "$file")"
      sha256="$(/usr/bin/shasum -a 256 "$file" | cut -d ' ' -f 1)"
      printf '%s\n    {\n      "path": "%s",\n      "bytes": %s,\n      "sha256": "%s"\n    }' \
        "$separator" "$relative" "$bytes" "$sha256"
      separator=","
    done < <(cd "$staging" && find . ! -type d | sed 's#^\./##' | LC_ALL=C sort)
    printf '\n  ]\n}\n'
  } > "$manifest"
  # plutil parses JSON, so a malformed manifest fails here and not at launch.
  /usr/bin/plutil -convert xml1 -o /dev/null "$manifest"
  mv "$manifest" "$staging/manifest.json"

  rm -rf "$PAYLOAD_DIR"
  mkdir -p "$PAYLOAD_DIR"
  mv "$staging" "$PAYLOAD_DIR/native-runtime"
  trap - EXIT
}

STAGE_PAYLOAD=0
PAYLOAD_ARGS=()
if [ "${VISION_NATIVE_SKIP_PAYLOAD:-}" = "1" ]; then
  echo "WARNING: VISION_NATIVE_SKIP_PAYLOAD=1; building without the runtime payload."
else
  if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
    echo "ERROR: Vision Native requires Apple Silicon macOS."
    exit 1
  fi
  echo "==> Preparing the native runtime payload..."
  prepare_runtime_payload
  STAGE_PAYLOAD=1
  PAYLOAD_ARGS=("VISION_NATIVE_PAYLOAD_DIR=$PAYLOAD_DIR")
fi

echo "==> Generating the Xcode project..."
xcodegen generate --spec "$NATIVE_PATH/project.yml"

if [ -n "$TEAM_ID" ]; then
  echo "==> Signing with personal team $TEAM_ID (automatic signing)."
  SIGNING_ARGS=(
    "DEVELOPMENT_TEAM=$TEAM_ID"
    "CODE_SIGN_STYLE=Automatic"
    -allowProvisioningUpdates
  )
else
  echo "WARNING: VISION_NATIVE_TEAM_ID is not set; signing ad-hoc."
  echo "         Ad-hoc signatures change on every build, so macOS may ask for"
  echo "         Keychain access again after each install (ADR-204, ADR-158)."
  SIGNING_ARGS=(
    "DEVELOPMENT_TEAM="
    "CODE_SIGN_STYLE=Manual"
    "CODE_SIGN_IDENTITY=-"
    "CODE_SIGNING_ALLOWED=YES"
  )
fi

# Release builds ship the aurora shader compiled when this Mac has Xcode's optional Metal
# Toolchain (`xcodebuild -downloadComponent MetalToolchain`); Package.swift reads the variable.
# Without the toolchain the app compiles the shader source when it first needs it.
unset VISION_PRECOMPILE_METAL
PRECOMPILED_SHADER=0
if [ "$CONFIGURATION" = "Release" ] && /usr/bin/xcrun metal --version >/dev/null 2>&1; then
  export VISION_PRECOMPILE_METAL=1
  PRECOMPILED_SHADER=1
  echo "==> Metal Toolchain found: compiling the aurora shader into the app."
fi

echo "==> Building $APP_NAME ($CONFIGURATION)..."
# The payload script rewrites Contents/Resources on every build, but Xcode skips CodeSign
# when no tracked input changed, which leaves a stale seal. A missing bundle makes Xcode
# assemble and sign it again; compiled objects stay cached.
rm -rf "$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app"
# The app is for Apple silicon (project.yml), but that setting does not reach its Swift packages:
# without ARCHS here a Release build compiles every one of them for Intel as well.
xcodebuild \
  -project "$NATIVE_PATH/VisionNative.xcodeproj" \
  -scheme "Vision Native" \
  -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED_DATA" \
  "VISION_NATIVE_VARIANT=$VARIANT" \
  ARCHS=arm64 \
  "${SIGNING_ARGS[@]}" \
  ${PAYLOAD_ARGS[@]+"${PAYLOAD_ARGS[@]}"} \
  build

APP_SRC="$(find_built_app \
  "$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app")" || {
  echo "ERROR: could not find the completed $APP_NAME.app."
  exit 1
}

if [ "$PRECOMPILED_SHADER" = "1" ] &&
  [ -z "$(find "$APP_SRC/Contents/Resources" -name default.metallib -print -quit)" ]; then
  echo "WARNING: the app has no compiled shader (default.metallib); it compiles the source itself."
fi

if [ "$STAGE_PAYLOAD" = "1" ]; then
  # The Swift payload (ADR-272, ADR-280): the migrations, the manifest and the Apple AI helper.
  for staged in runtime/manifest.json runtime/db/migrations/0001_baseline.sql runtime/vision-apple-ai; do
    if [ ! -f "$APP_SRC/Contents/Resources/$staged" ]; then
      echo "ERROR: the built app is missing Contents/Resources/$staged."
      exit 1
    fi
  done
  for unwanted in runtime/vision-backend runtime/tools runtime/dist demo-seed; do
    if [ -e "$APP_SRC/Contents/Resources/$unwanted" ]; then
      echo "ERROR: the built app ships Contents/Resources/$unwanted, which ADR-272 or ADR-280 removed."
      exit 1
    fi
  done
  if ! codesign --verify --strict "$APP_SRC"; then
    echo "ERROR: the built app's signature does not verify after staging the payload."
    exit 1
  fi
fi

if [ -n "$PACKAGE_DIR" ]; then
  # Not named *-arm64-mac.zip: the Electron app's updater installs a file with that name over
  # Vision.app, and this archive holds another app (ADR-287).
  mkdir -p "$PACKAGE_DIR"
  PACKAGE_NAME="${APP_NAME// /-}-$APP_VERSION-arm64"
  echo "==> Packaging $PACKAGE_NAME into $PACKAGE_DIR..."
  ditto -c -k --keepParent "$APP_SRC" "$PACKAGE_DIR/$PACKAGE_NAME.zip"
  DMG_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/vision-native-dmg.XXXXXX")"
  trap 'rm -rf "$DMG_ROOT"' EXIT
  ditto "$APP_SRC" "$DMG_ROOT/$APP_NAME.app"
  ln -s /Applications "$DMG_ROOT/Applications"
  hdiutil create -quiet -ov -volname "$APP_NAME" -srcfolder "$DMG_ROOT" -format UDZO \
    "$PACKAGE_DIR/$PACKAGE_NAME.dmg"
  hdiutil verify -quiet "$PACKAGE_DIR/$PACKAGE_NAME.dmg"
  exit 0
fi

# install_app_bundle quits a running copy, removes only "$APP_DEST" and copies
# the new bundle with ditto.
install_app_bundle "$APP_SRC" "$APP_DEST"

if [ "$COPY_REAL_DATA" = "1" ]; then
  echo "==> Copying Vision's data into $APP_NAME..."
  (cd "$REPO_PATH" && $NATIVE_DATA copy-real --execute)
fi

echo ""
echo "  $APP_NAME installed successfully."
echo "  Open it with:"
echo "    open \"$APP_DEST\""
echo ""
if [ "$VARIANT" = "demo" ]; then
  echo "  It generates its synthetic Demo data in-process on first launch, in"
else
  echo "  It runs its backend in-process on its own SQLite database in"
fi
echo "  ~/Library/Application Support/$APP_NAME/. Your Vision and Vision Demo data are untouched."
if [ "$VARIANT" = "standard" ]; then
  echo "  Copy (or refresh) your Vision data into it: $NATIVE_DATA copy-real --execute"
  echo "  Compare the two afterwards (read-only):    $NATIVE_DATA compare --real"
fi
if [ "$VARIANT" = "demo" ]; then
  echo "  Reset its synthetic dataset with: $NATIVE_DATA demo-reset --execute (then reopen it)."
fi
