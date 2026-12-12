#!/bin/bash
# Build Picom 12.5 from source — the version that supports window animations.
#
# Debian 12 ships Picom 9.1, which cannot do the macOS-style open/close
# animations used by AzureOS. This script installs the build dependencies,
# verifies the upstream tarball, builds Picom for the XRender backend and
# installs it in /usr/local/bin/picom. The Debian package remains available as
# a fallback.
#
# Usage: azure-build-picom.sh [--clean-deps] [--force]
set -euo pipefail

VERSION="12.5"
URL="https://github.com/yshui/picom/archive/refs/tags/v${VERSION}.tar.gz"
SHA256="627FA5D7C590DF3BA8D2C41EB35D3859F7826BD28FA49E92A0E04FB60ED77904"
CLEAN_DEPS=0
FORCE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --clean-deps) CLEAN_DEPS=1 ;;
    --force) FORCE=1 ;;
    -h|--help)
      echo "Uso: azure-build-picom.sh [--clean-deps] [--force]"
      exit 0
      ;;
    *) echo "azure-build-picom: opção desconhecida: $1" >&2; exit 2 ;;
  esac
  shift
done

if [ "$(id -u)" -ne 0 ]; then
  echo "azure-build-picom: execute como root (sudo)." >&2
  exit 1
fi

log() { printf '  %s\n' "$*"; }

if [ "$FORCE" -eq 0 ] && [ -x /usr/local/bin/picom ]; then
  if /usr/local/bin/picom --version 2>/dev/null | grep -q "12\\.5"; then
    log "Picom 12.5 já está instalado em /usr/local/bin/picom."
    exit 0
  fi
fi

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DEPS_FILE=/usr/share/azureos/packages-build.list
if [ ! -f "$DEPS_FILE" ]; then
  for candidate in "$SCRIPT_DIR/../config/packages-build.list" "$SCRIPT_DIR/config/packages-build.list"; do
    if [ -f "$candidate" ]; then
      DEPS_FILE=$candidate
      break
    fi
  done
fi

BUILD_DEPS=()
if [ -f "$DEPS_FILE" ]; then
  while IFS= read -r line; do
    line=${line%%#*}
    line=$(printf '%s' "$line" | tr -d '[:space:]')
    [ -n "$line" ] && BUILD_DEPS+=("$line")
  done < "$DEPS_FILE"
fi
if [ "${#BUILD_DEPS[@]}" -eq 0 ]; then
  BUILD_DEPS=(
    build-essential meson ninja-build cmake git pkg-config
    libev-dev libconfig-dev uthash-dev libpcre2-dev libdbus-1-dev libpixman-1-dev
    libx11-dev libx11-xcb-dev libxext-dev libxrender-dev
    libxcb1-dev libxcb-composite0-dev libxcb-damage0-dev libxcb-glx0-dev
    libxcb-image0-dev libxcb-present-dev libxcb-randr0-dev libxcb-render0-dev
    libxcb-render-util0-dev libxcb-shape0-dev libxcb-shm0-dev libxcb-sync-dev
    libxcb-util-dev libxcb-xfixes0-dev
  )
fi

log "Instalando dependências de compilação…"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  ca-certificates curl "${BUILD_DEPS[@]}"

WORK=$(mktemp -d /tmp/azureos-picom.XXXXXX)
cleanup() {
  rm -rf "$WORK"
}
trap cleanup EXIT

log "Baixando Picom ${VERSION}…"
curl -fsSL --retry 3 --retry-delay 2 -o "$WORK/picom.tar.gz" "$URL"
printf '%s  %s\n' "$SHA256" "$WORK/picom.tar.gz" | sha256sum -c - >/dev/null
log "SHA256 verificado."

tar -xzf "$WORK/picom.tar.gz" -C "$WORK"
SOURCE="$WORK/picom-${VERSION}"
if [ ! -d "$SOURCE" ]; then
  echo "azure-build-picom: pacote inesperado (diretório picom-${VERSION} ausente)." >&2
  exit 1
fi

log "Compilando Picom ${VERSION} (backend XRender, sem OpenGL)…"
(
  cd "$SOURCE"
  meson setup build \
    --prefix=/usr/local \
    --buildtype=release \
    -Dopengl=false \
    -Dvsync_drm=false \
    -Dwith_docs=false \
    -Ddbus=true \
    -Dcompton=false
  ninja -C build
  ninja -C build install
)

if [ ! -x /usr/local/bin/picom ]; then
  echo "azure-build-picom: /usr/local/bin/picom não foi criado." >&2
  exit 1
fi
hash -r
log "Instalado: $(/usr/local/bin/picom --version 2>/dev/null | head -n 1)"

if [ "$CLEAN_DEPS" -eq 1 ]; then
  log "Removendo ferramentas de compilação…"
  # Libraries installed only as -dev dependencies are needed at runtime by the
  # binary built with meson (not tracked by dpkg), so protect them first.
  RUNTIME_LIBS=(
    libev4 libconfig9 libpcre2-8-0 libdbus-1-3 libpixman-1-0
    libx11-6 libx11-xcb1 libxext6 libxrender1
    libxcb1 libxcb-composite0 libxcb-damage0 libxcb-glx0 libxcb-image0
    libxcb-present0 libxcb-randr0 libxcb-render0 libxcb-render-util0
    libxcb-shape0 libxcb-shm0 libxcb-sync1 libxcb-util1 libxcb-xfixes0
  )
  for lib in "${RUNTIME_LIBS[@]}"; do
    if dpkg-query -W -f='${Status}' "$lib" 2>/dev/null | grep -q "install ok installed"; then
      apt-mark manual "$lib" >/dev/null 2>&1 || true
    fi
  done
  PURGE=()
  for dep in "${BUILD_DEPS[@]}"; do
    case "$dep" in
      ca-certificates|curl) ;; # useful tools, keep them
      *) PURGE+=("$dep") ;;
    esac
  done
  if [ "${#PURGE[@]}" -gt 0 ]; then
    DEBIAN_FRONTEND=noninteractive apt-get purge -y "${PURGE[@]}" >/dev/null
  fi
  DEBIAN_FRONTEND=noninteractive apt-get autoremove -y >/dev/null
  apt-get clean
  log "Ambiente de compilação limpo."
fi
