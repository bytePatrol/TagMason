#!/bin/bash
#
# release-macos.sh - Authorized Developer ID release of TagMason.
#
# Builds the Release configuration (universal arm64 + x86_64) with
# `xcodebuild archive`, exports it with Developer ID signing (Hardened Runtime,
# secure timestamp, reviewed entitlements, nested TagMasonCore.framework signed
# inside-out by Xcode), then:
#   1. notarizes the app (ZIP submission), staples and verifies it;
#   2. packages TagMason-<version>.app.zip from the stapled app and verifies it;
#   3. builds TagMason-<version>.dmg (UDZO, APFS, app + Applications link),
#      signs, notarizes, staples and verifies the DMG and its enclosed app;
#   4. writes SHA256SUMS.txt and VERDICT.txt.
# Output and evidence go to release/v<version>/<UTC timestamp>/ (git-ignored).
#
# Usage:
#   scripts/release-macos.sh [--skip-tests]
#
# Configuration (required; no defaults are committed). Read from the
# environment or the git-ignored scripts/release.local.env (copy
# scripts/release.local.env.example). Xcode's Release signing team/identity
# come from the git-ignored Config/Signing.local.xcconfig.
#   CODESIGN_IDENTITY        "Developer ID Application: <name> (<TEAM_ID>)"
#   APPLE_TEAM_ID            <TEAM_ID>; must match Release DEVELOPMENT_TEAM
#   NOTARY_KEYCHAIN_PROFILE  profile created by xcrun notarytool store-credentials
#   ALLOW_DIRTY=1            Permit building from a dirty tree (recorded as DIRTY;
#                            never use for a distributed release).
#
# Running this script uploads the app and DMG to Apple's notary service. Only
# run it for an explicitly authorized release; see
# docs/APPLE_SIGNING_AND_NOTARIZATION.md. It never publishes anything:
# tagging and uploading to GitHub are separate, separately authorized steps.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/release-env.sh
source "$ROOT/scripts/release-env.sh"
PROJECT="TagMason.xcodeproj"
SCHEME="TagMason"
APP_NAME="TagMason"

SKIP_TESTS=0
for a in "$@"; do
    case "$a" in
        --skip-tests) SKIP_TESTS=1 ;;
        -h|--help) awk 'NR == 1 { next } /^#/ { print; next } { exit }' "$0"; exit 0 ;;
        *) echo "unknown option: $a" >&2; exit 2 ;;
    esac
done
load_release_env
require_release_env CODESIGN_IDENTITY APPLE_TEAM_ID NOTARY_KEYCHAIN_PROFILE

# Version/build come from the Xcode project (generated from project.yml).
SETTINGS=$(xcodebuild -project "$PROJECT" -target "$APP_NAME" -configuration Release -showBuildSettings 2>/dev/null)
setting() { awk -v k="$1" '$1 == k && $2 == "=" { sub(/^[^=]*= /, ""); print; exit }' <<<"$SETTINGS"; }
VERSION=$(setting MARKETING_VERSION)
BUILD=$(setting CURRENT_PROJECT_VERSION)
MIN_MACOS=$(setting MACOSX_DEPLOYMENT_TARGET)
BUNDLE_ID=$(setting PRODUCT_BUNDLE_IDENTIFIER)
XCODE_TEAM=$(setting DEVELOPMENT_TEAM)
XCODE_IDENTITY=$(setting CODE_SIGN_IDENTITY)
[[ "$XCODE_TEAM" == "$APPLE_TEAM_ID" ]] || { echo "error: Release DEVELOPMENT_TEAM is '${XCODE_TEAM:-unset}', expected APPLE_TEAM_ID; check Config/Signing.local.xcconfig" >&2; exit 1; }
[[ "$XCODE_IDENTITY" == "Developer ID Application"* ]] || { echo "error: Release CODE_SIGN_IDENTITY is '${XCODE_IDENTITY:-unset}', expected a Developer ID Application identity; check Config/Signing.local.xcconfig" >&2; exit 1; }
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -n "$BUILD" ]] || { echo "error: could not read version/build from $PROJECT" >&2; exit 1; }
grep -q "MARKETING_VERSION: \"$VERSION\"" project.yml || { echo "error: project.yml MARKETING_VERSION does not match $PROJECT ($VERSION); run xcodegen generate" >&2; exit 1; }
grep -q "CURRENT_PROJECT_VERSION: \"$BUILD\"" project.yml || { echo "error: project.yml CURRENT_PROJECT_VERSION does not match $PROJECT ($BUILD); run xcodegen generate" >&2; exit 1; }
export EXPECTED_VERSION="$VERSION" EXPECTED_BUILD="$BUILD" EXPECTED_MIN_MACOS="$MIN_MACOS"
ZIP_NAME="$APP_NAME-$VERSION.app.zip"
DMG_NAME="$APP_NAME-$VERSION.dmg"

mkdir -p "$ROOT/release"
LOCK="$ROOT/release/.lock-v$VERSION"
mkdir "$LOCK" 2>/dev/null || { echo "error: another release of v$VERSION appears to be running ($LOCK)" >&2; exit 1; }
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT="$ROOT/release/v$VERSION/$STAMP"
mkdir -p "$OUT"
exec > >(tee -a "$OUT/release.log") 2>&1

step() { echo ""; echo "######## $*  ($(date '+%Y-%m-%d %H:%M:%S %Z'))"; }
die() { echo "RELEASE BLOCKED: $*" >&2; echo "BLOCKED: $*" > "$OUT/VERDICT.txt"; exit 1; }
json_field() { /usr/bin/python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2],""))' "$1" "$2"; }

# ---------------------------------------------------------------- preflight
step "Preflight"
{
    echo "release_started_utc=$STAMP"
    echo "project=$APP_NAME version=$VERSION build=$BUILD bundle_id=$BUNDLE_ID min_macos=$MIN_MACOS"
    echo "xcode_release_signing=team ok, identity ok (from Config/Signing.local.xcconfig)"
    echo "artifacts=$ZIP_NAME $DMG_NAME"
    echo "host=$(scutil --get ComputerName 2>/dev/null || hostname) arch=$(uname -m)"
    sw_vers
    echo "xcode_select=$(xcode-select -p)"
    xcodebuild -version
    echo "git_head=$(git rev-parse HEAD)"
    echo "git_branch=$(git rev-parse --abbrev-ref HEAD)"
    if [[ -n "$(git status --porcelain)" ]]; then echo "git_status=DIRTY"; git status --porcelain; else echo "git_status=clean"; fi
    df -h "$ROOT" | tail -1
} | tee "$OUT/preflight.txt"

if [[ -n "$(git status --porcelain)" && "${ALLOW_DIRTY:-0}" != "1" ]]; then
    die "working tree is dirty; commit first or set ALLOW_DIRTY=1 (will be recorded as DIRTY)"
fi

IDENT_LINE=$(security find-identity -v -p codesigning | grep -F "\"$CODESIGN_IDENTITY\"" | head -1 || true)
[[ -n "$IDENT_LINE" ]] || die "signing identity not found/valid: $CODESIGN_IDENTITY"
[[ "$CODESIGN_IDENTITY" == *"($APPLE_TEAM_ID)" ]] || die "identity is not for team $APPLE_TEAM_ID"
IDENT_SHA1=$(awk '{print $2}' <<<"$IDENT_LINE")
echo "signing_identity=$CODESIGN_IDENTITY sha1=$IDENT_SHA1" | tee -a "$OUT/preflight.txt"
xcrun notarytool history --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --output-format json > /dev/null \
    || die "notarytool cannot use keychain profile $NOTARY_KEYCHAIN_PROFILE"
echo "notary_profile=$NOTARY_KEYCHAIN_PROFILE ok" | tee -a "$OUT/preflight.txt"

DERIVED="$ROOT/release/.derived-v$VERSION"
rm -rf "$DERIVED"   # fresh build every release

# ---------------------------------------------------------------- tests
if [[ $SKIP_TESTS -eq 0 ]]; then
    step "Unit tests (Debug, unsigned)"
    xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination "platform=macOS,arch=$(uname -m)" \
        -derivedDataPath "$DERIVED/test" test CODE_SIGNING_ALLOWED=NO </dev/null > "$OUT/test.log" 2>&1 \
        || { tail -40 "$OUT/test.log"; die "tests failed (see test.log)"; }
    grep -q '✘' "$OUT/test.log" && die "test failures reported (see test.log)"
    grep -E 'Test run with [0-9]+ tests? .*passed|\*\* TEST SUCCEEDED \*\*' "$OUT/test.log" | tee "$OUT/test-summary.txt"
    grep -q 'Test run with [0-9]* tests.* passed' "$OUT/test.log" || die "no passing Swift Testing run found in test.log"
else
    step "Tests skipped (--skip-tests)"
    echo "WARNING: tests were not run by this release" | tee -a "$OUT/preflight.txt"
fi

# ---------------------------------------------------------------- archive + export
step "Archive (Release, universal)"
ARCHIVE="$OUT/$APP_NAME.xcarchive"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED/archive" \
    -archivePath "$ARCHIVE" archive </dev/null > "$OUT/archive.log" 2>&1 \
    || { tail -40 "$OUT/archive.log"; die "archive failed (see archive.log)"; }
tail -2 "$OUT/archive.log"

step "Export (Developer ID, manual signing)"
cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>developer-id</string>
    <key>destination</key><string>export</string>
    <key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>$IDENT_SHA1</string>
    <key>teamID</key><string>$APPLE_TEAM_ID</string>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/export" \
    -exportOptionsPlist "$OUT/ExportOptions.plist" </dev/null > "$OUT/export.log" 2>&1 \
    || { tail -40 "$OUT/export.log"; die "export failed (see export.log)"; }
[[ -d "$OUT/export/$APP_NAME.app" ]] || die "exported app not found"

STAGE="$OUT/stage"; mkdir -p "$STAGE"
APP="$STAGE/$APP_NAME.app"
ditto "$OUT/export/$APP_NAME.app" "$APP"

step "Verify signed app + launch smoke test (pre-notarization)"
"$ROOT/scripts/verify-release.sh" app "$APP" > "$OUT/verify-app-signed.txt" 2>&1 \
    || { cat "$OUT/verify-app-signed.txt"; die "signed app verification failed (see verify-app-signed.txt)"; }
cat "$OUT/verify-app-signed.txt"
codesign -d --verbose=4 "$APP" > "$OUT/codesign-app.txt" 2>&1
codesign -d --entitlements - --xml "$APP" > "$OUT/entitlements-app.plist" 2>/dev/null

# ---------------------------------------------------------------- notarize helpers
notarize() {   # <artifact> <label>
    local art="$1" label="$2"
    local res="$OUT/notary-$label-submit.json"
    echo "Submitting $(basename "$art") to Apple notary service..."
    # Never auto-retry an upload; keep the response even on failure.
    if ! xcrun notarytool submit "$art" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" \
            --wait --timeout 2h --output-format json > "$res" 2> "$OUT/notary-$label-submit.stderr"; then
        cat "$OUT/notary-$label-submit.stderr" >&2 || true
        cat "$res" >&2 || true
        local sid; sid=$(json_field "$res" id 2>/dev/null || true)
        die "notarytool submit for $label did not complete cleanly (submission id: ${sid:-unknown}); query it with 'xcrun notarytool info <id>' before any new upload"
    fi
    local id status
    id=$(json_field "$res" id); status=$(json_field "$res" status)
    echo "$label: submission_id=$id status=$status" | tee -a "$OUT/notary-submissions.txt"
    local i
    for i in 1 2 3; do
        xcrun notarytool log "$id" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" "$OUT/notary-$label-log.json" >/dev/null 2>&1 && break
        sleep $((i * 10))
    done
    [[ -f "$OUT/notary-$label-log.json" ]] || die "could not retrieve notary log for $id"
    [[ "$status" == "Accepted" ]] || die "notarization of $label: $status (see notary-$label-log.json)"
    local issues
    issues=$(/usr/bin/python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); i=d.get("issues") or []; print(len(i)); [print(" ", x.get("severity"), x.get("path"), x.get("message")) for x in i]' "$OUT/notary-$label-log.json")
    echo "$label notary log issues: $issues"
    [[ "$(head -1 <<<"$issues")" == "0" ]] || die "notary log for $label reports issues; resolve or obtain owner acceptance"
}

staple() {     # <artifact>
    local i
    for i in 1 2 3; do
        xcrun stapler staple "$1" && xcrun stapler validate "$1" && return 0
        echo "stapling attempt $i failed; retrying" >&2; sleep $((i * 15))
    done
    die "stapling failed for $1"
}

# ---------------------------------------------------------------- notarize app
step "Notarize + staple app (ZIP submission)"
ditto -c -k --keepParent "$APP" "$OUT/app-submission.zip"
notarize "$OUT/app-submission.zip" app
rm -f "$OUT/app-submission.zip"   # submission container only; not distributed
staple "$APP"
"$ROOT/scripts/verify-release.sh" app "$APP" --notarized --no-launch > "$OUT/verify-app-notarized.txt" 2>&1 \
    || { cat "$OUT/verify-app-notarized.txt"; die "notarized app verification failed"; }
cat "$OUT/verify-app-notarized.txt"

# ---------------------------------------------------------------- ZIP
step "Package $ZIP_NAME from stapled app"
ZIP="$OUT/$ZIP_NAME"
ditto -c -k --keepParent "$APP" "$ZIP"
"$ROOT/scripts/verify-release.sh" zip "$ZIP" > "$OUT/verify-zip.txt" 2>&1 \
    || { cat "$OUT/verify-zip.txt"; die "final ZIP verification failed (see verify-zip.txt)"; }
cat "$OUT/verify-zip.txt"

# ---------------------------------------------------------------- DMG
step "Build $DMG_NAME from stapled app"
DMG_SRC="$OUT/dmg-src"; mkdir -p "$DMG_SRC"
ditto "$APP" "$DMG_SRC/$APP_NAME.app"
ln -s /Applications "$DMG_SRC/Applications"
DMG="$OUT/$DMG_NAME"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$DMG_SRC" -fs APFS -format UDZO \
    -imagekey zlib-level=9 "$DMG" > "$OUT/dmg.log" 2>&1 || { cat "$OUT/dmg.log"; die "hdiutil create failed"; }
rm -rf "$DMG_SRC"
hdiutil verify "$DMG" 2>&1 | tail -1

step "Sign DMG"
codesign --force --sign "$IDENT_SHA1" --timestamp "$DMG"
codesign --verify --strict --verbose=2 "$DMG"

step "Notarize + staple DMG"
notarize "$DMG" dmg
staple "$DMG"

# ---------------------------------------------------------------- final gates
step "Final verification of delivered DMG"
"$ROOT/scripts/verify-release.sh" dmg "$DMG" > "$OUT/verify-dmg.txt" 2>&1 \
    || { cat "$OUT/verify-dmg.txt"; die "final DMG verification failed (see verify-dmg.txt)"; }
cat "$OUT/verify-dmg.txt"

step "Hash"
( cd "$OUT" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" | tee SHA256SUMS.txt )
{
    echo "PASS"
    echo "version=$VERSION build=$BUILD commit=$(git rev-parse HEAD)"
    for f in "$DMG" "$ZIP"; do
        echo "artifact=$f size_bytes=$(stat -f %z "$f") sha256=$(shasum -a 256 "$f" | awk '{print $1}')"
    done
    cat "$OUT/notary-submissions.txt"
} > "$OUT/VERDICT.txt"
rm -rf "$DERIVED"

step "Release PASS"
cat "$OUT/VERDICT.txt"
echo "Evidence: $OUT"
echo "Not published. Tagging and GitHub upload are separate, explicitly authorized steps."
