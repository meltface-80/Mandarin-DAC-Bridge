#!/bin/bash
#
# Removes Mandarin DAC Bridge from a Linux machine, and gives the DACs back to it. Run as root:
#
#   sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/meltface-80/Mandarin-DAC-Bridge/main/tools/linux/uninstall.sh)"
#
# Stops and removes the service, the program and its own ffmpeg (/opt/mandarin-dac-bridge), and its
# settings and what the page downloaded (/var/lib/mandarin-dac-bridge). The packages the installer added
# (ALSA's library, and the compilers if it built here) stay: other programs may use them.
set -uo pipefail

SERVICE="mandarin-dac-bridge"
if [ "$(id -u)" != 0 ]; then
  echo "Run it as root: sudo bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/meltface-80/Mandarin-DAC-Bridge/main/tools/linux/uninstall.sh)\""
  exit 1
fi
systemctl disable --now "$SERVICE" 2>/dev/null
rm -f "/etc/systemd/system/$SERVICE.service"
rm -rf "/etc/systemd/system/$SERVICE.service.d"
systemctl daemon-reload 2>/dev/null
rm -rf /opt/mandarin-dac-bridge /var/lib/mandarin-dac-bridge
echo "Mandarin DAC Bridge is removed. The DACs are this machine's again."
