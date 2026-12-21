#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="轻万年历"
EXEC_NAME="QingCalendar"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
INSTALL_PATH="/Applications/$APP_NAME.app"

rm -rf "$BUILD_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

echo "==> Generating AppIcon.icns..."
ICONSET="$BUILD_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
swift - "$ICONSET" <<'SWIFT'
import AppKit

let outDir = CommandLine.arguments[1]
let sizes: [(String, CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]

for (name, px) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let inset = px * 0.08
    let card = rect.insetBy(dx: inset, dy: inset)
    let radius = px * 0.20

    // Base white rounded square
    let cardPath = NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius)
    NSColor(calibratedWhite: 0.98, alpha: 1.0).setFill()
    cardPath.fill()

    // Top crimson header band
    NSGraphicsContext.current?.saveGraphicsState()
    cardPath.addClip()
    let headerH = card.height * 0.30
    let headerRect = NSRect(x: card.minX, y: card.maxY - headerH, width: card.width, height: headerH)
    let grad = NSGradient(
        starting: NSColor(srgbRed: 0.85, green: 0.17, blue: 0.42, alpha: 1),
        ending: NSColor(srgbRed: 0.72, green: 0.11, blue: 0.33, alpha: 1)
    )!
    grad.draw(in: headerRect, angle: -90)
    NSGraphicsContext.current?.restoreGraphicsState()

    // Subtle border
    NSColor(calibratedWhite: 0.0, alpha: 0.12).setStroke()
    cardPath.lineWidth = max(1, px * 0.012)
    cardPath.stroke()

    // "万年历" header label for sizes >= 64
    if px >= 64 {
        let headerFont = NSFont.systemFont(ofSize: px * 0.11, weight: .bold)
        let headerStr = NSAttributedString(string: "万年历", attributes: [
            .font: headerFont,
            .foregroundColor: NSColor.white
        ])
        let hs = headerStr.size()
        headerStr.draw(at: NSPoint(x: card.midX - hs.width / 2, y: card.maxY - headerH * 0.5 - hs.height / 2))
    }

    // Center bold "24"
    let baseFont = NSFont.systemFont(ofSize: px * 0.42, weight: .bold)
    let roundedDesc = baseFont.fontDescriptor.withDesign(.rounded) ?? baseFont.fontDescriptor
    let dayFont = NSFont(descriptor: roundedDesc, size: px * 0.42) ?? baseFont
    let dayStr = NSAttributedString(string: "24", attributes: [
        .font: dayFont,
        .foregroundColor: NSColor(srgbRed: 0.16, green: 0.17, blue: 0.21, alpha: 1)
    ])
    let ds = dayStr.size()
    dayStr.draw(at: NSPoint(x: card.midX - ds.width / 2, y: card.minY + (card.height - headerH) * 0.5 - ds.height / 2))

    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try! png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
SWIFT

iconutil -c icns "$ICONSET" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

echo "==> Compiling Swift sources..."
swiftc -O \
    -target arm64-apple-macosx14.0 \
    -framework Cocoa \
    -framework SwiftUI \
    -framework Combine \
    -framework Carbon \
    -framework EventKit \
    "$PROJECT_DIR/Sources/HolidaySyncService.swift" \
    "$PROJECT_DIR/Sources/ChineseCalendarEngine.swift" \
    "$PROJECT_DIR/Sources/ThemeAndSettings.swift" \
    "$PROJECT_DIR/Sources/WeatherService.swift" \
    "$PROJECT_DIR/Sources/CalendarEventService.swift" \
    "$PROJECT_DIR/Sources/LarkCalendarService.swift" \
    "$PROJECT_DIR/Sources/CalendarPopoverView.swift" \
    "$PROJECT_DIR/Sources/SettingsView.swift" \
    "$PROJECT_DIR/Sources/AppDelegate.swift" \
    -o "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"

echo "==> Writing Info.plist..."
cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$EXEC_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.qingda.qingcalendar</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.2.0</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSCalendarsUsageDescription</key>
    <string>轻万年历需要访问您的系统日历，以便在弹窗中显示和新建您的日程（包含已同步的 QQ/Exchange/iCloud 日历）。</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>轻万年历需要访问您的系统日历，以便在弹窗中显示和新建您的日程（包含已同步的 QQ/Exchange/iCloud 日历）。</string>
</dict>
</plist>
EOF

echo "==> Code signing..."
SIGN_ID="${CODESIGN_IDENTITY:-}"
if [[ -n "$SIGN_ID" ]]; then
  echo "Signing with certificate: $SIGN_ID"
  codesign --force --deep --sign "$SIGN_ID" "$APP_BUNDLE"
else
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Installing to $INSTALL_PATH..."
pkill -f "$EXEC_NAME" 2>/dev/null || true
rm -rf "$INSTALL_PATH"
cp -R "$APP_BUNDLE" "$INSTALL_PATH"
echo "✅ Installed $INSTALL_PATH successfully!"
