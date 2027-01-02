#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export LC_ALL=C
source Scripts/signing.zsh

if (( $# == 0 )); then
    harness_load_team
    identity=$(harness_signing_identity)
    name="Harness Desk"
    output="$harness_candidate"
    archive="HarnessDesk-$harness_version.zip"
elif (( $# == 1 )) && [[ "$1" == --local ]]; then
    name="Harness Desk Local"
    output="$PWD/dist/local"
    seal=(--sign -)
    rule="identifier \"$harness_identifier.local\""
    # macOS ties permissions and Keychain access to the signature, and an ad hoc
    # one changes with every build. Sign with the maintainer's certificate once a
    # team is set. Stop if it is missing: an ad hoc build would lose both.
    if [[ -n "${HARNESS_TEAM_ID:-}" || -s .local/team-id ]]; then
        harness_load_team
        identity=$(harness_signing_identity)
        seal=(--sign "$identity" --timestamp)
        rule+=" and anchor apple generic and certificate leaf[subject.OU] = \"$harness_team\""
    fi
else
    print -u2 "Usage: Scripts/package.sh [--local]"
    exit 2
fi

export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
swift build -c release --scratch-path .build/production
mkdir -p "$output"
stage=$(mktemp -d "$output/.harnessdesk.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/$name.app"
installed="$output/$name.app"
plist="$app/Contents/Info.plist"
exe="$app/Contents/MacOS/HarnessDesk"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Strip the Swift object-file debug map from the copy before signing it.
xcrun strip -S -o "$exe" .build/production/release/HarnessDesk
if /usr/bin/grep -aqE '/Users/|/private/var/folders/' "$exe"; then
    print -u2 "Unexpected local paths in the packaged executable."
    exit 1
fi
cp Scripts/Info.plist "$plist"
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" Scripts/Icon.swift "$stage/HarnessDesk.iconset"
iconutil -c icns "$stage/HarnessDesk.iconset" -o "$app/Contents/Resources/HarnessDesk.icns"
if [[ "${1:-}" == --local ]]; then
    plutil -replace CFBundleIdentifier -string "$harness_identifier.local" "$plist"
    plutil -replace CFBundleName -string "$name" "$plist"
    plutil -replace CFBundleDisplayName -string "$name" "$plist"
    # Without the hardened runtime any program of this account could load its own
    # code into the app, and read whatever the Keychain gives out to it.
    /usr/bin/codesign --force "${seal[@]}" --options runtime "$app"
    /usr/bin/codesign --verify --strict -R="$rule" "$app"
else
    /usr/bin/codesign --force --sign "$identity" --options runtime --timestamp "$app"
    harness_verify_release "$app" "$installed"
    if [[ -d "dist/Harness Desk.app" ]]; then
        harness_verify_release "$app" "dist/Harness Desk.app"
    fi
    /usr/bin/ditto -c -k --keepParent --norsrc --noextattr "$app" "$stage/$archive"
fi
plutil -lint "$plist"
# Stage on the same volume so a running executable is never overwritten in place.
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" Scripts/Publish.swift "$app" "$installed"
if [[ "${1:-}" != --local ]]; then
    mv -f "$stage/$archive" "$output/$archive"
    print "Developer ID candidate only. Run Scripts/notarize.sh before sharing the binary."
fi
print "Built $installed"
