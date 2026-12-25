#!/usr/bin/env bash
# Builds the Mac App Store package: a sandboxed universal CueCard.app signed
# for distribution, wrapped in a signed .pkg ready to upload.
#
#   scripts/build-appstore.sh            # build the .pkg
#   scripts/build-appstore.sh --upload   # build, then upload to App Store Connect
#
# Needs src-tauri/appstore/embedded.provisionprofile: the Mac App Store Connect
# profile for com.thisisnsh.cuecard.ios (git-ignored).
#
# Optional environment:
#   BUILD_NUMBER          CFBundleVersion; defaults to the date and time (UTC)
#   APP_SIGNING_IDENTITY  defaults to the first "Apple Distribution" identity
#   INSTALLER_IDENTITY    defaults to the first "3rd Party Mac Developer Installer" identity
#   APP_STORE_CONNECT_API_KEY_ID, APP_STORE_CONNECT_API_ISSUER_ID
#                         App Store Connect API key, needed for --upload; the key
#                         file goes in ~/.appstoreconnect/private_keys/AuthKey_<id>.p8
set -euo pipefail

cd "$(dirname "$0")/.."

PROFILE="src-tauri/appstore/embedded.provisionprofile"
BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%Y%m%d.%H%M)}"
VERSION=$(node -p "require('./src-tauri/tauri.macos.conf.json').version")
APP="src-tauri/target/universal-apple-darwin/release/bundle/macos/CueCard.app"
PKG="src-tauri/target/universal-apple-darwin/release/bundle/appstore/CueCard_${VERSION}_${BUILD_NUMBER}.pkg"

# The first identity whose name starts with one of the given prefixes.
identity() {
  local policy="$1"; shift
  local prefixes; prefixes=$(IFS='|'; echo "$*")
  security find-identity -v -p "$policy" | sed -nE "s/.*\"((${prefixes}): .*)\"$/\1/p" | head -n 1
}

APP_SIGNING_IDENTITY="${APP_SIGNING_IDENTITY:-$(identity codesigning "Apple Distribution" "3rd Party Mac Developer Application")}"
INSTALLER_IDENTITY="${INSTALLER_IDENTITY:-$(identity basic "3rd Party Mac Developer Installer" "Mac Installer Distribution")}"

if [[ ! -f "$PROFILE" ]]; then
  echo "Missing $PROFILE: download the Mac App Store Connect profile for com.thisisnsh.cuecard.ios and save it there." >&2
  exit 1
fi
if [[ -z "$APP_SIGNING_IDENTITY" ]]; then
  echo "No Apple Distribution certificate in the keychain. Add one in Xcode → Settings → Accounts → Manage Certificates." >&2
  exit 1
fi
if [[ -z "$INSTALLER_IDENTITY" ]]; then
  echo "No Mac Installer Distribution certificate in the keychain. Add one in Xcode → Settings → Accounts → Manage Certificates." >&2
  exit 1
fi

echo "Building CueCard $VERSION ($BUILD_NUMBER) for the Mac App Store"
echo "Signing the app as: $APP_SIGNING_IDENTITY"
echo "Signing the package as: $INSTALLER_IDENTITY"

# The notarization credentials are left out: App Store builds aren't notarized,
# and Tauri notarizes whenever it finds them.
env -u APPLE_ID -u APPLE_PASSWORD -u APPLE_API_KEY -u APPLE_API_ISSUER -u APPLE_API_KEY_PATH \
  -u APPLE_CERTIFICATE -u APPLE_CERTIFICATE_PASSWORD \
  APPLE_SIGNING_IDENTITY="$APP_SIGNING_IDENTITY" \
  npm run tauri build -- \
    --target universal-apple-darwin \
    --config src-tauri/tauri.appstore.conf.json \
    --config "{\"bundle\":{\"macOS\":{\"bundleVersion\":\"$BUILD_NUMBER\"}}}"

# Catch a sandbox or signing slip here rather than in App Store Connect's email.
codesign --verify --strict --verbose=2 "$APP"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q "com.apple.security.app-sandbox" || {
  echo "The app isn't sandboxed: check src-tauri/appstore/Entitlements.plist" >&2
  exit 1
}

# The App Store installs the app as root, so files only their owner can read are
# unreadable to the app itself, and the upload is rejected (ITMS-90255).
UNREADABLE=$(find "$APP" \( -type f ! -perm -004 \) -o \( -type d ! -perm -005 \))
if [[ -n "$UNREADABLE" ]]; then
  echo "Not every user can read these files in the app. Run chmod 644 on the originals and build again:" >&2
  echo "$UNREADABLE" >&2
  exit 1
fi

mkdir -p "$(dirname "$PKG")"
xcrun productbuild --sign "$INSTALLER_IDENTITY" --component "$APP" /Applications "$PKG"
pkgutil --check-signature "$PKG"

echo "Package: $PKG"

if [[ "${1:-}" == "--upload" ]]; then
  xcrun altool --upload-package "$PKG" \
    --api-key "$APP_STORE_CONNECT_API_KEY_ID" --api-issuer "$APP_STORE_CONNECT_API_ISSUER_ID"
else
  echo "Upload it with Transporter, or rerun with --upload."
fi
