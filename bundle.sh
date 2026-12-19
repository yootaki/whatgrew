#!/bin/sh
set -eu
cd "$(dirname "$0")"
swift build -c release
bin=$(swift build -c release --show-bin-path)
app="$PWD/.build/WhatGrew.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/WhatGrew" "$app/Contents/MacOS/WhatGrew"
ditto "$bin/WhatGrew_WhatGrew.bundle" "$app/Contents/Resources/WhatGrew_WhatGrew.bundle"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>WhatGrew</string>
<key>CFBundleDisplayName</key><string>WhatGrew</string>
<key>CFBundleIdentifier</key><string>org.omoiapp.Omoi</string>
<key>CFBundleExecutable</key><string>WhatGrew</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleDevelopmentRegion</key><string>ja</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
