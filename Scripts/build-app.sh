#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
APP_OUT="$DIST_DIR/NotchAgent.app"
HOOK_DEST="$HOME/.local/bin/notch-agent-hook"

INSTALL_TO_APPS=false
SKIP_HOOKS=false

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL_TO_APPS=true ;;
    --no-hooks) SKIP_HOOKS=true ;;
  esac
done

echo "==> Building NotchAgent (release)..."
cd "$PROJECT_DIR"
swift build -c release

BIN_PATH="$PROJECT_DIR/.build/release/NotchAgent"
if [ ! -f "$BIN_PATH" ]; then
  echo "Build binary not found at $BIN_PATH"
  exit 1
fi

echo "==> Packaging $APP_OUT..."
mkdir -p "$DIST_DIR"
rm -rf "$APP_OUT"
mkdir -p "$APP_OUT/Contents/MacOS" "$APP_OUT/Contents/Resources"
cp "$BIN_PATH" "$APP_OUT/Contents/MacOS/NotchAgent"

cat > "$APP_OUT/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>NotchAgent</string>
  <key>CFBundleIdentifier</key>
  <string>com.guangjun.NotchAgent</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>NotchAgent</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_OUT" >/dev/null 2>&1 || true

if [ "$INSTALL_TO_APPS" = true ]; then
  echo "==> Installing to /Applications/NotchAgent.app..."
  rm -rf "/Applications/NotchAgent.app"
  cp -R "$APP_OUT" "/Applications/NotchAgent.app"
fi

if [ "$SKIP_HOOKS" = false ]; then
  echo "==> Installing hook bridge to $HOOK_DEST..."
  mkdir -p "$HOME/.local/bin"
  cp "$PROJECT_DIR/Scripts/notch-agent-hook.sh" "$HOOK_DEST"
  chmod +x "$HOOK_DEST" "$PROJECT_DIR/Scripts/install-hooks.py" "$PROJECT_DIR/Scripts/build-app.sh"

  echo "==> Installing Claude Code & Codex CLI hooks (safely preserving existing hooks)..."
  python3 "$PROJECT_DIR/Scripts/install-hooks.py"
fi

echo "==> Done! App ready at: $APP_OUT"
