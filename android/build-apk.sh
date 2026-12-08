#!/bin/bash
# Build the Pool TV Android app (Capacitor wrapper around frontend/build) as a
# debug APK you can install directly on a tablet (no Play Store):
#   android/build-apk.sh
#   POOLTV_SSH=user@server android/build-apk.sh --upload
# Output: android/app/build/outputs/apk/debug/app-debug.apk
# --upload also copies it to the server as /var/www/pool-tv/downloads/pool-tv.apk,
# linked from the login page as https://pooltv.me/downloads/pool-tv.apk.
#
# Needs: JDK 21, the Android SDK (command-line tools) and Node 24 in nvm for the Capacitor CLI.
# The frontend itself keeps building on Node 22 (deploy.sh); the CLI is run
# with npx so it never goes into frontend/package.json.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="$ROOT/android/app/build/outputs/apk/debug/app-debug.apk"

UPLOAD=false
[ "${1:-}" = "--upload" ] && UPLOAD=true
if $UPLOAD && [ -z "${POOLTV_SSH:-}" ]; then
  echo "--upload needs POOLTV_SSH=user@server." >&2; exit 1
fi

export JAVA_HOME="${JAVA_HOME_21:-$(ls -d "$HOME"/.local/jdk/jdk-21* 2>/dev/null | tail -1)}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/.local/android-sdk}"
CAP_CLI="@capacitor/cli@9.1.1"

if [ ! -x "$JAVA_HOME/bin/java" ]; then
  echo "JDK 21 not found (set JAVA_HOME_21)." >&2; exit 1
fi
if [ ! -d "$ANDROID_HOME/cmdline-tools" ]; then
  echo "Android SDK not found (set ANDROID_HOME)." >&2; exit 1
fi
if [ ! -f "$ROOT/frontend/.env.production" ]; then
  echo "Missing frontend/.env.production (API URL of the server)." >&2; exit 1
fi

# shellcheck disable=SC1091
source "$HOME/.nvm/nvm.sh"

echo "==> Building frontend"
cd "$ROOT/frontend"
# The app is not on the web, so QR codes must point to the public site
VITE_PUBLIC_URL=https://pooltv.me npm run build

echo "==> Copying it into the Android project"
nvm exec 24 npx -y "$CAP_CLI" sync android

echo "==> Building the APK"
cd "$ROOT/android"
./gradlew assembleDebug

echo "==> Built: $APK"

if $UPLOAD; then
  echo "==> Uploading to $POOLTV_SSH"
  ssh "$POOLTV_SSH" mkdir -p /var/www/pool-tv/downloads
  # Upload under a temporary name, then rename, so nobody downloads half a file
  scp "$APK" "$POOLTV_SSH:/var/www/pool-tv/downloads/pool-tv.apk.part"
  ssh "$POOLTV_SSH" mv /var/www/pool-tv/downloads/pool-tv.apk.part /var/www/pool-tv/downloads/pool-tv.apk
  echo "==> Online: https://pooltv.me/downloads/pool-tv.apk"
fi
