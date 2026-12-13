#!/bin/zsh
# Check a simulated update without changing the real app or its permissions.
set -euo pipefail
cd "${0:A:h:h}"
export LC_ALL=C
source Scripts/signing.zsh
harness_load_team
release="${1:-$harness_candidate/Harness Desk.app}"
harness_verify_release "$release"
identity=$(harness_signing_identity)
mkdir -p .build
work=$(mktemp -d "$PWD/.build/signing-test.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
copy="$work/Harness Desk.app"
ditto "$release" "$copy"
build=$(plutil -extract CFBundleVersion raw "$copy/Contents/Info.plist")
plutil -replace CFBundleVersion -string "$((build+1))" "$copy/Contents/Info.plist"
/usr/bin/codesign --force --sign "$identity" --options runtime --timestamp "$copy"
harness_verify_release "$copy" "$release"
function harness_hash() {
    /usr/bin/codesign --display --verbose=4 "$1" 2>&1 | /usr/bin/sed -n 's/^CDHash=//p'
}
first=$(harness_hash "$release")
second=$(harness_hash "$copy")
if [[ -z "$first" || -z "$second" || "$first" == "$second" ]]; then
    print -u2 "Expected different hashes for distinct builds."
    exit 1
fi
print "PASS: build $build and test build $((build+1)) use different hashes and compatible identities."
