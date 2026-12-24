#!/bin/bash
set -eu
app=.build/CaptionFixture.app
mkdir -p "$app/Contents/MacOS"
swiftc -module-cache-path .deps/cache -parse-as-library Tests/Emitter.swift -o "$app/Contents/MacOS/CaptionFixture"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.tangz7725.CaptionFixture</string>
<key>CFBundleName</key><string>CaptionFixture</string>
<key>CFBundleExecutable</key><string>CaptionFixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign -fs - "$app"
