#!/bin/bash
#
# Mandarin DAC Bridge for Linux: the one-line installer (DietPi, Debian, Ubuntu, Raspberry Pi OS…;
# x86-64 or arm64, with systemd). Run as root:
#
#   sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/meltface-80/Mandarin-DAC-Bridge/main/tools/linux/install.sh)"
#
# Installs the bridge (one native program, built with .NET 10) and its own small ffmpeg with SoX, the
# only resampler the bridge uses, into /opt/mandarin-dac-bridge, keeps its settings in
# /var/lib/mandarin-dac-bridge, and runs it as a systemd service, mandarin-dac-bridge, now and at every
# boot, as root (the owner's decision, 2026-12-07, dev/design/install.md). Its log is systemd's:
# journalctl -u mandarin-dac-bridge.
#
# Both come from the repository's latest GitHub Release, checked against that release's SHA256SUMS: one
# that differs is refused, and nothing is changed. If there is no release, no build in it for this
# machine, or its build doesn't run here (a C library older than the one it was built against), the
# bridge is built here from the source instead (a private copy of the .NET SDK is downloaded for that,
# into /opt/mandarin-dac-bridge/.dotnet), and its ffmpeg too (tools/ffmpeg/build.sh, from ffmpeg's and
# libsoxr's pinned source), with the compilers from apt.
#
# Only ALSA's library is installed besides (and, to build here, the compilers). What the optional
# connections need (PulseAudio for Spotify, Python for Qobuz, bzip2 for Roon Bridge) is named at the end,
# not installed: every connection besides UPnP is off by default. Run it again to update; it keeps the
# settings. To remove it: tools/linux/uninstall.sh.
#
# Offline, or a build of your own: … install.sh)" -- --archive <a mandarin-dac-bridge-linux-*.tar.gz>
# installs that archive as it is, unchecked (nothing is downloaded for the bridge).
set -euo pipefail

OWNER_REPO="meltface-80/Mandarin-DAC-Bridge"
APP_DIR="/opt/mandarin-dac-bridge"
DATA_DIR="/var/lib/mandarin-dac-bridge"
BIN="$APP_DIR/mandarin-dac-bridge"
FFMPEG="$APP_DIR/ffmpeg/bin/ffmpeg"   # the bridge's own: looked for there first (Config.FfmpegFolders)
SERVICE="mandarin-dac-bridge"
UNIT="/etc/systemd/system/$SERVICE.service"

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }

# The latest release's tag, from where github.com/<repo>/releases/latest leads: "" when there is no
# release; fails when GitHub can't be reached.
latest_tag() {   # https://github.com/<owner>/<repo>
  local to
  to="$(curl -sSIL -o /dev/null -w '%{url_effective}' "$1/releases/latest")" || return 1
  case "$to" in */releases/tag/*) printf '%s' "${to##*/releases/tag/}" ;; esac
}

# A URL into a file: prints 200 when it came, 404 when there is none; fails on anything else.
fetch() {   # url, file
  local code
  code="$(curl -sSL -o "$2" -w '%{http_code}' "$1")" || return 1
  case "$code" in 200|404) printf '%s' "$code" ;; *) return 1 ;; esac
}

# A file's SHA-256 against its line in a SHA256SUMS: 0 it matches, 1 it doesn't (or SHA256SUMS has no
# line for it: release.yml lists every build), 3 its SHA-256 couldn't be worked out.
sum_check() {   # file, its name in the release, SHA256SUMS
  local want got
  want="$(awk -v n="$2" '$2 == n || $2 == "*" n { print tolower($1); exit }' "$3" 2>/dev/null || true)"
  got="$( (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1" 2>/dev/null || openssl dgst -sha256 -r "$1" 2>/dev/null) | awk '{ print tolower($1) }')"
  [ -n "$got" ] || return 3
  [ -n "$want" ] && [ "$got" = "$want" ]
}

# The release's name for this processor (uname -m): "" for one there is no build of.
rid_for() {   # machine
  case "$1" in
    x86_64|amd64)  printf 'linux-x64' ;;
    aarch64|arm64) printf 'linux-arm64' ;;
  esac
}

# The systemd service. Written afresh by each run: settings of your own go in a drop-in
# (systemctl edit mandarin-dac-bridge), which a later run leaves alone.
unit_file() {   # program, its folder, the data folder
  cat <<EOF
[Unit]
Description=Mandarin DAC Bridge
Documentation=https://github.com/$OWNER_REPO
Wants=network-online.target
After=network-online.target sound.target

[Service]
ExecStart=$1
WorkingDirectory=$2
Environment=PORT=55500
Environment=DATA_DIR=$3
Restart=always
RestartSec=3
KillSignal=SIGTERM
TimeoutStopSec=20

[Install]
WantedBy=multi-user.target
EOF
}

# Whether an ffmpeg has SoX. grep -c reads all it is given: with pipefail, grep -q could stop reading
# first, and ffmpeg, killed by SIGPIPE, would make a yes look like a no.
has_sox() { [ -x "$1" ] && "$1" -hide_banner -buildconf 2>&1 | grep -c -- '--enable-libsoxr' >/dev/null; }

# Whether this machine has a shared library (ldconfig's cache).
has_lib() { ldconfig -p 2>/dev/null | grep -q -- "$1"; }

APT_UPDATED=""
# Packages from apt; the first of each "a|b" that apt knows (names differ between releases).
apt_install() {   # package, or "name|other name", …
  local want="" p alt
  command -v apt-get >/dev/null 2>&1 || return 1
  if [ -z "$APT_UPDATED" ]; then apt-get update -qq >/dev/null || return 1; APT_UPDATED=1; fi
  for p in "$@"; do
    for alt in ${p//|/ }; do
      if apt-cache show "$alt" >/dev/null 2>&1; then want="$want $alt"; break; fi
    done
  done
  # shellcheck disable=SC2086 # one name each
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends $want >/dev/null
}

if [ "${BASH_SOURCE[0]:-$0}" != "$0" ]; then return 0; fi   # sourced (the tests): the functions only

ARCHIVE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --archive) ARCHIVE="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --) shift ;;
    *) echo "unknown option: $1"; exit 1 ;;
  esac
done
if [ -n "$ARCHIVE" ] && [ ! -f "$ARCHIVE" ]; then echo "There is no archive at '$ARCHIVE'. Nothing was changed."; exit 1; fi

if [ "$(uname)" != "Linux" ]; then echo "This installer is for Linux. See the README for macOS and Windows."; exit 1; fi
if [ "$(id -u)" != 0 ]; then
  echo "Run it as root: sudo bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/$OWNER_REPO/main/tools/linux/install.sh)\""
  exit 1
fi
if ! command -v systemctl >/dev/null 2>&1 || [ ! -d /run/systemd/system ]; then
  echo "This machine doesn't run systemd, which the installer uses to start the bridge at boot. Nothing was changed."
  exit 1
fi
RID="$(rid_for "$(uname -m)")"
if [ -z "$RID" ]; then
  echo "There is no build for this processor ($(uname -m)): the bridge runs on 64-bit x86 and ARM (a Raspberry Pi 4 or 5 on a 64-bit OS). Nothing was changed."
  exit 1
fi
for t in curl tar; do
  command -v "$t" >/dev/null 2>&1 || apt_install "$t" ca-certificates \
    || { echo "The installer needs $t. Install it, then run this line again."; exit 1; }
done

say "Installing Mandarin DAC Bridge. This takes a minute or two (longer the first time it builds); leave this window open."

# ALSA's library: the bridge opens the DACs with it.
if ! has_lib 'libasound.so.2'; then
  say "Installing ALSA's library…"
  apt_install 'libasound2t64|libasound2' \
    || { echo "The bridge needs ALSA's library (libasound.so.2). Install it, then run this line again."; exit 1; }
fi

# 1. The bridge and its ffmpeg: fetched (and checked) or built first. One already running is stopped only
#    to put the new ones in place, so a download refused or failed leaves it as it was.
mkdir -p "$APP_DIR" "$DATA_DIR"
chmod 700 "$DATA_DIR"   # the settings hold the connections' keys and tokens (CLAUDE.md, Secrets)
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
unreachable() { echo "Couldn't download from GitHub. Check this machine's connection and run this line again (nothing was changed)."; exit 1; }

need_tools() {   # the compilers, to build here
  command -v clang >/dev/null 2>&1 && command -v make >/dev/null 2>&1 && command -v cc >/dev/null 2>&1 \
    && [ -f /usr/include/zlib.h ] && [ -f /usr/include/openssl/ssl.h ] && command -v xz >/dev/null 2>&1 && return 0
  say "Installing the compilers to build it here…"
  apt_install clang build-essential zlib1g-dev libssl-dev xz-utils \
    || { echo "Building here needs clang, gcc, make, xz and zlib's and OpenSSL's headers. Install them, then run this line again."; exit 1; }
}
SRC=""
source_tree() {   # the repository's main, fetched once
  if [ -z "$SRC" ]; then
    curl -fsSL "https://codeload.github.com/$OWNER_REPO/tar.gz/refs/heads/main" | tar -xz -C "$TMP" || unreachable
    SRC="$(find "$TMP" -maxdepth 1 -type d -name 'Mandarin-DAC-Bridge-*' | head -1)"
  fi
}

NAME="mandarin-dac-bridge-$RID.tar.gz"
NEW=""
NEWFF=""
got=""
sums=""
if [ -n "$ARCHIVE" ]; then
  say "Installing from $ARCHIVE (unchecked)…"
  cp "$ARCHIVE" "$TMP/bridge.tar.gz"
  TAG="the archive"; got=200; sums=local
else
  say "Downloading Mandarin DAC Bridge…"
  TAG="$(latest_tag "https://github.com/$OWNER_REPO")" || unreachable
fi
if [ -z "$ARCHIVE" ] && [ -n "$TAG" ]; then
  AT="https://github.com/$OWNER_REPO/releases/download/$TAG"   # the build and its sums from the same release
  got="$(fetch "$AT/$NAME" "$TMP/bridge.tar.gz")" || unreachable
fi
if [ -n "$TAG" ] && [ "$got" = 200 ]; then
  if [ -z "$ARCHIVE" ]; then sums="$(fetch "$AT/SHA256SUMS" "$TMP/SHA256SUMS")" || unreachable; fi
  if [ "$sums" = local ]; then
    :
  elif [ "$sums" = 404 ]; then
    say "This release ($TAG) has no checksums (it came before they did): installing it unchecked."
  elif sum_check "$TMP/bridge.tar.gz" "$NAME" "$TMP/SHA256SUMS"; then
    say "Checked against the release's checksum."
  else
    case $? in
      3) echo "Couldn't work out the download's checksum (sha256sum). Nothing was changed." ;;
      *) echo "The downloaded build doesn't match the release's checksum, so it isn't installed (nothing was changed). Try again later; if it happens again, please report it." ;;
    esac
    exit 1
  fi
  mkdir -p "$TMP/release"
  tar -xzf "$TMP/bridge.tar.gz" -C "$TMP/release" && [ -f "$TMP/release/mandarin-dac-bridge" ] \
    || { echo "The release's build couldn't be unpacked. Nothing was changed; run this line again."; exit 1; }
  chmod +x "$TMP/release/mandarin-dac-bridge"
  if "$TMP/release/mandarin-dac-bridge" --version >/dev/null 2>&1; then
    NEW="$TMP/release/mandarin-dac-bridge"
    has_sox "$TMP/release/ffmpeg/bin/ffmpeg" && NEWFF="$TMP/release/ffmpeg"
  else
    say "The release's build ($TAG) doesn't run on this machine (its C library is older than the build's): building it here instead."
  fi
fi
if [ -z "$NEW" ]; then
  [ -n "$TAG" ] && [ "$got" != 200 ] && say "The release ($TAG) has no build for $RID."
  say "Building the bridge here (a few minutes, once)…"
  need_tools
  DOTNET_DIR="$APP_DIR/.dotnet"
  # The SDK stops at once on a machine without ICU (libicu: DietPi and other minimal installs have
  # none) unless told to run without it. The build is the same: the bridge is InvariantGlobalization.
  export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1
  if [ ! -x "$DOTNET_DIR/dotnet" ] || ! "$DOTNET_DIR/dotnet" --list-sdks 2>/dev/null | grep -q '^10\.'; then
    curl -fsSL https://dot.net/v1/dotnet-install.sh -o "$TMP/dotnet-install.sh" || unreachable
    bash "$TMP/dotnet-install.sh" --channel 10.0 --install-dir "$DOTNET_DIR" --no-path >/dev/null \
      || { echo "The .NET SDK couldn't be downloaded. Nothing was changed; run this line again."; exit 1; }
  fi
  source_tree
  DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 "$DOTNET_DIR/dotnet" publish "$SRC/src/MandarinDacBridge" \
    -c Release -r "$RID" -o "$TMP/out" --nologo -v quiet \
    || { echo "The bridge couldn't be built (what went wrong is above). Nothing was changed."; exit 1; }
  NEW="$TMP/out/mandarin-dac-bridge"
fi
if [ -z "$NEWFF" ]; then
  # Built here, or a release ffmpeg that doesn't run here: built from its and libsoxr's pinned source.
  say "Building its ffmpeg (with SoX) here, once…"
  need_tools
  source_tree
  bash "$SRC/tools/ffmpeg/build.sh" "$RID" "$TMP/ffmpeg-built" \
    || { echo "Its ffmpeg couldn't be built (what went wrong is above). Nothing was changed."; exit 1; }
  NEWFF="$TMP/ffmpeg-built"
fi

# 2. A bridge in Docker from the earlier instructions would hold the DACs and the port: stopped, and kept
#    from starting again (the container and its volume stay, to remove by hand). Its settings (with the
#    Soloist key and Plex's token) and Roon's tokens come along when this machine has no settings yet.
if command -v docker >/dev/null 2>&1 && docker inspect "$SERVICE" >/dev/null 2>&1; then
  say "Stopping the bridge's Docker container (the native one replaces it)…"
  if [ ! -f "$DATA_DIR/settings.json" ] && docker cp "$SERVICE:/data/settings.json" "$DATA_DIR/settings.json" >/dev/null 2>&1; then
    docker cp "$SERVICE:/data/roon-api.json" "$DATA_DIR/roon-api.json" >/dev/null 2>&1 || true   # none unless Roon was used
    chown root:root "$DATA_DIR"/*.json; chmod 600 "$DATA_DIR"/*.json
    echo "Its settings were copied. What the page downloaded (Soloist, QobuzProxy, Caldera, Roon Bridge) is downloaded again from the page."
  fi
  docker update --restart=no "$SERVICE" >/dev/null 2>&1 || true
  docker stop "$SERVICE" >/dev/null 2>&1 || true
  echo "The container is stopped and won't start again. To remove it: docker rm $SERVICE"
fi

systemctl stop "$SERVICE" 2>/dev/null || true   # a second run: the one running is replaced now
mv -f "$NEW" "$BIN"
chmod 755 "$BIN"
rm -rf "$APP_DIR/ffmpeg"
mv "$NEWFF" "$APP_DIR/ffmpeg"
has_sox "$FFMPEG" \
  || echo "Its own ffmpeg was installed but didn't answer here as it should: the bridge will use another ffmpeg with SoX, if this machine has one, and its log says which."

say "The USB DACs it can see:"
"$BIN" --list || { echo "The bridge was installed but can't read this machine's sound devices."; exit 1; }

# 3. Start it now and at every boot.
unit_file "$BIN" "$APP_DIR" "$DATA_DIR" > "$UNIT"
systemctl daemon-reload
systemctl enable --quiet "$SERVICE"
systemctl restart "$SERVICE"

say "Starting Mandarin DAC Bridge…"
PORT="$(systemctl show "$SERVICE" -p Environment --value 2>/dev/null | tr ' ' '\n' | sed -n 's/^PORT=//p' | tail -1)"
PORT="${PORT:-55500}"
up=""
for _ in $(seq 1 30); do
  if curl -fs "http://localhost:$PORT/api/health" >/dev/null 2>&1; then up=1; break; fi
  sleep 1
done
if [ -z "$up" ]; then
  echo "It didn't start. What it said: journalctl -u $SERVICE -n 50"
  exit 1
fi

IP="$(hostname -I 2>/dev/null | awk '{ print $1 }')"
[ -n "$IP" ] || IP="<this machine's address>"
say "Mandarin DAC Bridge $("$BIN" --version) is running."
echo "  Its page: http://$IP:$PORT"
echo
echo "Each USB DAC is now on your network as \"<its name> (Bridge)\":"
echo "  • Audirvana: Settings → Audio → choose \"<DAC> (Bridge)\" under UPnP, not the DAC itself."
echo "  • Mandarin:  Settings → Audio Devices → choose \"<DAC> (Bridge)\"."
echo
echo "Optional connections need, when you switch them on: Spotify, PulseAudio (apt install pulseaudio);"
echo "Qobuz, Python 3.10 or later with venv (apt install python3-venv); Roon Bridge, bzip2 (apt install bzip2)."
echo "Its log: journalctl -u $SERVICE -f · Settings of your own: systemctl edit $SERVICE"
echo "To update, run the install line again. To remove it:"
echo "  sudo bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/$OWNER_REPO/main/tools/linux/uninstall.sh)\""
