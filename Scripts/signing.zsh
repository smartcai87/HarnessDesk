# Sourced by the release scripts from the project root. Renewals can change
# the certificate fingerprint, so keep the team pinned separately from it.
typeset -r harness_identifier=dev.smart.HarnessDesk
typeset -r harness_version=$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist)
typeset -r harness_candidate="${HARNESS_OUTPUT:-$PWD/dist/candidates/$harness_version}"

harness_load_team() {
    local pinned=""
    if [[ -f .local/team-id ]]; then
        pinned=$(<.local/team-id)
    fi
    if [[ -n "$pinned" && "${HARNESS_TEAM_ID:-$pinned}" != "$pinned" ]]; then
        print -u2 "HARNESS_TEAM_ID conflicts with .local/team-id. Refusing to change team."
        return 1
    fi
    typeset -gr harness_team="${HARNESS_TEAM_ID:-$pinned}"
    if [[ ! "$harness_team" =~ ^[A-Z0-9]{10}$ ]]; then
        print -u2 "HARNESS_TEAM_ID or .local/team-id must hold your Apple Team ID: 10 capital letters and digits, nothing else. Without a team, Scripts/package.sh --local signs ad hoc."
        return 1
    fi
}

harness_signing_identity() {
    local identity
    identity=$(/usr/bin/security find-identity -v -p codesigning |
        /usr/bin/awk -v team="$harness_team" 'index($0, "\"Developer ID Application: ") && index($0, "(" team ")\"") {print $2}')
    if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
        print -u2 "Expected exactly one valid Developer ID Application identity for team $harness_team. No app was published."
        return 1
    fi
    print -r -- "$identity"
}

harness_requirement() {
    /usr/bin/codesign --display -r- "$1" 2>&1 | /usr/bin/sed -n 's/^designated => //p'
}

harness_verify_release() {
    local app="$1" previous="${2:-}" rule info dr prior
    rule="identifier \"$harness_identifier\" and anchor apple generic and certificate leaf[subject.OU] = \"$harness_team\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    if [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$harness_identifier" ]]; then
        print -u2 "Unexpected Harness Desk bundle identifier."
        return 1
    fi
    /usr/bin/codesign --verify --strict -R="$rule" "$app" || return 1
    info=$(/usr/bin/codesign --display --verbose=4 "$app" 2>&1) || return 1
    dr=$(harness_requirement "$app") || return 1
    if [[ "$info" != *$'\nTimestamp='* || "$info" != *'(runtime)'* ||
          "$dr" == *cdhash* || "$dr" != *"$harness_team"* || "$dr" != *"$harness_identifier"* ]]; then
        print -u2 "Missing secure timestamp, hardened runtime or stable designated requirement."
        return 1
    fi
    if [[ -n "$previous" && -d "$previous" && ! "$app" -ef "$previous" ]]; then
        # The original two ad hoc builds have no reusable requirement.
        if [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$previous/Contents/Info.plist")" != "$harness_identifier" ]]; then
            print -u2 "Refusing to replace an unrelated app."
            return 1
        fi
        prior=$(harness_requirement "$previous") || return 1
        if [[ -n "$prior" && "$prior" != *cdhash* ]]; then
            /usr/bin/codesign --verify --strict -R="$prior" "$app" || return 1
            /usr/bin/codesign --verify --strict -R="$dr" "$previous" || return 1
            print "Both versions satisfy each other's designated requirement."
        elif [[ "$(/usr/bin/codesign -dv "$previous" 2>&1)" != *'Signature=adhoc'* ]]; then
            print -u2 "Cannot verify the previous signature."
            return 1
        else
            print "Migrating from ad hoc signing. Accessibility may need a one-time grant."
        fi
    fi
    print "Verified $harness_identifier, Developer ID team $harness_team, hardened runtime and secure timestamp."
}
