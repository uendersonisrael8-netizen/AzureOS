#!/bin/bash
# AzureOS installer for an existing Debian/antiX 12 (Bookworm) system.
#
# The ISO build uses build-iso.sh instead. This script adds the 32-bit Wine
# architecture, installs the AzureOS package set, applies the visual layer,
# builds Picom 12.5 and configures double-click Windows executables.
#
# Usage: sudo bash install.sh [--skip-picom]
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SKIP_PICOM=0
for argument in "$@"; do
  case "$argument" in
    --skip-picom) SKIP_PICOM=1 ;;
    -h|--help)
      echo "Uso: sudo bash install.sh [--skip-picom]"
      exit 0
      ;;
    *) echo "install.sh: opção desconhecida: $argument" >&2; exit 2 ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  echo "install.sh: execute como root: sudo bash install.sh" >&2
  exit 1
fi
if [ ! -f /etc/debian_version ] || ! command -v apt-get >/dev/null 2>&1; then
  echo "install.sh: o AzureOS precisa de uma base Debian (Bookworm) ou antiX." >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C
log() { printf '\n== %s ==\n' "$*"; }
note() { printf '  %s\n' "$*"; }
warn() { printf '  AVISO: %s\n' "$*" >&2; }

VERSION_ID=$(sed -n 's/^VERSION_ID="\{0,1\}\([0-9]*\).*/\1/p' /etc/os-release 2>/dev/null | head -n 1 || true)
if [ -n "${VERSION_ID:-}" ] && [ "$VERSION_ID" != "12" ]; then
  warn "a distribuição não é Debian 12 (Bookworm); o suporte é experimental."
fi

log "Habilitando o Wine de 32 bits (somente i386 para wine32)"
if ! dpkg --print-foreign-architectures | grep -qx i386; then
  dpkg --add-architecture i386
  note "arquitetura i386 adicionada para wine32:i386"
else
  note "arquitetura i386 já estava habilitada"
fi

log "Verificando os componentes do repositório Debian"
CHANGED=0
if [ -f /etc/apt/sources.list ]; then
  if grep -qE '^[[:space:]]*deb(-src)?[[:space:]]+[^ ]*debian\.org' /etc/apt/sources.list; then
    if ! grep -q 'non-free-firmware' /etc/apt/sources.list; then
      cp -a /etc/apt/sources.list /etc/apt/sources.list.azureos.bak
      sed -i -E '/^[[:space:]]*deb(-src)?[[:space:]]+[^ ]*debian\.org/ { /non-free-firmware/! s/$/ contrib non-free non-free-firmware/ }' \
        /etc/apt/sources.list
      CHANGED=1
    fi
  fi
fi
for source in /etc/apt/sources.list.d/*.sources; do
  [ -f "$source" ] || continue
  if grep -qE '^URIs:.*debian\.org' "$source"; then
    if grep -qE '^Components:' "$source" && ! grep -q 'non-free-firmware' "$source"; then
      cp -a "$source" "$source.azureos.bak"
      sed -i -E '/^Components:/ { /non-free-firmware/! s/$/ contrib non-free non-free-firmware/ }' "$source"
      CHANGED=1
    fi
  fi
done
if [ "$CHANGED" -eq 1 ]; then
  note "componentes contrib, non-free e non-free-firmware adicionados (backup .azureos.bak)"
else
  note "nenhuma alteração necessária nos repositórios"
fi

printf 'lightdm shared/default-x-display-manager select lightdm\n' | debconf-set-selections 2>/dev/null || true

log "Atualizando os índices do APT"
apt-get update -o Acquire::Retries=3

log "Instalando os pacotes do AzureOS"
BASE_PACKAGES=()
while IFS= read -r line; do
  line=${line%%#*}
  line=$(printf '%s' "$line" | tr -d '[:space:]')
  [ -n "$line" ] && BASE_PACKAGES+=("$line")
done < "$ROOT/config/packages-base.list"

# Architecture-specific substitutions (i386 vs amd64).
ARCH_PACKAGES=()
for pkg in "${BASE_PACKAGES[@]}"; do
  case "$(dpkg --print-architecture)" in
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

AVAILABLE=()
MISSING=()
for package in "${ARCH_PACKAGES[@]}"; do
  if apt-cache show "$package" >/dev/null 2>&1; then
    AVAILABLE+=("$package")
  else
    MISSING+=("$package")
  fi
done
if [ "${#MISSING[@]}" -gt 0 ]; then
  warn "pacotes indisponíveis neste repositório: ${MISSING[*]}"
  warn "habilite contrib, non-free e non-free-firmware para instalá-los depois."
fi
if [ "${#AVAILABLE[@]}" -eq 0 ]; then
  echo "install.sh: nenhum pacote do AzureOS está disponível." >&2
  exit 1
fi
apt-get install -y --no-install-recommends "${AVAILABLE[@]}"

log "Aplicando a camada AzureOS"
AZUREOS_BUILD=install bash "$ROOT/scripts/azure-setup.sh" --system --from-repo "$ROOT"

if [ "$SKIP_PICOM" -eq 0 ]; then
  log "Instalando o Picom 12.5 (animações de janelas)"
  if bash "$ROOT/scripts/azure-build-picom.sh"; then
    note "Picom 12.5 instalado em /usr/local/bin/picom"
  else
    warn "não foi possível compilar o Picom 12.5; o Picom do Debian será usado sem animações."
  fi
fi

log "Ativando a compatibilidade com programas do Windows"
update-binfmts --enable wine >/dev/null 2>&1 || true
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl enable systemd-binfmt.service >/dev/null 2>&1 || true
systemctl restart systemd-binfmt.service >/dev/null 2>&1 || true
systemctl --global enable azure-wine.service >/dev/null 2>&1 || true
note "arquivos .exe e .msi abrem com Wine por duplo clique"

if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && id "$SUDO_USER" >/dev/null 2>&1; then
  for group in audio video netdev plugdev lpadmin scanner bluetooth cdrom floppy input users; do
    if getent group "$group" >/dev/null 2>&1; then
      usermod -aG "$group" "$SUDO_USER" >/dev/null 2>&1 || true
    fi
  done
  note "usuário $SUDO_USER adicionado aos grupos de áudio, vídeo e dispositivos"
fi

if command -v update-initramfs >/dev/null 2>&1; then
  update-initramfs -u -k all >/dev/null 2>&1 || warn "update-initramfs falhou."
fi
if command -v update-grub >/dev/null 2>&1; then
  update-grub >/dev/null 2>&1 || warn "update-grub falhou."
fi

cat <<'EOF'

AzureOS instalado com sucesso.

Reinicie o computador para entrar na sessão Azure Glass. Na primeira vez,
o Wine prepara automaticamente o ambiente do usuário; depois disso, basta
dar duplo clique em qualquer arquivo .exe ou .msi.

Dicas:
  • Super (tecla Windows) abre o menu de aplicativos.
  • O botão Turbo RAM na barra superior libera memória.
  • O Azure Control Center ajusta tema, som, animações e drivers.
  • O Azure Updater mantém o sistema e o tema atualizados.
EOF
