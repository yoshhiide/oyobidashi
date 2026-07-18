#!/bin/bash

set -euo pipefail

# Define variables
APP_NAME="Oyobidashi"
MARKETING_VERSION="1.0.0"
BUILD_NUMBER="1"
SOURCE_BUILD_DIR="Oyobidashi/.build/release"
APP_BUNDLE="${APP_NAME}.app"
MACOS_DIR="${APP_BUNDLE}/Contents/MacOS"
RESOURCES_DIR="${APP_BUNDLE}/Contents/Resources"
ICONSET_DIR="Oyobidashi.iconset"
DMG_NAME="Oyobidashi_Installer.dmg"
VOL_NAME="Oyobidashi"
STAGING_DIR="dmg_staging"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"
PACKAGE_SUCCEEDED=false
OUTPUT_STARTED=false

cleanup() {
    rm -rf "${ICONSET_DIR}" "${STAGING_DIR}"
    if [ "${OUTPUT_STARTED}" = "true" ] && [ "${PACKAGE_SUCCEEDED}" != "true" ]; then
        rm -rf "${APP_BUNDLE}" "${DMG_NAME}"
    fi
}
trap cleanup EXIT

resolve_signing_identity() {
    local identities
    local line
    local matching_line=""
    local candidate=""

    if ! identities="$(security find-identity -v -p codesigning 2>&1)"; then
        echo "Error: Unable to inspect code-signing identities." >&2
        echo "${identities}" >&2
        exit 1
    fi

    if [ -n "${SIGNING_IDENTITY}" ]; then
        while IFS= read -r line; do
            if [[ "${line}" == *"${SIGNING_IDENTITY}"* ]]; then
                matching_line="${line}"
                break
            fi
        done <<< "${identities}"

        if [ -z "${matching_line}" ]; then
            echo "Error: SIGNING_IDENTITY does not match a valid code-signing identity: ${SIGNING_IDENTITY}" >&2
            exit 1
        fi
    else
        while IFS= read -r line; do
            if [[ "${line}" == *'"Developer ID Application: '* ]]; then
                matching_line="${line}"
                break
            fi
        done <<< "${identities}"
    fi

    if [[ "${matching_line}" != *'"Developer ID Application: '* ]]; then
        echo "Error: Oyobidashi packages must be signed with a Developer ID Application identity." >&2
        echo "Install a valid certificate or set SIGNING_IDENTITY to one listed by:" >&2
        echo "  security find-identity -v -p codesigning" >&2
        exit 1
    fi

    candidate="${matching_line#*\"}"
    candidate="${candidate%%\"*}"
    SIGNING_IDENTITY="${candidate}"
}

verify_app_signature() {
    local signature_details
    local designated_requirement
    local team_identifier

    echo "Verifying app signature..."
    codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"

    signature_details="$(codesign --display --verbose=4 "${APP_BUNDLE}" 2>&1)"
    printf '%s\n' "${signature_details}"

    if grep -q '^Signature=adhoc$' <<< "${signature_details}"; then
        echo "Error: App bundle was signed ad hoc; Accessibility identity would be tied to a changing cdhash." >&2
        exit 1
    fi

    if ! grep -q '^Authority=Developer ID Application:' <<< "${signature_details}"; then
        echo "Error: App bundle is not signed by a Developer ID Application certificate." >&2
        exit 1
    fi

    if ! grep -q '^Identifier=com\.yoshhiide\.Oyobidashi$' <<< "${signature_details}"; then
        echo "Error: Signed bundle identifier is not com.yoshhiide.Oyobidashi." >&2
        exit 1
    fi

    team_identifier="$(sed -n 's/^TeamIdentifier=//p' <<< "${signature_details}")"
    if [ -z "${team_identifier}" ] || [ "${team_identifier}" = "not set" ]; then
        echo "Error: Signed app does not have a stable TeamIdentifier." >&2
        exit 1
    fi

    if ! grep -q '^Timestamp=' <<< "${signature_details}"; then
        echo "Error: Signed app does not include a trusted timestamp." >&2
        exit 1
    fi

    if ! grep -Eq '^CodeDirectory .*flags=.*\(.*runtime.*\)' <<< "${signature_details}"; then
        echo "Error: Signed app does not enable the hardened runtime." >&2
        exit 1
    fi

    designated_requirement="$(codesign --display --requirements - "${APP_BUNDLE}" 2>&1)"
    printf '%s\n' "${designated_requirement}"

    if ! grep -Fq 'identifier "com.yoshhiide.Oyobidashi"' <<< "${designated_requirement}"; then
        echo "Error: Designated requirement does not contain the expected bundle identifier." >&2
        exit 1
    fi

    if grep -Eq '^designated => cdhash ' <<< "${designated_requirement}"; then
        echo "Error: Designated requirement is still tied only to a build-specific cdhash." >&2
        exit 1
    fi
}

verify_dmg_signature() {
    local signature_details

    echo "Verifying DMG signature and checksum..."
    codesign --verify --strict --verbose=2 "${DMG_NAME}"

    signature_details="$(codesign --display --verbose=4 "${DMG_NAME}" 2>&1)"
    printf '%s\n' "${signature_details}"

    if ! grep -q '^Authority=Developer ID Application:' <<< "${signature_details}"; then
        echo "Error: DMG is not signed by a Developer ID Application certificate." >&2
        exit 1
    fi

    if ! grep -q '^Timestamp=' <<< "${signature_details}"; then
        echo "Error: Signed DMG does not include a trusted timestamp." >&2
        exit 1
    fi

    hdiutil verify "${DMG_NAME}"
}

# Ensure we are in the root directory
if [ ! -d "Oyobidashi" ]; then
    echo "Error: Please run this script from the workspace root."
    exit 1
fi

# Check if binary exists
if [ ! -f "${SOURCE_BUILD_DIR}/${APP_NAME}" ]; then
    echo "Error: Binary not found at ${SOURCE_BUILD_DIR}/${APP_NAME}"
    echo "Please run 'swift build -c release --package-path Oyobidashi' first."
    exit 1
fi

# Resolve and validate the stable signing identity before touching prior output.
resolve_signing_identity

# Clean up previous output only after all preflight inputs have been validated.
OUTPUT_STARTED=true
rm -rf "${APP_BUNDLE}" "${DMG_NAME}"

# Create directories
mkdir -p "${MACOS_DIR}"
mkdir -p "${RESOURCES_DIR}"

# Copy executable
cp "${SOURCE_BUILD_DIR}/${APP_NAME}" "${MACOS_DIR}/"

# Create Info.plist
cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.yoshhiide.${APP_NAME}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${MARKETING_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
EOF



# ------------------------------------------------------------------
# Icon Generation
# ------------------------------------------------------------------
ICON_SOURCE="Oyobidashi/icon_source.png"

if [ -f "$ICON_SOURCE" ]; then
    echo "Creating App Icon..."
    mkdir -p "$ICONSET_DIR"

    # Resize to standard icon sizes
    sips -z 16 16     -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_16x16.png"
    sips -z 32 32     -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_16x16@2x.png"
    sips -z 32 32     -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_32x32.png"
    sips -z 64 64     -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_32x32@2x.png"
    sips -z 128 128   -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_128x128.png"
    sips -z 256 256   -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_128x128@2x.png"
    sips -z 256 256   -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_256x256.png"
    sips -z 512 512   -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_256x256@2x.png"
    sips -z 512 512   -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_512x512.png"
    sips -z 1024 1024 -s format png "$ICON_SOURCE" --out "${ICONSET_DIR}/icon_512x512@2x.png"

    # Create icns
    iconutil -c icns "$ICONSET_DIR" -o "${RESOURCES_DIR}/AppIcon.icns"

    # Cleanup
    rm -rf "$ICONSET_DIR"
    echo "AppIcon.icns created."
else
    echo "Warning: No icon source found at $ICON_SOURCE. Skipping icon creation."
fi


# ------------------------------------------------------------------
# Code Signing
# ------------------------------------------------------------------

echo "Signing app bundle with identity: '${SIGNING_IDENTITY}'..."
codesign --force --deep --options runtime --timestamp --sign "${SIGNING_IDENTITY}" "${APP_BUNDLE}"

verify_app_signature

echo "App bundle created and signed at ${APP_BUNDLE}"

# ------------------------------------------------------------------
# DMG Creation (Installer)
# ------------------------------------------------------------------
echo "Creating DMG Installer..."

# Cleanup previous
rm -rf "${DMG_NAME}" "${STAGING_DIR}"
mkdir -p "${STAGING_DIR}"

# Copy App and Link Applications
cp -r "${APP_BUNDLE}" "${STAGING_DIR}/"
ln -s /Applications "${STAGING_DIR}/Applications"

# Create DMG using hdiutil
# -volname: Name displayed when mounted
# -srcfolder: Source directory
# -ov: Overwrite existing
# -format UDZO: Compressed Image (standard)
hdiutil create -volname "${VOL_NAME}" -srcfolder "${STAGING_DIR}" -ov -format UDZO "${DMG_NAME}"

# Cleanup staging
rm -rf "${STAGING_DIR}"

echo "Signing DMG with identity: '${SIGNING_IDENTITY}'..."
codesign --force --timestamp --sign "${SIGNING_IDENTITY}" "${DMG_NAME}"

verify_dmg_signature
PACKAGE_SUCCEEDED=true

echo "Installer created: ${DMG_NAME}"
