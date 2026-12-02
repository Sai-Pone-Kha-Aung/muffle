#!/usr/bin/env bash
set -euo pipefail

DRIVER_SRC="${1:-build/Muffle.driver}"
HAL_DIR="/Library/Audio/Plug-Ins/HAL"
DRIVER_DST="${HAL_DIR}/Muffle.driver"

if [[ ! -d "${DRIVER_SRC}" ]]; then
    echo "Error: ${DRIVER_SRC} not found. Run 'make driver' first." >&2
    exit 1
fi

echo "Installing Muffle.driver to ${DRIVER_DST} (requires sudo)..."
sudo rm -rf "${DRIVER_DST}"
sudo cp -R "${DRIVER_SRC}" "${DRIVER_DST}"
sudo chown -R root:wheel "${DRIVER_DST}"
sudo chmod -R 755 "${DRIVER_DST}"

echo "Restarting coreaudiod..."
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod || sudo killall -9 coreaudiod

echo ""
echo "Done! 'Muffle Microphone' is now installed."
echo "Select 'Muffle Microphone' as your microphone in Zoom, Google Meet, Discord, or Slack."
