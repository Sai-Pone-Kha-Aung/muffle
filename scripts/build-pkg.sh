#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/Muffle.app"
DRIVER_BUNDLE="${BUILD_DIR}/Muffle.driver"
PKG_WORK="${BUILD_DIR}/pkg-staging"
OUT_PKG="${BUILD_DIR}/Muffle-Installer.pkg"
VERSION="0.7.0"

if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "Error: ${APP_BUNDLE} not found. Run 'make app' first." >&2
    exit 1
fi

if [[ ! -d "${DRIVER_BUNDLE}" ]]; then
    echo "Error: ${DRIVER_BUNDLE} not found. Run 'make driver' first." >&2
    exit 1
fi

rm -rf "${PKG_WORK}" "${OUT_PKG}"
mkdir -p "${PKG_WORK}/app-root" "${PKG_WORK}/driver-root" "${PKG_WORK}/driver-scripts" "${PKG_WORK}/components"

# Optional Developer ID signing for app & driver bundles before packaging
if [[ -n "${SIGN_APP_IDENTITY:-}" ]]; then
    echo "Signing Muffle.app and Muffle.driver with ${SIGN_APP_IDENTITY}..."
    codesign --force --deep --options runtime --timestamp --sign "${SIGN_APP_IDENTITY}" "${APP_BUNDLE}"
    codesign --force --deep --options runtime --timestamp --sign "${SIGN_APP_IDENTITY}" "${DRIVER_BUNDLE}"
fi

cp -R "${APP_BUNDLE}" "${PKG_WORK}/app-root/Muffle.app"
cp -R "${DRIVER_BUNDLE}" "${PKG_WORK}/driver-root/Muffle.driver"

# Post-install script for Muffle.driver component
cat << 'EOF' > "${PKG_WORK}/driver-scripts/postinstall"
#!/bin/bash
set -e
DRIVER_DST="/Library/Audio/Plug-Ins/HAL/Muffle.driver"
if [ -d "${DRIVER_DST}" ]; then
    chown -R root:wheel "${DRIVER_DST}"
    chmod -R 755 "${DRIVER_DST}"
fi
launchctl kickstart -kp system/com.apple.audio.coreaudiod || killall -9 coreaudiod || true
exit 0
EOF
chmod +x "${PKG_WORK}/driver-scripts/postinstall"

# 1. Component package: Muffle.app -> /Applications
pkgbuild \
    --root "${PKG_WORK}/app-root" \
    --install-location "/Applications" \
    --identifier "com.muffle.app" \
    --version "${VERSION}" \
    "${PKG_WORK}/components/MuffleApp.pkg"

# 2. Component package: Muffle.driver -> /Library/Audio/Plug-Ins/HAL
pkgbuild \
    --root "${PKG_WORK}/driver-root" \
    --install-location "/Library/Audio/Plug-Ins/HAL" \
    --scripts "${PKG_WORK}/driver-scripts" \
    --identifier "com.muffle.driver" \
    --version "${VERSION}" \
    "${PKG_WORK}/components/MuffleDriver.pkg"

# 3. Product distribution manifest
cat << EOF > "${PKG_WORK}/Distribution.xml"
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>Muffle ${VERSION}</title>
    <organization>com.muffle</organization>
    <domains enable_localSystem="true"/>
    <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
    <choices-outline>
        <line choice="default"/>
    </choices-outline>
    <choice id="default" title="Muffle (App + Virtual Audio Driver)">
        <pkg-ref id="com.muffle.app"/>
        <pkg-ref id="com.muffle.driver"/>
    </choice>
    <pkg-ref id="com.muffle.app" version="${VERSION}" onConclusion="none">MuffleApp.pkg</pkg-ref>
    <pkg-ref id="com.muffle.driver" version="${VERSION}" onConclusion="none">MuffleDriver.pkg</pkg-ref>
</installer-gui-script>
EOF

# 4. Build final product archive (.pkg)
PRODUCT_ARGS=(
    --distribution "${PKG_WORK}/Distribution.xml"
    --package-path "${PKG_WORK}/components"
)
if [[ -n "${SIGN_INSTALLER_IDENTITY:-}" ]]; then
    echo "Signing installer with ${SIGN_INSTALLER_IDENTITY}..."
    PRODUCT_ARGS+=(--sign "${SIGN_INSTALLER_IDENTITY}")
fi

productbuild "${PRODUCT_ARGS[@]}" "${OUT_PKG}"

rm -rf "${PKG_WORK}"
echo "Built ${OUT_PKG}"
