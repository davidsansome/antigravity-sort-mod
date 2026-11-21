#!/bin/zsh
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="$REPO_DIR/Antigravity Sorted.app"
NODE_PATH="$(command -v node || true)"

mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"

# Generate custom emerald + orange sort-badge icon
python3 "$REPO_DIR/scripts/make-icon.py" "$APP_PATH/Contents/Resources/AppIcon.icns"

cat > "$APP_PATH/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Antigravity Sorted</string>
  <key>CFBundleExecutable</key>
  <string>launch</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>local.antigravity-sorted-launcher</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Antigravity Sorted</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>12.0</string>
  <key>LSUIElement</key>
  <true/>
</dict>
</plist>
PLIST

cat > "$APP_PATH/Contents/MacOS/launch" <<EOF
#!/bin/zsh
set -euo pipefail

MOD_DIR="$REPO_DIR"
CDP_PORT="\${AGY_CDP_PORT:-9333}"

# Locate Node.js (macOS GUI launchd PATH does not include nvm/homebrew)
NODE_BIN=""
for candidate in \\
  "$NODE_PATH" \\
  "/opt/homebrew/bin/node" \\
  "/usr/local/bin/node" \\
  "\$(command -v node 2>/dev/null || true)"; do
  if [[ -n "\$candidate" && -x "\$candidate" ]]; then
    NODE_BIN="\$candidate"
    break
  fi
done

# Launch the unmodified, officially signed Antigravity.app with local CDP enabled
/usr/bin/open -a "/Applications/Antigravity.app" --args --remote-debugging-port="\$CDP_PORT"

# Start the CDP injector in the background (single-instance guarded)
if [[ -n "\$NODE_BIN" ]]; then
  AGY_CDP_PORT="\$CDP_PORT" nohup "\$NODE_BIN" "\$MOD_DIR/injector.mjs" >/dev/null 2>&1 &
  disown || true
fi
EOF

chmod +x "$APP_PATH/Contents/MacOS/launch" "$REPO_DIR/injector.mjs" "$REPO_DIR/scripts/make-icon.py"
touch "$APP_PATH"

echo "Built $APP_PATH"
