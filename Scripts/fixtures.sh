#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
swiftc -module-cache-path "$PWD/.build/ModuleCache" Scripts/Fixture.swift -o .build/Fixture
for name in FixtureOne FixtureTwo; do
    dir=".build/$name.app/Contents"
    mkdir -p "$dir/MacOS"
    cp .build/Fixture "$dir/MacOS/$name"
    cat > "$dir/Info.plist" <<END
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleIdentifier</key><string>dev.smart.HarnessDesk.Test.$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
END
    codesign --force --sign - ".build/$name.app"
done
