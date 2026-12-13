#!/bin/zsh
# Submit only the verified Developer ID candidate. Keep receipts out of Git.
set -euo pipefail
cd "${0:A:h:h}"
export LC_ALL=C
source Scripts/signing.zsh
harness_load_team
profile="${HARNESS_NOTARY_PROFILE:-HarnessDesk}"
archive="HarnessDesk-$harness_version.zip"
candidate="$harness_candidate/$archive"
output="$PWD/dist/releases/$harness_version"
if (( $# > 1 )) || [[ -n "${1:-}" && "$1" != --interactive ]]; then
    print -u2 "Usage: Scripts/notarize.sh [--interactive]"
    exit 2
fi
if [[ ! -f "$candidate" ]]; then
    print -u2 "Missing $candidate. Run Scripts/package.sh first."
    exit 1
fi
mkdir -p .build/notary "$output"
stage=$(mktemp -d "$output/.notarizing.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
# Check a private copy. Do not upload other files from the workspace or an
# archive with unexpected members alongside a correctly signed application.
cp "$candidate" "$stage/input.zip"
cd "$stage"
zipinfo -1 input.zip | sort > members.txt
diff -u - members.txt <<'END'
Harness Desk.app/
Harness Desk.app/Contents/
Harness Desk.app/Contents/Info.plist
Harness Desk.app/Contents/MacOS/
Harness Desk.app/Contents/MacOS/HarnessDesk
Harness Desk.app/Contents/Resources/
Harness Desk.app/Contents/Resources/HarnessDesk.icns
Harness Desk.app/Contents/_CodeSignature/
Harness Desk.app/Contents/_CodeSignature/CodeResources
END
cd - >/dev/null
ditto -x -k "$stage/input.zip" "$stage"
app="$stage/Harness Desk.app"
harness_verify_release "$app" "$harness_candidate/Harness Desk.app"
if [[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" != "$harness_version" ||
      "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" != "$(plutil -extract CFBundleVersion raw Scripts/Info.plist)" ]]; then
    print -u2 "Version mismatch. Rebuild the candidate."
    exit 1
fi
auth=(--keychain-profile "$profile")
if ! xcrun notarytool history "${auth[@]}" --output-format json >/dev/null 2>"$stage/auth-error"; then
    if [[ "${1:-}" != --interactive ]] || ! grep -q 'No Keychain password item found' "$stage/auth-error"; then
        cat "$stage/auth-error" >&2
        print -u2 "Check HARNESS_NOTARY_PROFILE or run Scripts/Notarize.command for first use."
        exit 1
    fi
    print "请在 https://account.apple.com 的「登录和安全」中生成 App 专用密码。"
    print "只在 Apple 工具的隐藏提示中输入专用密码。不要使用登录密码。"
    read -r 'apple_id?Apple 账户邮箱（留空取消） > '
    [[ -n "$apple_id" ]] || exit 1
    xcrun notarytool store-credentials "$profile" --apple-id "$apple_id" --team-id "$harness_team"
fi

digest=$(shasum -a 256 "$stage/input.zip" | awk '{print $1}')
record="$PWD/.build/notary/$digest"
mkdir -p "$record"
# A timeout or stapling failure can be retried without resubmitting this ZIP.
if [[ ! -s "$record/id" ]]; then
    print "Submitting the signed app to Apple…"
    xcrun notarytool submit "$stage/input.zip" "${auth[@]}" --output-format json > "$record/submission.json"
    submission=$(plutil -extract id raw -o - "$record/submission.json")
    print -r -- "$submission" > "$record/id"
fi
submission=$(<"$record/id")
print "Apple submission $submission"
if ! xcrun notarytool wait "$submission" "${auth[@]}" --timeout 30m; then
    print -u2 "Checking the current status with Apple…"
fi
xcrun notarytool info "$submission" "${auth[@]}" --output-format json > "$record/info.json"
result=$(plutil -extract status raw -o - "$record/info.json")
if [[ "$result" != Accepted ]]; then
    print -u2 "Apple status $result. No distribution package created."
    if [[ "$result" == Invalid || "$result" == Rejected ]]; then
        xcrun notarytool log "$submission" "$record/log.json" "${auth[@]}"
        print -u2 "$record/log.json"
    else
        print -u2 "Rerun Scripts/notarize.sh to resume."
    fi
    exit 1
fi

# ZIP files cannot be stapled. Attach the ticket to the .app, then test
# exactly what a user will extract from the new archive.
xcrun stapler staple "$app"
xcrun stapler validate "$app"
ditto -c -k --keepParent --sequesterRsrc "$app" "$stage/$archive"
ditto -x -k "$stage/$archive" "$stage/check"
checked="$stage/check/Harness Desk.app"
harness_verify_release "$checked" "$output/Harness Desk.app"
xcrun stapler validate "$checked"
syspolicy_check distribution "$checked"
spctl --assess --type execute --verbose=4 "$checked"
(cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256")
swift Scripts/Publish.swift "$checked" "$output/Harness Desk.app"
mv -f "$stage/$archive" "$stage/$archive.sha256" "$output/"
print "Notarized and verified $output/$archive"
