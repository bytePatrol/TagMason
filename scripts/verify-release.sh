#!/bin/bash
#
# verify-release.sh - Independent verification of a TagMason Developer ID release.
#
# Usage:
#   scripts/verify-release.sh app <TagMason.app> [--notarized] [--no-launch]
#   scripts/verify-release.sh zip <TagMason-x.y.z.app.zip>
#   scripts/verify-release.sh dmg <TagMason-x.y.z.dmg>
#
#   app   Verify signatures (Developer ID team, Hardened Runtime, secure
#         timestamp), reviewed entitlements, nested code, architectures,
#         deployment target and linkage, then launch-smoke the app.
#         --notarized additionally requires a stapled ticket, Gatekeeper
#         acceptance as "Notarized Developer ID" and syspolicy_check.
#   zip   Extract the final ZIP into a fresh directory, verify the enclosed app
#         (`app --notarized`), then assess a quarantined copy with Gatekeeper.
#   dmg   Verify the final DMG (hdiutil verify, Developer ID signature, stapled
#         ticket, Gatekeeper "open" assessment), mount it read-only at a fresh
#         mount point, check its layout and run `app --notarized` on the
#         enclosed app, then repeat the Gatekeeper checks on a quarantined copy
#         of the image. Quarantine is never removed.
#
# Environment (optional exact-match gates; release-macos.sh sets them):
#   EXPECTED_VERSION    CFBundleShortVersionString
#   EXPECTED_BUILD      CFBundleVersion
#   EXPECTED_ARCHS      default "arm64 x86_64" (universal)
#   EXPECTED_MIN_MACOS  default 14.0
#   APPLE_TEAM_ID       required; from the environment or the git-ignored
#                       scripts/release.local.env (see release.local.env.example)
#   LAUNCH_SECONDS      smoke-test run time, default 8
#
# Exits non-zero on the first failed gate. Never modifies the artifact under test.
#
set -euo pipefail

: "${EXPECTED_BUNDLE_ID:=com.ryan.TagMason}"
: "${EXPECTED_VERSION:=}"
: "${EXPECTED_BUILD:=}"
: "${EXPECTED_ARCHS:=arm64 x86_64}"
: "${EXPECTED_MIN_MACOS:=14.0}"
: "${LAUNCH_SECONDS:=8}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/release-env.sh
source "$SCRIPT_DIR/release-env.sh"
load_release_env
require_release_env APPLE_TEAM_ID
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
REVIEWED_ENTITLEMENTS="$ROOT/TagMason/TagMason.entitlements"
APP_NAME="TagMason"

DEVELOPER_ID_REQ='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'

pass() { echo "  [PASS] $*"; }
info() { echo "  [INFO] $*"; }
fail() { echo "  [FAIL] $*" >&2; exit 1; }
section() { echo ""; echo "== $*"; }

MODE="${1:-}"; TARGET="${2:-}"
[[ $# -ge 2 ]] && shift 2 || { awk 'NR == 1 { next } /^#/ { print; next } { exit }' "$0"; exit 2; }
NOTARIZED=0; LAUNCH=1
for a in "$@"; do
    case "$a" in
        --notarized) NOTARIZED=1 ;;
        --no-launch) LAUNCH=0 ;;
        *) echo "unknown option: $a" >&2; exit 2 ;;
    esac
done
[[ -e "$TARGET" ]] || fail "not found: $TARGET"
TARGET="$(cd "$(dirname "$TARGET")" && pwd -P)/$(basename "$TARGET")"

TMP_ROOT="$(cd "$(mktemp -d -t tagmason-verify)" && pwd -P)"
mounts_under_tmp() { mount | awk -v r="$TMP_ROOT/" 'index($0, " on " r) { sub(/^.* on /, ""); sub(/ \(.*$/, ""); print }'; }
cleanup() {
    # Detach any read-only test mounts, never delete into a mounted image,
    # and keep the script's real exit status.
    local rc=$? m i
    set +e
    [[ -n "${SMOKE_PID:-}" ]] && kill "$SMOKE_PID" 2>/dev/null
    for i in 1 2 3; do
        while IFS= read -r m; do
            [[ -n "$m" ]] && { hdiutil detach "$m" -quiet >/dev/null 2>&1 || hdiutil detach "$m" -force -quiet >/dev/null 2>&1; }
        done < <(mounts_under_tmp)
        [[ -z "$(mounts_under_tmp)" ]] && break
        sleep 2
    done
    if [[ -z "$(mounts_under_tmp)" ]]; then
        rm -rf "$TMP_ROOT"
    else
        echo "warning: could not detach test mounts under $TMP_ROOT; leaving it in place" >&2
    fi
    exit "$rc"
}
trap cleanup EXIT

plist_get() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }

# Quarantine value as set by a browser download (flag 0083 = downloaded, not yet approved).
quarantine() { xattr -w com.apple.quarantine "0083;$(printf '%x' "$(date +%s)");Safari;$(uuidgen)" "$1"; }

assess_execute() {   # <app> <label>
    local out
    out=$(spctl --assess --type execute --verbose=4 "$1" 2>&1) || { echo "$out" | sed 's/^/    /'; fail "Gatekeeper rejected $2"; }
    echo "$out" | sed 's/^/    /'
    grep -q 'source=Notarized Developer ID' <<<"$out" || fail "$2 not assessed as Notarized Developer ID"
    pass "Gatekeeper (execute) accepts $2: Notarized Developer ID"
}

assess_open() {      # <dmg> <label>
    local out
    out=$(spctl --assess --type open --context context:primary-signature --verbose=4 "$1" 2>&1) \
        || { echo "$out" | sed 's/^/    /'; fail "Gatekeeper rejected $2"; }
    echo "$out" | sed 's/^/    /'
    grep -q 'source=Notarized Developer ID' <<<"$out" || fail "$2 not assessed as Notarized Developer ID"
    pass "Gatekeeper (open) accepts $2: Notarized Developer ID"
}

check_signed_by_team() {   # <path> <label> ; prints signature details
    local SI
    codesign --verify --strict --verbose=2 "$1" >/dev/null 2>&1 || fail "$2: signature invalid"
    codesign --verify --strict -R="$DEVELOPER_ID_REQ" "$1" >/dev/null 2>&1 || fail "$2: does not satisfy Developer ID requirement"
    SI=$(codesign -dvv "$1" 2>&1)
    grep -q "^TeamIdentifier=$APPLE_TEAM_ID\$" <<<"$SI" || fail "$2: TeamIdentifier is not $APPLE_TEAM_ID"
    grep -q "^Authority=Developer ID Application: .*($APPLE_TEAM_ID)\$" <<<"$SI" || fail "$2: not signed by Developer ID Application ($APPLE_TEAM_ID)"
    grep -q '^Timestamp=' <<<"$SI" || fail "$2: secure timestamp missing"
    printf '%s\n' "$SI"
}

# --------------------------------------------------------------------------
verify_app() {   # <app> <notarized 0|1> <launch 0|1>
    local APP="$1" WANT_NOTARIZED="$2" WANT_LAUNCH="$3"
    [[ -d "$APP" && "$APP" == *.app ]] || fail "not an app bundle: $APP"
    local PLIST="$APP/Contents/Info.plist"
    local EXE BUNDLE_ID VERSION BUILD MINOS
    EXE=$(plist_get "$PLIST" CFBundleExecutable)
    BUNDLE_ID=$(plist_get "$PLIST" CFBundleIdentifier)
    VERSION=$(plist_get "$PLIST" CFBundleShortVersionString)
    BUILD=$(plist_get "$PLIST" CFBundleVersion)
    MINOS=$(plist_get "$PLIST" LSMinimumSystemVersion)

    section "App: $APP"
    info "CFBundleIdentifier=$BUNDLE_ID version=$VERSION build=$BUILD LSMinimumSystemVersion=$MINOS"
    [[ "$BUNDLE_ID" == "$EXPECTED_BUNDLE_ID" ]] || fail "unexpected bundle id $BUNDLE_ID"
    [[ "$EXE" == "$APP_NAME" ]] || fail "unexpected executable $EXE"
    [[ -z "$EXPECTED_VERSION" || "$VERSION" == "$EXPECTED_VERSION" ]] || fail "version $VERSION, expected $EXPECTED_VERSION"
    [[ -z "$EXPECTED_BUILD" || "$BUILD" == "$EXPECTED_BUILD" ]] || fail "build $BUILD, expected $EXPECTED_BUILD"
    [[ "$MINOS" == "$EXPECTED_MIN_MACOS" ]] || fail "LSMinimumSystemVersion $MINOS, expected $EXPECTED_MIN_MACOS"
    pass "Info.plist identity/version/minimum macOS"

    section "Top-level signature"
    codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | sed 's/^/    /'
    pass "codesign --verify --deep --strict"
    local SI; SI=$(check_signed_by_team "$APP" "app")
    grep -E '^(Identifier|Format|CodeDirectory|Authority|Timestamp|TeamIdentifier|Runtime Version)' <<<"$SI" | sed 's/^/    /'
    grep -Eq '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime' <<<"$SI" || fail "Hardened Runtime flag missing on app"
    pass "Developer ID ($APPLE_TEAM_ID), Hardened Runtime, secure timestamp"

    section "Entitlements (main app)"
    local ENT want got
    ENT=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null || true)
    canon() { /usr/bin/python3 -I -c 'import json,plistlib,sys; d=sys.stdin.buffer.read(); print(json.dumps(plistlib.loads(d) if d.strip() else {}, sort_keys=True))'; }
    want=$(canon < "$REVIEWED_ENTITLEMENTS")
    got=$(printf '%s' "$ENT" | canon 2>/dev/null || echo '{}')
    info "signed entitlements: $got"
    [[ "$want" == "$got" ]] || fail "entitlements differ from reviewed $REVIEWED_ENTITLEMENTS ($want)"
    grep -q 'get-task-allow' <<<"$ENT" && fail "get-task-allow present"
    pass "entitlements match reviewed TagMason.entitlements; no get-task-allow"

    section "Nested code"
    local f rel n=0 fs
    while IFS= read -r -d '' f; do
        file -b "$f" | grep -q 'Mach-O' || continue
        rel="${f#"$APP"/}"; n=$((n + 1))
        codesign --verify --strict "$f" >/dev/null 2>&1 || fail "$rel: invalid signature"
        fs=$(codesign -dvv "$f" 2>&1)
        grep -q "^TeamIdentifier=$APPLE_TEAM_ID\$" <<<"$fs" || fail "$rel: TeamIdentifier is not $APPLE_TEAM_ID"
        grep -q '^Timestamp=' <<<"$fs" || fail "$rel: secure timestamp missing"
        codesign -d --entitlements - --xml "$f" 2>/dev/null | grep -q 'get-task-allow' && fail "$rel: get-task-allow present"
        local archs; archs=$(lipo -archs "$f")
        for a in $EXPECTED_ARCHS; do grep -qw "$a" <<<"$archs" || fail "$rel: missing architecture $a (has: $archs)"; done
        local minos; minos=$(otool -l "$f" | awk '/LC_BUILD_VERSION/{b=1} b && /minos/{print $2; exit}')
        [[ "$minos" == "$EXPECTED_MIN_MACOS" ]] || fail "$rel: minos $minos, expected $EXPECTED_MIN_MACOS"
        local bad; bad=$(otool -L "$f" | awk '/^\t/ {print $1}' | grep -E '^(/opt/|/usr/local/|/Users/|/private/|/tmp/)' || true)
        [[ -z "$bad" ]] || fail "$rel: links against development path(s): $bad"
        info "$rel  archs=[$archs] minos=$minos"
    done < <(find "$APP/Contents" -type f -print0)
    [[ $n -ge 1 ]] || fail "no Mach-O code found"
    # Bundled frameworks are verified as whole bundles too.
    for f in "$APP"/Contents/Frameworks/*.framework; do
        [[ -e "$f" ]] || continue
        check_signed_by_team "$f" "${f#"$APP"/}" >/dev/null
        info "${f#"$APP"/}: bundle signature valid"
    done
    # No stray executables outside the expected locations.
    local stray; stray=$(find "$APP/Contents" -type f -perm +111 ! -path "*/Contents/MacOS/*" ! -path "*/Contents/Frameworks/*" -print || true)
    [[ -z "$stray" ]] || fail "unexpected executable file(s): $stray"
    pass "$n Mach-O file(s): team $APPLE_TEAM_ID, timestamped, [$EXPECTED_ARCHS], minos $EXPECTED_MIN_MACOS, no dev paths"

    if [[ "$WANT_NOTARIZED" == 1 ]]; then
        section "Notarization ticket + Gatekeeper"
        xcrun stapler validate "$APP" 2>&1 | sed 's/^/    /'
        pass "stapler validate"
        assess_execute "$APP" "app"
        if command -v syspolicy_check >/dev/null 2>&1; then
            syspolicy_check distribution "$APP" 2>&1 | sed 's/^/    /'
            pass "syspolicy_check distribution"
        fi
    fi

    if [[ "$WANT_LAUNCH" == 1 ]]; then
        section "Launch smoke test (${LAUNCH_SECONDS}s)"
        local start; start=$(date +%s)
        local before; before=$(ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -c "^$APP_NAME" || true)
        "$APP/Contents/MacOS/$APP_NAME" > "$TMP_ROOT/launch.log" 2>&1 &
        SMOKE_PID=$!
        sleep "$LAUNCH_SECONDS"
        kill -0 "$SMOKE_PID" 2>/dev/null || { cat "$TMP_ROOT/launch.log" >&2; fail "app exited during smoke test"; }
        pass "app process $SMOKE_PID running after ${LAUNCH_SECONDS}s"
        kill -TERM "$SMOKE_PID" 2>/dev/null || true
        wait "$SMOKE_PID" 2>/dev/null || true
        SMOKE_PID=""
        sleep 2
        local after; after=$(ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -c "^$APP_NAME" || true)
        [[ "$after" -le "$before" ]] || fail "new $APP_NAME crash report(s) in ~/Library/Logs/DiagnosticReports"
        pass "no crash report generated (since $(date -r "$start" '+%H:%M:%S'))"
    fi
}

# --------------------------------------------------------------------------
verify_zip() {
    local ZIP="$1"
    section "ZIP: $ZIP"
    local X="$TMP_ROOT/zip"; mkdir -p "$X"
    ditto -x -k "$ZIP" "$X"
    local top; top=$(ls -A "$X")
    [[ "$top" == "$APP_NAME.app" ]] || fail "ZIP must contain only $APP_NAME.app (found: $top)"
    pass "ZIP contains $APP_NAME.app only"
    verify_app "$X/$APP_NAME.app" 1 "$LAUNCH"

    section "Quarantined copy of ZIP contents"
    local Q="$TMP_ROOT/zipq"; mkdir -p "$Q"
    cp "$ZIP" "$Q/download.zip"; quarantine "$Q/download.zip"
    ditto -x -k "$Q/download.zip" "$Q/x"
    quarantine "$Q/x/$APP_NAME.app"
    xattr -p com.apple.quarantine "$Q/x/$APP_NAME.app" | sed 's/^/    quarantine: /'
    assess_execute "$Q/x/$APP_NAME.app" "quarantined app from ZIP"
}

attach_readonly() {   # <dmg> <mountpoint>
    mkdir -p "$2"
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$2" "$1" >/dev/null 2>&1 || fail "could not mount $1 read-only"
}

verify_dmg() {
    local DMG="$1"
    section "DMG: $DMG"
    hdiutil verify "$DMG" 2>&1 | tail -1 | sed 's/^/    /'
    pass "hdiutil verify"
    local SI; SI=$(check_signed_by_team "$DMG" "DMG")
    grep -E '^(Identifier|Format|Authority|Timestamp|TeamIdentifier)' <<<"$SI" | sed 's/^/    /'
    pass "DMG signed by Developer ID ($APPLE_TEAM_ID) with secure timestamp"
    xcrun stapler validate "$DMG" 2>&1 | sed 's/^/    /'
    pass "stapler validate (DMG)"
    assess_open "$DMG" "DMG"

    section "Mounted read-only at fresh mount point"
    local MP="$TMP_ROOT/mnt"
    attach_readonly "$DMG" "$MP"
    local entries; entries=$(ls -A "$MP" | grep -v '^\.' | sort | tr '\n' ' ')
    [[ "$entries" == "Applications $APP_NAME.app " ]] || fail "unexpected DMG contents: $entries"
    [[ -L "$MP/Applications" && "$(readlink "$MP/Applications")" == "/Applications" ]] || fail "Applications symlink missing/wrong"
    pass "DMG layout: $APP_NAME.app + Applications -> /Applications"
    verify_app "$MP/$APP_NAME.app" 1 "$LAUNCH"
    hdiutil detach "$MP" -quiet || hdiutil detach "$MP" -force -quiet

    section "Quarantined copy of DMG"
    local Q="$TMP_ROOT/dmgq"; mkdir -p "$Q"
    cp "$DMG" "$Q/download.dmg"; quarantine "$Q/download.dmg"
    xattr -p com.apple.quarantine "$Q/download.dmg" | sed 's/^/    quarantine: /'
    assess_open "$Q/download.dmg" "quarantined DMG"
    attach_readonly "$Q/download.dmg" "$Q/mnt"
    assess_execute "$Q/mnt/$APP_NAME.app" "app inside quarantined DMG"
    xcrun stapler validate "$Q/mnt/$APP_NAME.app" >/dev/null 2>&1 || fail "app inside quarantined DMG lacks stapled ticket"
    pass "app inside quarantined DMG has stapled ticket"
}

case "$MODE" in
    app) verify_app "$TARGET" "$NOTARIZED" "$LAUNCH" ;;
    zip) verify_zip "$TARGET" ;;
    dmg) verify_dmg "$TARGET" ;;
    *) echo "unknown mode: $MODE (app|zip|dmg)" >&2; exit 2 ;;
esac
echo ""
echo "VERIFY PASS: $MODE $TARGET"
