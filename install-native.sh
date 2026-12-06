#!/usr/bin/env bash
set -euo pipefail

# Build Vision Native (apps/native/, ADR-204) in Release, stage its runtime payload
# (the SQLite migrations, the Apple Foundation Models helper and the synthetic Demo seed
# database) into the app, and install it to /Applications. Since ADR-272 the payload ships
# no Bun: the app runs its backend in-process. Building the Demo seed still uses Bun and the
# TypeScript database tool, from a temporary Electron payload that is not installed.
#
# VISION_NATIVE_VARIANT picks the build (phase 1e):
#   demo (default) -> /Applications/Vision Native Demo.app, data in
#                     ~/Library/Application Support/Vision Native Demo
#   standard       -> /Applications/Vision Native.app, data in
#                     ~/Library/Application Support/Vision Native
#
# VISION_NATIVE_SKIP_PAYLOAD=1 builds without a payload (the app then explains how to
# provide one). The payload uses the same prepare script as install-demo.sh, with
# VISION_NATIVE_PAYLOAD_KIND=swift: no Bun, no compiled backend, no Bun tools and no
# frontend build.
#
# Options:
#   --debug    build the Debug configuration. A Debug Demo starts in the native-only mode
#              (ADR-211); launch it with VISION_NATIVE_WEB_FREE=0 for the retained web page.
#   --measure  implies --debug; after installing, runs the end-to-end smoke CI runs for the
#              native-only and retained modes (and the Electron Vision Demo when it is
#              installed) and prints their memory side by side. It quits the apps it starts.
#   --copy-real-data
#              standard variant only: after installing, copy Vision's database and attachments
#              into Vision Native (`bun run native:copy-real -- --execute`). Vision is only
#              read; Vision Native's previous data is kept as a `.previous-<hex>` generation.

CONFIGURATION=Release
MEASURE=0
COPY_REAL_DATA=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIGURATION=Debug ;;
    --measure) CONFIGURATION=Debug; MEASURE=1 ;;
    --copy-real-data) COPY_REAL_DATA=1 ;;
    *)
      echo "ERROR: unknown option $arg (use --debug, --measure or --copy-real-data)."
      exit 1
      ;;
  esac
done

REPO_PATH="$(cd "$(dirname "$0")" && pwd)"
NATIVE_PATH="$REPO_PATH/apps/native"
ELECTRON_DIR="$REPO_PATH/packaging/electron"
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
DERIVED_DATA="$NATIVE_PATH/build"
PAYLOAD_DIR="$NATIVE_PATH/build/payload"
LOCAL_XCCONFIG="$NATIVE_PATH/Config/Local.xcconfig"
VISION_INSTALLER_COMMAND="./install-native.sh"
export VISION_INSTALLER_COMMAND
TEAM_ID="${VISION_NATIVE_TEAM_ID:-}"

# shellcheck source=scripts/lib/mac-install.sh
source "$REPO_PATH/scripts/lib/mac-install.sh"

echo "==> Vision Native builder"
echo "    Repo: $REPO_PATH"
echo "    Variant: $VARIANT ($APP_NAME), $CONFIGURATION"
if [ "$MEASURE" = "1" ] && { [ "$VARIANT" != "demo" ] || [ "${VISION_NATIVE_SKIP_PAYLOAD:-}" = "1" ]; }; then
  echo "ERROR: --measure needs the Demo variant with its payload."
  exit 1
fi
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

STAGE_PAYLOAD=0
PAYLOAD_ARGS=()
if [ "${VISION_NATIVE_SKIP_PAYLOAD:-}" = "1" ]; then
  echo "WARNING: VISION_NATIVE_SKIP_PAYLOAD=1; building without the runtime payload."
else
  # shellcheck source=scripts/lib/native-mac-build.sh
  source "$REPO_PATH/scripts/lib/native-mac-build.sh"
  trap cleanup_native_macos_build EXIT

  # Locked dependencies and the frontend build, exactly as install-demo.sh prepares them.
  prepare_native_macos_build

  echo "==> Preparing the native runtime payload..."
  mkdir -p "$PAYLOAD_DIR"
  cd "$ELECTRON_DIR"
  bun build.ts
  VISION_NATIVE_PAYLOAD_KIND=swift VISION_NATIVE_RUNTIME_DESTINATION="$PAYLOAD_DIR/native-runtime" \
    node out/scripts/prepare-native-runtime.js

  echo "==> Building the synthetic Demo seed..."
  # The seed builder migrates and loads the seed with the TypeScript database tool, which
  # only the Electron payload ships; that payload is built in a temporary directory and
  # removed. It holds the same db/migrations as the Swift payload.
  SEED_PAYLOAD_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/vision-native-seed-payload.XXXXXX")"
  VISION_NATIVE_PAYLOAD_KIND=electron VISION_NATIVE_RUNTIME_DESTINATION="$SEED_PAYLOAD_PARENT/native-runtime" \
    node out/scripts/prepare-native-runtime.js
  VISION_NATIVE_PAYLOAD_ROOT="$SEED_PAYLOAD_PARENT/native-runtime" \
    node out/scripts/build-demo-seed.js
  rm -rf "$SEED_PAYLOAD_PARENT"
  rm -rf "$PAYLOAD_DIR/demo-seed"
  ditto "$ELECTRON_DIR/demo-seed" "$PAYLOAD_DIR/demo-seed"
  cd "$REPO_PATH"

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

echo "==> Building $APP_NAME ($CONFIGURATION)..."
# The payload script rewrites Contents/Resources on every build, but Xcode skips CodeSign
# when no tracked input changed, which leaves a stale seal. A missing bundle makes Xcode
# assemble and sign it again; compiled objects stay cached.
rm -rf "$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app"
xcodebuild \
  -project "$NATIVE_PATH/VisionNative.xcodeproj" \
  -scheme "Vision Native" \
  -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED_DATA" \
  "VISION_NATIVE_VARIANT=$VARIANT" \
  "${SIGNING_ARGS[@]}" \
  ${PAYLOAD_ARGS[@]+"${PAYLOAD_ARGS[@]}"} \
  build

APP_SRC="$(find_built_app \
  "$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app")" || {
  echo "ERROR: could not find the completed $APP_NAME.app."
  exit 1
}

if [ "$STAGE_PAYLOAD" = "1" ]; then
  # The Swift payload (ADR-272) and the seed.
  for staged in runtime/manifest.json runtime/db/migrations/0001_baseline.sql \
    demo-seed/manifest.json demo-seed/vision-demo.sqlite3; do
    if [ ! -f "$APP_SRC/Contents/Resources/$staged" ]; then
      echo "ERROR: the built app is missing Contents/Resources/$staged."
      exit 1
    fi
  done
  for unwanted in runtime/vision-backend runtime/tools runtime/dist; do
    if [ -e "$APP_SRC/Contents/Resources/$unwanted" ]; then
      echo "ERROR: the built app ships Contents/Resources/$unwanted, which ADR-272 removed."
      exit 1
    fi
  done
  if ! codesign --verify --strict "$APP_SRC"; then
    echo "ERROR: the built app's signature does not verify after staging the payload."
    exit 1
  fi
fi

# install_app_bundle quits a running copy, removes only "$APP_DEST" and copies
# the new bundle with ditto.
install_app_bundle "$APP_SRC" "$APP_DEST"

if [ "$COPY_REAL_DATA" = "1" ]; then
  echo "==> Copying Vision's data into $APP_NAME..."
  (cd "$REPO_PATH" && bun scripts/native-data.ts copy-real --execute)
fi

echo ""
echo "  $APP_NAME installed successfully."
echo "  Open it with:"
echo "    open \"$APP_DEST\""
echo ""
if [ "$VARIANT" = "demo" ]; then
  echo "  It starts its own backend on a synthetic Demo SQLite database in"
else
  echo "  It runs its backend in-process on its own SQLite database in"
fi
echo "  ~/Library/Application Support/$APP_NAME/. Your Vision and Vision Demo data are untouched."
if [ "$VARIANT" = "standard" ]; then
  echo "  Copy (or refresh) your Vision data into it: bun run native:copy-real -- --execute"
  echo "  Compare the two afterwards (read-only):    bun run native:compare -- --real"
fi
if [ "$VARIANT" = "demo" ]; then
  echo "  Reset its synthetic dataset with: bun run demo:reset-vision-native (then reopen it)."
fi
if [ "$CONFIGURATION" = "Debug" ] && [ "$VARIANT" = "demo" ]; then
  echo "  Debug build: it starts native-only (no web view). For the retained web page:"
  echo "    VISION_NATIVE_WEB_FREE=0 \"$APP_DEST/Contents/MacOS/$APP_NAME\""
fi

if [ "$MEASURE" = "1" ]; then
  MEASURE_DIR="$NATIVE_PATH/build/memory-$(date +%Y%m%d-%H%M%S)"
  SMOKE="$REPO_PATH/.github/scripts/native-e2e-smoke.sh"
  echo ""
  echo "==> Measuring memory (synthetic Demo data; results in $MEASURE_DIR)..."
  mkdir -p "$MEASURE_DIR"
  modes=(native retained)
  [ -d "/Applications/Vision Demo.app" ] && modes+=(electron)
  for mode in "${modes[@]}"; do
    app="$APP_DEST"
    [ "$mode" = "electron" ] && app="/Applications/Vision Demo.app"
    echo "--> $mode"
    bash "$SMOKE" "$app" "$MEASURE_DIR" "$mode" >"$MEASURE_DIR/run-$mode.log" 2>&1 \
      || echo "    $mode did not reach its ready state; see $MEASURE_DIR/run-$mode.log"
  done
  echo ""
  echo "  Memory after startup, MB (Activity Monitor's Memory column is the footprint):"
  printf '  %-10s %12s %12s %16s %10s\n' mode footprint main-RSS "app+backend+db" processes
  # KiB -> MB; a missing value prints "?".
  mb() { [ -n "$1" ] && echo $(($1 / 1024)) || echo "?"; }
  for mode in "${modes[@]}"; do
    metrics="$MEASURE_DIR/metrics-$mode.txt"
    [ -f "$metrics" ] || { printf '  %-10s %s\n' "$mode" "no result"; continue; }
    value() { sed -n "s/^$1=//p" "$metrics"; }
    # `footprint` prints the app's physical footprint, which leaves shared system libraries out.
    footprint="$(sed -n 's/.*[Ff]ootprint:[[:space:]]*\([0-9.]*[[:space:]]*[KMG]B\).*/\1/p' \
      "$MEASURE_DIR/footprint-$mode.txt" 2>/dev/null | head -n 1 || true)"
    printf '  %-10s %12s %12s %16s %10s\n' "$mode" "${footprint:-?}" \
      "$(mb "$(value app_rss_kib)")" "$(mb "$(value app_tree_rss_kib)")" "$(value processes)"
  done
  echo ""
  echo "  Per-mode details (footprint, vmmap summary, logs, screenshot): $MEASURE_DIR"
fi
