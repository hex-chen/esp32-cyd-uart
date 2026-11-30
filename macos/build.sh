#!/bin/zsh
# 编译 CYD 串口屏 Mac 上位机 app
set -e
ROOT="${0:A:h}"
APP="$ROOT/build/CYD串口屏.app"
CONTENTS="$APP/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources/SDK"

swiftc -O -parse-as-library \
  "$ROOT/Sources/main.swift" \
  "$ROOT/Sources/ContentView.swift" \
  "$ROOT/Sources/Serial.swift" \
  "$ROOT/Sources/Framebuffer.swift" \
  "$ROOT/Sources/CppRunner.swift" \
  "$ROOT/Sources/ImageLibrary.swift" \
  "$ROOT/Sources/VideoPlayer.swift" \
  -o "$CONTENTS/MacOS/CYD串口屏"

cp "$ROOT/SDK/cyd_sdk.h" "$ROOT/SDK/cyd_sdk.cpp" "$ROOT/SDK/example.cpp" \
  "$CONTENTS/Resources/SDK/"

cat > "$CONTENTS/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>CYD串口屏</string>
  <key>CFBundleIdentifier</key><string>uk.hex-c.cydserialdisplay</string>
  <key>CFBundleName</key><string>CYD串口屏</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

echo "构建完成: $APP"
