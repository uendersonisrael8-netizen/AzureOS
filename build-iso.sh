#!/bin/bash
# Build the bootable AzureOS ISO (32-bit i686-PAE + 64-bit amd64 dual-arch).
#
# Must run as root on a Debian/Ubuntu host (or in GitHub Actions). The script
# bootstraps a minimal Debian 12 Bookworm rootfs, installs the AzureOS package
# set, builds Picom 12.5, then packs everything into a hybrid BIOS/UEFI ISO
# with GRUB + ISOLINUX for maximum legacy BIOS compatibility (Intel Atom,
# netbooks 2008-2015). Target: <256 MB RAM idle on 1 GB machines.
#
# Usage:
#   sudo bash build-iso.sh [ARCH=amd64|i386]
#   OUTPUT=/tmp/AzureOS.iso ARCH=i386 KEEP_BUILD=1 sudo -E bash build-iso.sh
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BUILD=${BUILD_DIR:-"$ROOT/build"}
ROOTFS="$BUILD/rootfs"
ISODIR="$BUILD/iso"
ARCH=${ARCH:-amd64}
case "$ARCH" in
  amd64|x86_64) DEB_ARCH=amd64; KERNEL_PKG=linux-image-cloud-amd64; ISO_SUFFIX="64bit" ;;
  i386|i686)    DEB_ARCH=i386;    KERNEL_PKG=linux-image-686-pae;   ISO_SUFFIX="32bit" ;;
  *) echo "build-iso.sh: ARCH deve ser amd64 ou i386 (recebido: $ARCH)" >&2; exit 1 ;;
esac
OUTPUT=${OUTPUT:-"$ROOT/AzureOS-${ISO_SUFFIX}.iso"}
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
# Host can be x86_64 building i386 via debootstrap --foreign + qemu-user-static
# or native i386 host. We only require debootstrap + qemu-user-static for cross-build.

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
  grub-common grub2-common grub-pc-bin grub-efi-amd64-bin grub-efi-ia32-bin
  isolinux syslinux-common syslinux-efi syslinux-utils
  imagemagick
  zstd xz-utils curl ca-certificates
)
# qemu-user-static needed only for cross-architecture builds (x86_64 host -> i386 target)
if [ "$DEB_ARCH" != "$(dpkg --print-architecture)" ]; then
  HOST_DEPS+=(qemu-user-static)
fi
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
for command in debootstrap mksquashfs grub-mkrescue xorriso isohybrid; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "build-iso.sh: comando ausente: $command" >&2
    exit 1
  }
done

log "Criando o sistema base Debian ${SUITE} ${DEB_ARCH}"
rm -rf "$ROOTFS" "$ISODIR" "$OUTPUT" "$OUTPUT.sha256"
mkdir -p "$BUILD"

# chroot helper — defined early so cross-architecture builds can use it too.
chroot_run() {
  chroot "$ROOTFS" env \
    DEBIAN_FRONTEND=noninteractive \
    HOME=/root \
    LC_ALL=C \
    LANG=C \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    "$@"
}

# Cross-architecture debootstrap requires --foreign + second-stage via qemu-user-static
if [ "$DEB_ARCH" = "$(dpkg --print-architecture)" ]; then
  debootstrap \
    --arch="$DEB_ARCH" \
    --variant=minbase \
    --components=main,contrib,non-free,non-free-firmware \
    --include=ca-certificates,curl,gnupg \
    "$SUITE" "$ROOTFS" "$MIRROR"
else
  # Cross-architecture debootstrap (e.g. amd64 host building i386 target).
  # Requires qemu-user-static to run the second stage inside the chroot.
  QEMU_STATIC=""
  for q in /usr/bin/qemu-${DEB_ARCH}-static /usr/bin/qemu-*-static; do
    if [ -f "$q" ]; then QEMU_STATIC="$q"; break; fi
  done
  if [ -z "$QEMU_STATIC" ]; then
    echo "build-iso.sh: qemu-user-static não encontrado para arquitetura ${DEB_ARCH}." >&2
    echo "  Instale com: apt-get install qemu-user-static" >&2
    exit 1
  fi

  # First stage (foreign architecture)
  debootstrap \
    --arch="$DEB_ARCH" \
    --variant=minbase \
    --components=main,contrib,non-free,non-free-firmware \
    --include=ca-certificates,curl,gnupg \
    --foreign \
    "$SUITE" "$ROOTFS" "$MIRROR"

  # Second stage inside chroot via qemu-user-static
  cp "$QEMU_STATIC" "$ROOTFS/usr/bin/"
  if ! chroot_run /debootstrap/debootstrap --second-stage; then
    echo "build-iso.sh: debootstrap second-stage falhou para ${DEB_ARCH}." >&2
    echo "  Verifique se o qemu-user-static está funcionando corretamente." >&2
    exit 1
  fi
  rm -f "$ROOTFS/usr/bin/$(basename "$QEMU_STATIC")"
fi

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

log "Configurando o APT e arquiteturas (Wine 32 bits no amd64)"
if [ "$DEB_ARCH" = "amd64" ]; then
  chroot_run dpkg --add-architecture i386
fi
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

# Architecture-specific package substitutions (i386 vs amd64).
# On i386: wine64 doesn't exist; wine32:i386 becomes wine32; grub-efi-amd64-bin
# becomes grub-efi-ia32-bin; amd64-microcode is unavailable.
ARCH_PACKAGES=()
for pkg in "${BASE_PACKAGES[@]}" "${LIVE_PACKAGES[@]}" "$KERNEL_PKG" initramfs-tools systemd-sysv; do
  case "$DEB_ARCH" in
    i386)
      case "$pkg" in
        wine64) continue ;;
        wine32:i386) ARCH_PACKAGES+=("wine32") ;;
        grub-efi-amd64-bin) ARCH_PACKAGES+=("grub-efi-ia32-bin") ;;
        amd64-microcode) continue ;;
        *) ARCH_PACKAGES+=("$pkg") ;;
      esac
      ;;
    *) ARCH_PACKAGES+=("$pkg") ;;
  esac
done

# Filter out any remaining packages unavailable for this architecture.
AVAILABLE_PACKAGES=()
UNAVAILABLE_PACKAGES=()
for pkg in "${ARCH_PACKAGES[@]}"; do
  if chroot_run apt-cache show "$pkg" >/dev/null 2>&1; then
    AVAILABLE_PACKAGES+=("$pkg")
  else
    UNAVAILABLE_PACKAGES+=("$pkg")
  fi
done
if [ "${#UNAVAILABLE_PACKAGES[@]}" -gt 0 ]; then
  note "pacotes indisponíveis para ${DEB_ARCH} (ignorados): ${UNAVAILABLE_PACKAGES[*]}"
fi

log "Instalando o conjunto de pacotes do AzureOS (kernel otimizado: $KERNEL_PKG)"
note "${#AVAILABLE_PACKAGES[@]} pacotes disponíveis"
chroot_run apt-get install -y \
  --no-install-recommends \
  -o Acquire::Retries=3 \
  -o Dpkg::Options::=--force-confdef \
  -o Dpkg::Options::=--force-confold \
  "${AVAILABLE_PACKAGES[@]}"
chroot_run apt-get clean

log "Copiando o AzureOS para dentro do sistema"
mkdir -p "$ROOTFS/opt/azureos-src"
tar -C "$ROOT" \
  --exclude=./build \
  --exclude=./.git \
  --exclude=./AzureOS-*.iso \
  --exclude=./AzureOS-*.iso.sha256 \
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

# Disable heavy services by default for low-RAM machines
chroot_run systemctl set-default graphical.target >/dev/null 2>&1 || true
for unit in lightdm zramswap earlyoom azure-turbo-auto.timer systemd-binfmt live-config.service; do
  chroot_run systemctl enable "$unit" >/dev/null 2>&1 || true
done
# NetworkManager started on-demand via dbus; disable auto-start to save RAM
chroot_run systemctl disable NetworkManager >/dev/null 2>&1 || true
# Disable bluetooth, cups, avahi, plymouth by default
chroot_run systemctl disable bluetooth >/dev/null 2>&1 || true
chroot_run systemctl disable cups >/dev/null 2>&1 || true
chroot_run systemctl disable avahi-daemon >/dev/null 2>&1 || true
chroot_run systemctl disable plymouth-start >/dev/null 2>&1 || true
chroot_run systemctl --global enable azure-wine.service >/dev/null 2>&1 || true

# Mask plymouth to prevent it from being pulled in
chroot_run systemctl mask plymouth-start plymouth-read-write plymouth-quit >/dev/null 2>&1 || true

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

log "Garantindo pacotes essenciais do live-boot antes do initramfs"
# live-boot e live-boot-initramfs-tools são obrigatórios para o initramfs
# montar o sistema de arquivos ao vivo (squashfs + ISO). Eles constam em
# packages-live.list mas, por segurança, instalamos explicitamente aqui.
if chroot_run apt-cache show live-boot >/dev/null 2>&1; then
  AVAILABLE_PACKAGES+=("live-boot")
fi
if chroot_run apt-cache show live-boot-initramfs-tools >/dev/null 2>&1; then
  AVAILABLE_PACKAGES+=("live-boot-initramfs-tools")
fi
if [ "${#AVAILABLE_PACKAGES[@]}" -gt 0 ]; then
  chroot_run apt-get install -y --no-install-recommends \
    -o Acquire::Retries=3 \
    -o Dpkg::Options::=--force-confdef \
    -o Dpkg::Options::=--force-confold \
    "${AVAILABLE_PACKAGES[@]}" >/dev/null 2>&1 || true
fi

# MODULES=most garante que os módulos de armazenamento/USB/firmware sejam
# incluídos no initramfs, evitando o erro "Unable to find a medium containing
# a live file system" (blkid vazio) no (initramfs).
if [ -f "$ROOTFS/etc/initramfs-tools/initramfs.conf" ]; then
  sed -i 's/^MODULES=.*/MODULES=most/' "$ROOTFS/etc/initramfs-tools/initramfs.conf"
else
  mkdir -p "$ROOTFS/etc/initramfs-tools"
  cat > "$ROOTFS/etc/initramfs-tools/initramfs.conf" <<'EOF'
MODULES=most
BUSYBOX=y
COMPRESS=xz
EOF
fi

# MODULES=most garante que os módulos de armazenamento/USB/firmware sejam
# incluídos no initramfs, evitando o erro "Unable to find a medium containing
# a live file system" (blkid vazio) no (initramfs).
# Abordagem corrigida: em vez de confiar apenas em modinfo dentro do chroot
# (que muitas vezes falha pois a árvore /lib/modules/ do kernel não está
# devidamente acessível), adicionamos dinamicamente os módulos verificando
# diretamente o kernel instalado no chroot via modinfo ou listando os .ko
# existentes. Módulos built-in ou inexistentes são adicionados como reserva.
if [ -f "$ROOTFS/etc/initramfs-tools/initramfs.conf" ]; then
  sed -i 's/^MODULES=.*/MODULES=most/' "$ROOTFS/etc/initramfs-tools/initramfs.conf"
else
  mkdir -p "$ROOTFS/etc/initramfs-tools"
  cat > "$ROOTFS/etc/initramfs-tools/initramfs.conf" <<'EOF'
MODULES=most
BUSYBOX=y
COMPRESS=xz
EOF
fi

# Módulos CRÍTICOS de armazenamento que DEVEM estar no initramfs para que
# o blkid consiga detectar dispositivos /dev/sd* e discos SATA/IDE.
# Esses módulos são adicionados independentemente do resultado do modinfo,
# garantindo cobertura mínima para boot em hardware antigo.
CRITICAL_MODULES="usbcore usb-common usb-storage uas ehci-hcd ehci-pci \
uhci-hcd ohci-hcd ohci-pci xhci-hcd xhci-pci isofs iso9660 squashfs \
overlay vfat fat nls_cp437 nls_ascii nls_utf8 ahci libahci ata_piix sd_mod \
sr_mod"

MODULES_CONF="$ROOTFS/etc/initramfs-tools/modules"
: > "$MODULES_CONF"

# Adiciona módulos críticos primeiro (sempre, independentemente do modinfo)
for mod in $CRITICAL_MODULES; do
  echo "$mod" >> "$MODULES_CONF"
done

# Tenta adicionar módulos adicionais via modinfo se disponível
# Verifica se modinfo está disponível e consegue ler a versão do kernel
KERNEL_VER=$(chroot_run uname -r 2>/dev/null || echo "")
if [ -n "$KERNEL_VER" ] && [ -f "$ROOTFS/lib/modules/$KERNEL_VER/modules.order" ]; then
  # Tenta ler módulos do kernel instalado no chroot
  for mod_path in $(chroot_run find "$ROOTFS/lib/modules/$KERNEL_VER/kernel/drivers" -name '*.ko' 2>/dev/null | head -50); do
    mod_name=$(basename "$mod_path" .ko)
    # Apenas adiciona se não estiver já na lista crítica
    if ! echo "$CRITICAL_MODULES" | grep -qw "$mod_name"; then
      echo "$mod_name" >> "$MODULES_CONF" 2>/dev/null || true
    fi
  done
fi

# Garante que o update-initramfs consiga acessar os módulos
# Definindo MODDIR para que o initramfs saiba onde encontrar os .ko
if [ -n "$KERNEL_VER" ] && [ -f "$ROOTFS/lib/modules/$KERNEL_VER/modules.order" ]; then
  echo "MODDIR=$ROOTFS/lib/modules/$KERNEL_VER" >> "$ROOTFS/etc/initramfs-tools/initramfs.conf"
fi

log "Gerando initramfs com módulos de armazenamento críticos"
# Remove initramfs antigo para forçar nova geração
rm -f "$ROOTFS/boot/initrd.img-*" 2>/dev/null || true
chroot_run update-initramfs -c -k all 2>&1 || {
  # Se falhar, tenta com -u em vez de -c
  chroot_run update-initramfs -u -k all 2>&1 || true
}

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

mkdir -p "$ISODIR/live" "$ISODIR/boot/grub/themes/azure" "$ISODIR/boot/grub/fonts" "$ISODIR/isolinux"
cp -L "$KERNEL" "$ISODIR/live/vmlinuz"
cp -L "$INITRD" "$ISODIR/live/initrd.img"
if [ -f /usr/share/grub/unicode.pf2 ]; then
  cp /usr/share/grub/unicode.pf2 "$ISODIR/boot/grub/fonts/unicode.pf2"
fi

log "Compactando o sistema de arquivos (squashfs, zstd nível 15 para melhor ratio em RAM baixa)"
rm -f "$ISODIR/live/filesystem.squashfs"
if ! mksquashfs "$ROOTFS" "$ISODIR/live/filesystem.squashfs" \
    -noappend -no-progress -comp zstd -Xcompression-level 15 -b 256K; then
  warn "zstd indisponível no mksquashfs; usando xz."
  rm -f "$ISODIR/live/filesystem.squashfs"
  mksquashfs "$ROOTFS" "$ISODIR/live/filesystem.squashfs" \
    -noappend -no-progress -comp xz -b 512K
fi

# O live-boot espera o arquivo .disk/info na raiz da ISO para identificar
# o sistema ao vivo. Sem ele, o initramfs não encontra a mídia.
mkdir -p "$ISODIR/.disk"
cat > "$ISODIR/.disk/info" <<'EOF'
AzureOS 1.1.3 "Atom Optimized" - Live i386/amd64
EOF
echo "AzureOS 1.1.3 Atom Optimized" > "$ISODIR/.disk/cd_type"
echo "full_cd/single" > "$ISODIR/.disk/type"
echo "AzureOS" > "$ISODIR/.disk/locale"

# Common kernel parameters for all entries (no quiet/splash for debugging)
# base: boot=live components username=azure hostname=azureos
# compat: noapic acpi=force nomodeset xforcevesa
# locale/kbd: locales=pt_BR.UTF-8 keyboard-layouts=br timezone=America/Sao_Paulo
# rootdelay=10: aguarda portas USB 2.0 antigas serem detectadas antes de montar
BASE_CMDLINE="boot=live components username=azure hostname=azureos locales=pt_BR.UTF-8 keyboard-layouts=br timezone=America/Sao_Paulo rootdelay=10"
COMPAT_CMDLINE="${BASE_CMDLINE} noapic acpi=force nomodeset xforcevesa"
DEBUG_CMDLINE="${BASE_CMDLINE} debug"

cat > "$ISODIR/boot/grub/grub.cfg" <<EOF
set default=0
set timeout=10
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

menuentry "AzureOS ${ISO_SUFFIX} — Live (recomendado)" --class azureos {
    linux /live/vmlinuz ${BASE_CMDLINE}
    initrd /live/initrd.img
}

menuentry "AzureOS ${ISO_SUFFIX} — Live (compatibilidade: nomodeset + noapic + acpi=force)" --class azureos {
    linux /live/vmlinuz ${COMPAT_CMDLINE}
    initrd /live/initrd.img
}

menuentry "AzureOS ${ISO_SUFFIX} — Live (debug: mostrar todo log do kernel)" --class azureos {
    linux /live/vmlinuz ${DEBUG_CMDLINE}
    initrd /live/initrd.img
}

menuentry "Reiniciar" {
    reboot
}

menuentry "Desligar" {
    halt
}
EOF

# ISOLINUX config for legacy BIOS (better compatibility with old Atom BIOSes)
cat > "$ISODIR/isolinux/isolinux.cfg" <<EOF
UI menu.c32
PROMPT 0
TIMEOUT 100
DEFAULT live

MENU TITLE AzureOS ${ISO_SUFFIX} — Boot Menu (BIOS Legacy)
MENU BACKGROUND splash.png
MENU COLOR border       30;44   #40ffffff #a0000000 std
MENU COLOR title        1;36;44 #90ffffff #a0000000 std
MENU COLOR sel          7;37;40 #e0ffffff #20ffffff all
MENU COLOR unsel        37;44   #50ffffff #a0000000 std

LABEL live
  MENU LABEL AzureOS ${ISO_SUFFIX} — Live (recomendado)
  KERNEL /live/vmlinuz
  APPEND initrd=/live/initrd.img ${BASE_CMDLINE}

LABEL live-compat
  MENU LABEL AzureOS ${ISO_SUFFIX} — Live (compatibilidade: nomodeset + noapic + acpi=force)
  KERNEL /live/vmlinuz
  APPEND initrd=/live/initrd.img ${COMPAT_CMDLINE}

LABEL live-debug
  MENU LABEL AzureOS ${ISO_SUFFIX} — Live (debug: mostrar todo log do kernel)
  KERNEL /live/vmlinuz
  APPEND initrd=/live/initrd.img ${DEBUG_CMDLINE}

LABEL reboot
  MENU LABEL Reiniciar
  COM32 reboot.c32

LABEL poweroff
  MENU LABEL Desligar
  COM32 poweroff.c32
EOF

# Copy ISOLINUX binaries
# Copy ISOLINUX binaries for legacy BIOS boot (try multiple paths).
# On Ubuntu/Debian, syslinux files may live under /usr/lib/ISOLINUX/ or
# /usr/lib/syslinux/bios/ depending on the package version.
# ldlinux.c32 é OBRIGATÓRIO para o ISOLINUX bootar; sem ele dá
# "ISOLINUX: Failed to load ldlinux.c32".
# Em Ubuntu/Debian, os arquivos podem estar em /usr/lib/ISOLINUX/,
# /usr/lib/syslinux/bios/ ou /usr/lib/syslinux/modules/bios/.
SYSLINUX_DIRS=(
  /usr/lib/ISOLINUX
  /usr/lib/syslinux/bios
  /usr/lib/syslinux/modules/bios
  /usr/lib/syslinux
)
for f in ldlinux.c32 isolinux.bin menu.c32 libcom32.c32 libutil.c32 reboot.c32 poweroff.c32; do
  copied=0
  for d in "${SYSLINUX_DIRS[@]}"; do
    if [ -f "$d/$f" ]; then
      cp "$d/$f" "$ISODIR/isolinux/" 2>/dev/null && copied=1 && break
    fi
  done
  if [ "$copied" -eq 0 ]; then
    echo "AVISO: não foi possível copiar $f para isolinux/ (procurado em ${SYSLINUX_DIRS[*]})"
  fi
done

# Create a simple splash for ISOLINUX (reuse GRUB background if exists)
if [ -f "$ISODIR/boot/grub/themes/azure/background.png" ]; then
  convert "$ISODIR/boot/grub/themes/azure/background.png" -resize 640x480! "$ISODIR/isolinux/splash.png" 2>/dev/null || \
    cp "$ISODIR/boot/grub/themes/azure/background.png" "$ISODIR/isolinux/splash.png" 2>/dev/null || true
fi

# UEFI boot support: copy GRUB EFI binaries
mkdir -p "$ISODIR/EFI/boot"
if [ "$DEB_ARCH" = "amd64" ]; then
  grub-mkimage -O x86_64-efi -o "$ISODIR/EFI/boot/bootx64.efi" \
    -p "/boot/grub" part_gpt part_msdos fat iso9660 normal chain linux search search_label search_fs_uuid configfile gfxterm gfxmenu png
else
  grub-mkimage -O i386-efi -o "$ISODIR/EFI/boot/bootia32.efi" \
    -p "/boot/grub" part_gpt part_msdos fat iso9660 normal chain linux search search_label search_fs_uuid configfile gfxterm gfxmenu png
fi
cp "$ISODIR/boot/grub/grub.cfg" "$ISODIR/EFI/boot/grub.cfg" 2>/dev/null || true

# Find the isohdpfx.bin for hybrid MBR (may be under ISOLINUX or syslinux/bios)
ISOHDPFX=""
for cand in /usr/lib/ISOLINUX/isohdpfx.bin /usr/lib/syslinux/bios/isohdpfx.bin /usr/lib/syslinux/isohdpfx.bin; do
  if [ -f "$cand" ]; then ISOHDPFX="$cand"; break; fi
done
if [ -z "$ISOHDPFX" ]; then
  warn "isohdpfx.bin não encontrado; o ISO não será híbrido para USB."
fi

# Determine if ISOLINUX is available for BIOS Legacy boot
USE_ISOLINUX=0
if [ -f "$ISODIR/isolinux/isolinux.bin" ]; then
  USE_ISOLINUX=1
else
  warn "isolinux.bin não encontrado; o ISO terá apenas boot UEFI (BIOS Legacy requer Syslinux)."
fi

log "Gerando o ISO (UEFI + BIOS Legacy via ISOLINUX se disponível)"
# Use xorriso directly for full control over hybrid MBR + EFI
XORRISO_ARGS=(
  -o "$OUTPUT"
  -iso-level 3
  -full-iso9660-filenames
  -volid "AZUREOS_${ISO_SUFFIX^^}"
  -eltorito-alt-boot
  -e EFI/boot/boot${DEB_ARCH}.efi
  -no-emul-boot -isohybrid-gpt-basdat
)
if [ "$USE_ISOLINUX" -eq 1 ]; then
  XORRISO_ARGS+=(
    -eltorito-boot isolinux/isolinux.bin
    -eltorito-catalog isolinux/boot.cat
    -no-emul-boot -boot-load-size 4 -boot-info-table
  )
fi
if [ -n "$ISOHDPFX" ]; then
  XORRISO_ARGS+=(-isohybrid-mbr "$ISOHDPFX")
fi
xorriso -as mkisofs "${XORRISO_ARGS[@]}" "$ISODIR"

# Make ISO hybrid-bootable on USB (isohybrid)
if [ -n "$ISOHDPFX" ]; then
  isohybrid --uefi "$OUTPUT" 2>/dev/null || isohybrid "$OUTPUT" 2>/dev/null || true
fi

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
