#!/usr/bin/env bash
set -euo pipefail

DRIVER_DST="/Library/Audio/Plug-Ins/HAL/Muffle.driver"

if [[ -d "${DRIVER_DST}" ]]; then
    echo "Removing ${DRIVER_DST} (requires sudo)..."
    sudo rm -rf "${DRIVER_DST}"
    echo "Restarting coreaudiod..."
    sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod || sudo killall -9 coreaudiod
    echo "Done! Muffle.driver has been uninstalled."
else
    echo "Muffle.driver is not currently installed at ${DRIVER_DST}."
fi
