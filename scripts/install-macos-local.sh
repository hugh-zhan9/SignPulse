#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="SignPulse"
INSTALL_PATH="/Applications/${APP_NAME}.app"
LABEL="dev.signpulse.app"
LAUNCH_AGENT_PLIST="${HOME}/Library/LaunchAgents/${LABEL}.plist"
UID_NUM="$(id -u)"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

echo "step: 1/6 running SignPulseCore unit tests..."
(cd "$ROOT_DIR" && swift test)

echo "step: 2/6 building release binary..."
(cd "$ROOT_DIR" && swift build -c release --product "$APP_NAME")
BIN_PATH="$(cd "$ROOT_DIR" && swift build -c release --product "$APP_NAME" --show-bin-path)/${APP_NAME}"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "ERROR: built binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "step: 3/6 assembling ${APP_NAME}.app bundle..."
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT
STAGE_APP="${STAGE_DIR}/${APP_NAME}.app"
mkdir -p "${STAGE_APP}/Contents/MacOS" "${STAGE_APP}/Contents/Resources"

cp "$BIN_PATH" "${STAGE_APP}/Contents/MacOS/${APP_NAME}"
chmod +x "${STAGE_APP}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${STAGE_APP}/Contents/Info.plist"

if [[ ! -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
  swift "${ROOT_DIR}/scripts/generate-icon.swift" "${ROOT_DIR}/Resources/AppIcon.icns"
fi
cp "${ROOT_DIR}/Resources/AppIcon.icns" "${STAGE_APP}/Contents/Resources/AppIcon.icns"

echo "step: 4/6 ad-hoc signing bundle..."
codesign --force --deep --sign - "${STAGE_APP}"
xattr -dr com.apple.quarantine "${STAGE_APP}" 2>/dev/null || true

echo "step: 5/6 installing to ${INSTALL_PATH}..."
launchctl bootout "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 0.5

BACKUP_APP=""
if [[ -d "$INSTALL_PATH" ]]; then
  BACKUP_APP="${STAGE_DIR}/${APP_NAME}.old.app"
  mv "$INSTALL_PATH" "$BACKUP_APP"
fi

if ! mv "$STAGE_APP" "$INSTALL_PATH"; then
  if [[ -n "$BACKUP_APP" && -d "$BACKUP_APP" ]]; then
    mv "$BACKUP_APP" "$INSTALL_PATH"
  fi
  echo "ERROR: failed to replace ${INSTALL_PATH}" >&2
  exit 1
fi

codesign --force --deep --sign - "${INSTALL_PATH}"
xattr -dr com.apple.quarantine "${INSTALL_PATH}" 2>/dev/null || true

echo "step: 6/6 enabling LaunchAgent and starting ${APP_NAME}..."
mkdir -p "${HOME}/Library/LaunchAgents" "${HOME}/Library/Logs"
cat > "${LAUNCH_AGENT_PLIST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>${INSTALL_PATH}/Contents/MacOS/${APP_NAME}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <dict>
    <key>Crashed</key>
    <true/>
  </dict>
  <key>LimitLoadToSessionType</key>
  <string>Aqua</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>StandardOutPath</key>
  <string>${HOME}/Library/Logs/signpulse-launchd.log</string>
  <key>StandardErrorPath</key>
  <string>${HOME}/Library/Logs/signpulse-launchd.log</string>
</dict>
</plist>
EOF

plutil -lint "${LAUNCH_AGENT_PLIST}" >/dev/null
launchctl bootstrap "gui/${UID_NUM}" "${LAUNCH_AGENT_PLIST}"

echo "Done! ${APP_NAME} is installed at ${INSTALL_PATH} and running in the menu bar."
