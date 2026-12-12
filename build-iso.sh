#!/bin/bash
# Build the bootable AzureOS 64-bit ISO.
#
# Must run as root on a Debian/Ubuntu x86_64 host (or in GitHub Actions). The
# script bootstraps a complete Debian 12 Bookworm amd64 root filesystem,
# installs the AzureOS package set and desktop layer, builds Picom 12.5, then
# packs everything into a hybrid BIOS/UEFI ISO with GRUB.
#
# Usage:
#   sudo bash build-iso.sh
#   OUTPUT=/tmp/AzureOS.iso KEEP_BUILD=1 sudo -E bash build-iso.sh
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BUILD=${BUILD_DIR:-"$ROOT/build"}
ROOTFS="$BUILD/rootfs"
ISODIR="$BUILD/iso"
OUTPUT=${OUTPUT:-"$ROOT/AzureOS-64bit.iso"}
SUITE=${SUITE:-bookworm}
MIRROR=${MIRROR:-http://deb.debian.org/debian}
SECURITY=${SECURITY:-http://security.debian.org/debian-security}

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C

log() { printf '\n== %s ==\n' "$*"; }
note() { printf '  %s\n' "$*"; }
warn() { printf '  AVISO: %s\n' "$*" >&2; }

if [ "$(id -u)" -ne 0 ]; then
  echo "build-iso.sh: execute como root: sudo bash build-iso.sh" >&2
  exit 1
fi
case "$(uname -m)" in
  x86_64|amd64) ;;
  *) echo "build-iso.sh: é necessário um host x86_64 (atual: $(uname -m))." >&2; exit 1 ;;
esac

MOUNTS=()
FINISHED=0

unmount_all() {
  set +e
  local mountpoint
  for ((i=${#MOUNTS[@]}-1; i>=0; i--)); do
    mountpoint=${MOUNTS[i]}
    umount -R "$mountpoint" >/dev/null 2>&1
    if mountpoint -q "$mountpoint"; then
      umount -l "$mountpoint" >/dev/null 2>&1
    fi
  done
  MOUNTS=()
  set -e
}

cleanup() {
  set +e
  unmount_all
  if [ "$FINISHED" -eq 1 ] && [ "${KEEP_BUILD:-0}" != "1" ]; then
    rm -rf "$BUILD"
  fi
  set -e
}
trap cleanup EXIT

log "Verificando as ferramentas do host"
HOST_DEPS=(
  debootstrap squashfs-tools xorriso mtools dosfstools
  grub-common grub2-common grub-pc-bin grub-efi-amd64-bin
  zstd xz-utils curl ca-certificates
)
MISSING=()
for package in "${HOST_DEPS[@]}"; do
  if ! dpkg-query -W -f='${Status}' "$package" 2>/dev/null | grep -q "install ok installed"; then
    MISSING+=("$package")
  fi
done
if [ "${#MISSING[@]}" -gt 0 ]; then
  note "instalando: ${MISSING[*]}"
  apt-get update -o Acquire::Retries=3
  apt-get install -y --no-install-recommends "${MISSING[@]}"
fi
for command in debootstrap mksquashfs grub-mkrescue xorriso; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "build-iso.sh: comando ausente: $command" >&2
    exit 1
  }
done

log "Criando o sistema base Debian ${SUITE} amd64"
rm -rf "$ROOTFS" "$ISODIR" "$OUTPUT" "$OUTPUT.sha256"
mkdir -p "$BUILD"
debootstrap \
  --arch=amd64 \
  --variant=minbase \
  --components=main,contrib,non-free,non-free-firmware \
  --include=ca-certificates,curl,gnupg \
  "$SUITE" "$ROOTFS" "$MIRROR"

cat > "$ROOTFS/etc/apt/sources.list" <<EOF
deb $MIRROR $SUITE main contrib non-free non-free-firmware
deb $MIRROR $SUITE-updates main contrib non-free non-free-firmware
deb $SECURITY $SUITE-security main contrib non-free non-free-firmware
EOF
rm -rf "$ROOTFS"/etc/apt/sources.list.d/*

if [ -s /run/systemd/resolve/resolv.conf ]; then
  cp -L /run/systemd/resolve/resolv.conf "$ROOTFS/etc/resolv.conf"
else
  cp -L /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
fi
if ! grep -qE '^nameserver[[:space:]]+[0-9]' "$ROOTFS/etc/resolv.conf" ||
   grep -qE '^nameserver[[:space:]]+127\.' "$ROOTFS/etc/resolv.conf"; then
  printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$ROOTFS/etc/resolv.conf"
fi

log "Montando os sistemas de arquivos virtuais"
mkdir -p "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev/pts" "$ROOTFS/run"
mount -t proc proc "$ROOTFS/proc"; MOUNTS+=("$ROOTFS/proc")
mount --bind /sys "$ROOTFS/sys"; MOUNTS+=("$ROOTFS/sys")
mount --bind /dev "$ROOTFS/dev"; MOUNTS+=("$ROOTFS/dev")
mount --bind /dev/pts "$ROOTFS/dev/pts"; MOUNTS+=("$ROOTFS/dev/pts")

# Keep package post-install scripts from starting daemons inside the chroot.
cat > "$ROOTFS/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
chmod 0755 "$ROOTFS/usr/sbin/policy-rc.d"

chroot_run() {
  chroot "$ROOTFS" env \
    DEBIAN_FRONTEND=noninteractive \
    HOME=/root \
    LC_ALL=C \
    LANG=C \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    "$@"
}

log "Configurando o APT e a arquitetura i386 (Wine 32 bits)"
chroot_run dpkg --add-architecture i386
printf '%s\n' \
  'lightdm shared/default-x-display-manager select lightdm' \
  'keyboard-configuration keyboard-configuration/layoutcode string br' \
  'keyboard-configuration keyboard-configuration/modelcode string pc105' \
  'keyboard-configuration keyboard-configuration/variantcode string abnt2' \
  'console-setup console-setup/charmap47 select UTF-8' \
  'locales locales/default_environment_locale select en_US.UTF-8' \
  'locales locales/locales_to_be_generated multiselect en_US.UTF-8 UTF-8, pt_BR.UTF-8 UTF-8' \
  'tzdata tzdata/Areas select America' \
  'tzdata tzdata/Zones/America select Sao_Paulo' \
  | chroot "$ROOTFS" debconf-set-selections
printf 'en_US.UTF-8 UTF-8\npt_BR.UTF-8 UTF-8\n' > "$ROOTFS/etc/locale.gen"
chroot_run apt-get update -o Acquire::Retries=3
chroot_run apt-get install -y --no-install-recommends locales
chroot_run locale-gen pt_BR.UTF-8 en_US.UTF-8
chroot_run update-locale LANG=pt_BR.UTF-8 LC_ALL=pt_BR.UTF-8

read_list() {
  sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' "$1"
}
mapfile -t BASE_PACKAGES < <(read_list "$ROOT/config/packages-base.list")
mapfile -t LIVE_PACKAGES < <(read_list "$ROOT/config/packages-live.list")

log "Instalando o conjunto de pacotes do AzureOS"
note "${#BASE_PACKAGES[@]} pacotes base + ${#LIVE_PACKAGES[@]} pacotes live"
chroot_run apt-get install -y \
  --no-install-recommends \
  -o Acquire::Retries=3 \
  -o Dpkg::Options::=--force-confdef \
  -o Dpkg::Options::=--force-confold \
  "${BASE_PACKAGES[@]}" "${LIVE_PACKAGES[@]}" \
  linux-image-amd64 initramfs-tools systemd-sysv
chroot_run apt-get clean

log "Copiando o AzureOS para dentro do sistema"
mkdir -p "$ROOTFS/opt/azureos-src"
tar -C "$ROOT" \
  --exclude=./build \
  --exclude=./.git \
  --exclude=./AzureOS-64bit.iso \
  --exclude=./AzureOS-64bit.iso.sha256 \
  -cf - . | tar -C "$ROOTFS/opt/azureos-src" -xf -

log "Aplicando a camada AzureOS na mídia ao vivo"
chroot_run env AZUREOS_BUILD=iso \
  bash /opt/azureos-src/scripts/azure-setup.sh \
  --system --live --from-repo /opt/azureos-src --skip-packages
rm -rf "$ROOTFS/opt/azureos-src"

log "Compilando o Picom 12.5 (animações de janelas)"
chroot_run /usr/local/bin/azure-build-picom.sh --clean-deps

log "Preparando a sessão ao vivo"
printf 'azureos\n' > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<'EOF'
127.0.0.1	localhost
127.0.1.1	azureos

# The following lines are desirable for IPv6 capable hosts
::1	localhost ip6-localhost ip6-loopback
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
EOF

# The live medium is passwordless for the AzureOS helpers only. The installer
# deletes these two files before the first boot of the installed system.
install -d "$ROOTFS/etc/sudoers.d"
cat > "$ROOTFS/etc/sudoers.d/azure-live" <<'EOF'
# AzureOS live medium only — removed by the installer.
azure ALL=(ALL) NOPASSWD: ALL
EOF
chmod 0440 "$ROOTFS/etc/sudoers.d/azure-live"

install -d "$ROOTFS/etc/polkit-1/rules.d"
cat > "$ROOTFS/etc/polkit-1/rules.d/49-azure-live.rules" <<'EOF'
// AzureOS live medium only — removed by the installer.
polkit.addRule(function(action, subject) {
    if (subject.user == "azure" && action.id.indexOf("org.azureos.") === 0) {
        return polkit.Result.YES;
    }
});
EOF

if [ -x "$ROOTFS/usr/sbin/locale-gen" ]; then
  sed -i -e 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' \
         -e 's/^# *pt_BR.UTF-8 UTF-8/pt_BR.UTF-8 UTF-8/' \
         "$ROOTFS/etc/locale.gen" 2>/dev/null || true
  chroot_run locale-gen >/dev/null 2>&1 || true
fi

chroot_run systemctl set-default graphical.target >/dev/null 2>&1 || true
for unit in lightdm NetworkManager zramswap earlyoom azure-turbo-auto.timer systemd-binfmt live-config.service; do
  chroot_run systemctl enable "$unit" >/dev/null 2>&1 || true
done
chroot_run systemctl --global enable azure-wine.service >/dev/null 2>&1 || true

log "Limpando o sistema para a mídia"
rm -f "$ROOTFS/usr/sbin/policy-rc.d"
: > "$ROOTFS/etc/machine-id"
rm -f "$ROOTFS/var/lib/dbus/machine-id" \
      "$ROOTFS/var/lib/systemd/random-seed" \
      "$ROOTFS"/etc/ssh/ssh_host_* 2>/dev/null || true
rm -rf "$ROOTFS"/var/lib/apt/lists/* \
       "$ROOTFS"/var/cache/apt/archives/*.deb \
       "$ROOTFS"/var/log/journal \
       "$ROOTFS"/root/.cache \
       "$ROOTFS"/tmp/* \
       "$ROOTFS"/var/tmp/*
find "$ROOTFS/var/log" -type f -delete 2>/dev/null || true
rm -f "$ROOTFS/root/.bash_history" "$ROOTFS/root/.wget-hsts"
chroot_run apt-get clean

log "Atualizando o initramfs (live-boot, Plymouth e firmware)"
chroot_run update-initramfs -u -k all

log "Desmontando o sistema e preparando a imagem"
unmount_all
mkdir -p "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev" "$ROOTFS/run" "$ROOTFS/tmp"
rm -rf "$ROOTFS"/run/* "$ROOTFS"/tmp/*

KERNEL=$(find "$ROOTFS/boot" -maxdepth 1 -name 'vmlinuz-*' | sort -V | tail -n 1)
INITRD=$(find "$ROOTFS/boot" -maxdepth 1 -name 'initrd.img-*' | sort -V | tail -n 1)
if [ -z "$KERNEL" ] || [ ! -s "$KERNEL" ]; then
  echo "build-iso.sh: kernel não encontrado em $ROOTFS/boot" >&2
  exit 1
fi
if [ -z "$INITRD" ] || [ ! -s "$INITRD" ]; then
  echo "build-iso.sh: initramfs não encontrado em $ROOTFS/boot" >&2
  exit 1
fi
note "kernel: $(basename "$KERNEL")"

mkdir -p "$ISODIR/live" "$ISODIR/boot/grub/themes/azure" "$ISODIR/boot/grub/fonts"
cp -L "$KERNEL" "$ISODIR/live/vmlinuz"
cp -L "$INITRD" "$ISODIR/live/initrd.img"
if [ -f /usr/share/grub/unicode.pf2 ]; then
  cp /usr/share/grub/unicode.pf2 "$ISODIR/boot/grub/fonts/unicode.pf2"
fi

log "Compactando o sistema de arquivos (squashfs)"
rm -f "$ISODIR/live/filesystem.squashfs"
if ! mksquashfs "$ROOTFS" "$ISODIR/live/filesystem.squashfs" \
    -noappend -no-progress -comp zstd -Xcompression-level 15 -b 256K; then
  warn "zstd indisponível no mksquashfs; usando xz."
  rm -f "$ISODIR/live/filesystem.squashfs"
  mksquashfs "$ROOTFS" "$ISODIR/live/filesystem.squashfs" \
    -noappend -no-progress -comp xz -b 512K
fi

cp "$ROOT/config/grub/theme/theme.txt" "$ISODIR/boot/grub/themes/azure/theme.txt"
if [ -f "$ROOT/assets/wallpaper.png" ]; then
  cp "$ROOT/assets/wallpaper.png" "$ISODIR/boot/grub/themes/azure/background.png"
fi

cat > "$ISODIR/boot/grub/grub.cfg" <<'EOF'
set default=0
set timeout=8
insmod all_video
insmod gfxterm
insmod png
insmod gfxmenu

if loadfont /boot/grub/fonts/unicode.pf2 ; then
    set gfxmode=auto
    terminal_output gfxterm
fi
if [ -f /boot/grub/themes/azure/theme.txt ]; then
    set theme=/boot/grub/themes/azure/theme.txt
fi

menuentry "AzureOS 64-bit — Experimentar sem instalar" --class azureos {
    linux /live/vmlinuz boot=live components username=azure hostname=azureos \
        locales=pt_BR.UTF-8 keyboard-layouts=br timezone=America/Sao_Paulo \
        quiet splash
    initrd /live/initrd.img
}

menuentry "AzureOS 64-bit — Modo de compatibilidade" --class azureos {
    linux /live/vmlinuz boot=live components username=azure hostname=azureos \
        locales=pt_BR.UTF-8 keyboard-layouts=br timezone=America/Sao_Paulo \
        nomodeset xforcevesa quiet splash
    initrd /live/initrd.img
}

menuentry "Reiniciar" {
    reboot
}

menuentry "Desligar" {
    halt
}
EOF

log "Gerando o ISO híbrido (BIOS + UEFI)"
grub-mkrescue -o "$OUTPUT" "$ISODIR"

if [ ! -s "$OUTPUT" ]; then
  echo "build-iso.sh: o ISO não foi criado." >&2
  exit 1
fi
(
  cd "$(dirname "$OUTPUT")"
  sha256sum "$(basename "$OUTPUT")"
) > "$OUTPUT.sha256"

mkdir -p "$BUILD"
{
  echo "AzureOS ISO build"
  echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "suite: $SUITE"
  echo "kernel: $(basename "$KERNEL")"
  echo "iso: $(basename "$OUTPUT")"
  echo "size_bytes: $(stat -c %s "$OUTPUT")"
  echo "sha256: $(cut -d' ' -f1 "$OUTPUT.sha256")"
  if git -C "$ROOT" rev-parse --short HEAD >/dev/null 2>&1; then
    echo "commit: $(git -C "$ROOT" rev-parse --short HEAD)"
  fi
} > "$BUILD/build-info.txt"
cp "$BUILD/build-info.txt" "$OUTPUT.build-info.txt"

FINISHED=1
log "ISO pronto"
note "arquivo: $OUTPUT"
note "tamanho: $(du -h "$OUTPUT" | cut -f1)"
note "sha256: $(cut -d' ' -f1 "$OUTPUT.sha256")"
note "teste em VM: qemu-system-x86_64 -m 1024 -cdrom \"$OUTPUT\" -boot d"
