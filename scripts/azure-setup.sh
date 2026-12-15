#!/bin/sh
# AzureOS system setup — installs the visual layer, applications and configs.
#
# Used by:
#   * build-iso.sh inside the chroot (AZUREOS_BUILD=iso)
#   * install.sh on an existing Debian system
#   * azure-update-apply for one-click updates (--update)
#
# Everything is idempotent: running it again refreshes the AzureOS layer
# without touching personal files or installed software versions.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO=$(dirname -- "$SCRIPT_DIR")
UPDATE=0
NO_SERVICES=0
LIVE=0

usage() {
  cat <<'EOF'
Uso: azure-setup.sh [opções]

  --system          instala no sistema atual (padrão; requer root)
  --live            configura a mídia ao vivo (autologin do usuário azure)
  --update          modo atualização (preserva a tela de login configurada)
  --from-repo DIR   usa DIR como raiz do repositório do AzureOS
  --skip-packages   compatibilidade: o setup não instala pacotes APT
  --no-services     não habilita serviços systemd
  -h, --help        mostra esta ajuda
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --system) ;;
    --live) LIVE=1 ;;
    --update) UPDATE=1 ;;
    --skip-packages) ;; # packages are installed by install.sh / build-iso.sh
    --no-services) NO_SERVICES=1 ;;
    --from-repo)
      shift
      [ $# -gt 0 ] || { echo "azure-setup: --from-repo exige um diretório" >&2; exit 2; }
      REPO=$1
      ;;
    -h|--help) usage; exit 0 ;;
    *) echo "azure-setup: opção desconhecida: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if [ "$(id -u)" -ne 0 ]; then
  echo "azure-setup: execute como root (sudo)." >&2
  exit 1
fi

if [ ! -d "$REPO" ]; then
  echo "azure-setup: repositório não encontrado: $REPO" >&2
  exit 1
fi
REPO=$(CDPATH= cd -- "$REPO" && pwd)

for required in assets config python scripts; do
  if [ ! -d "$REPO/$required" ]; then
    echo "azure-setup: diretório ausente no repositório: $required" >&2
    exit 1
  fi
done

log() { printf '  %s\n' "$*"; }
section() { printf '\n== %s ==\n' "$*"; }

SKEL=/etc/azureos/skel

section "Temas, ícones e papéis de parede"
install -d /usr/share/themes /usr/share/icons /usr/share/backgrounds/azureos
install -d /usr/share/plank/themes
for theme_dir in "$REPO"/config/themes/*; do
  [ -d "$theme_dir" ] || continue
  name=$(basename "$theme_dir")
  rm -rf "/usr/share/themes/$name"
  cp -a "$theme_dir" "/usr/share/themes/$name"
done
# GTK2 applications (galculator, gpicview) still need a gtkrc in every variant.
for variant in Azure-Midnight Azure-Daylight; do
  if [ -d "/usr/share/themes/$variant" ] && [ ! -d "/usr/share/themes/$variant/gtk-2.0" ]; then
    cp -a /usr/share/themes/Azure/gtk-2.0 "/usr/share/themes/$variant/"
  fi
done
log "temas: Azure, Azure-Midnight, Azure-Daylight"

rm -rf /usr/share/icons/Azure
cp -a "$REPO/config/icons/Azure" /usr/share/icons/Azure
log "ícones: Azure"

rm -rf /usr/share/plank/themes/Azure
cp -a "$REPO/config/plank/Azure" /usr/share/plank/themes/Azure
log "tema do Plank: Azure"

for wallpaper in "$REPO"/assets/wallpaper*.png; do
  [ -f "$wallpaper" ] || continue
  install -m 0644 "$wallpaper" /usr/share/backgrounds/azureos/
done
if [ -f "$REPO/assets/logo.png" ]; then
  install -m 0644 "$REPO/assets/logo.png" /usr/share/backgrounds/azureos/logo.png
fi
log "papéis de parede: azure, midnight, daylight"

section "Sons Azure"
install -d /usr/share/sounds/Azure/stereo
for sound in "$REPO"/config/sounds/*.wav; do
  [ -f "$sound" ] || continue
  install -m 0644 "$sound" /usr/share/sounds/Azure/stereo/
done
install -m 0644 "$REPO/config/sounds/index.theme" /usr/share/sounds/Azure/index.theme
SOUND_DIR=/usr/share/sounds/Azure/stereo
link_sound() {
  [ -f "$SOUND_DIR/$2" ] || return 0
  ln -sf "$2" "$SOUND_DIR/$1"
}
link_sound bell.wav notify.wav
link_sound message-new-instant.wav notify.wav
link_sound dialog-information.wav notify.wav
link_sound dialog-warning.wav error.wav
link_sound dialog-error.wav error.wav
link_sound desktop-login.wav login.wav
link_sound service-login.wav login.wav
link_sound desktop-logout.wav window-close.wav
link_sound service-logout.wav window-close.wav
link_sound button-pressed.wav click.wav
link_sound button-toggle-on.wav click.wav
link_sound button-toggle-off.wav click.wav
link_sound complete.wav startup.wav
link_sound message-new-email.wav notify.wav
log "eventos mapeados para o tema de som"

section "Biblioteca Python e aplicativos"
install -d /usr/local/lib/azureos
install -m 0644 "$REPO/python/azureos_core.py" /usr/local/lib/azureos/azureos_core.py
install -m 0644 "$REPO/python/azureos_ui.py" /usr/local/lib/azureos/azureos_ui.py
for app in "$REPO"/python/azure-*; do
  [ -f "$app" ] || continue
  install -m 0755 "$app" "/usr/local/bin/$(basename "$app")"
done
for tool in "$REPO"/scripts/*; do
  [ -f "$tool" ] || continue
  name=$(basename "$tool")
  [ "$name" = "azure-setup.sh" ] && continue
  install -m 0755 "$tool" "/usr/local/bin/$name"
done
log "apps GTK/Tk, helpers e ferramentas instalados em /usr/local/bin"

section "CSS dos aplicativos e versão"
install -d /usr/share/azureos /etc/azureos
install -m 0644 "$REPO/config/azureos/azureos-theme.css" /usr/share/azureos/azureos-theme.css
install -m 0644 "$REPO/config/azureos/azureos.css" /usr/share/azureos/azureos.css
install -m 0644 "$REPO/config/packages-build.list" /usr/share/azureos/packages-build.list
install -m 0644 "$REPO/version.json" /etc/azureos/version.json

section "Integração com a área de trabalho"
install -m 0644 "$REPO"/config/applications/*.desktop /usr/share/applications/
install -d /usr/share/xsessions
install -m 0644 "$REPO/config/xsessions/azure.desktop" /usr/share/xsessions/azure.desktop
install -m 0644 "$REPO/config/mimeapps.list" /etc/xdg/mimeapps.list

install -d /etc/xdg/openbox
install -m 0644 "$REPO/config/openbox/rc.xml" /etc/xdg/openbox/rc.xml
install -m 0644 "$REPO/config/openbox/menu.xml" /etc/xdg/openbox/menu.xml
install -m 0755 "$REPO/config/openbox/autostart" /etc/xdg/openbox/autostart

install -d /etc/xdg/tint2
install -m 0644 "$REPO/config/tint2/tint2rc" /etc/xdg/tint2/tint2rc

install -d /etc/xdg/xsettingsd
install -m 0644 "$REPO/config/xsettingsd/xsettingsd.conf" /etc/xdg/xsettingsd/xsettingsd.conf

install -d /etc/xdg/rofi
install -m 0644 "$REPO/config/rofi/config.rasi" /etc/xdg/rofi/config.rasi
install -m 0644 "$REPO/config/rofi/azure.rasi" /etc/xdg/rofi/azure.rasi

install -d /etc/xdg/dunst
install -m 0644 "$REPO/config/dunst/dunstrc" /etc/xdg/dunst/dunstrc

install -d /etc/lightdm
install -m 0644 "$REPO/config/lightdm/lightdm-gtk-greeter.conf" /etc/lightdm/lightdm-gtk-greeter.conf
if [ "$UPDATE" -eq 0 ]; then
  if [ "$LIVE" -eq 1 ]; then
    # Live media: log in automatically as the user created by live-config.
    install -m 0644 "$REPO/config/lightdm/lightdm.conf" /etc/lightdm/lightdm.conf
  elif [ ! -f /etc/lightdm/lightdm.conf ]; then
    # Installed system without a previous display-manager config: greet the
    # real user instead of inheriting the live autologin.
    install -m 0644 "$REPO/config/lightdm/lightdm.conf" /etc/lightdm/lightdm.conf
    sed -i -e 's/^autologin-user=.*/autologin-user=/' \
           -e 's/^autologin-session=.*/autologin-session=/' \
           /etc/lightdm/lightdm.conf
  fi
fi

section "Dconf e preferências padrão"
install -d /etc/dconf/profile /etc/dconf/db/local.d
install -m 0644 "$REPO/config/dconf/profile/user" /etc/dconf/profile/user
install -m 0644 "$REPO/config/dconf/db/local.d/00-azureos" /etc/dconf/db/local.d/00-azureos
if command -v dconf >/dev/null 2>&1; then
  dconf update >/dev/null 2>&1 || log "aviso: dconf update falhou (não é fatal)"
fi

section "Picom, polkit e limites de memória"
install -d /etc/azureos
install -m 0644 "$REPO/config/picom/picom.conf" /etc/azureos/picom.conf
install -m 0644 "$REPO/config/picom/picom-lite.conf" /etc/azureos/picom-lite.conf
install -m 0644 "$REPO/config/picom/picom-safe.conf" /etc/azureos/picom-safe.conf
install -d /usr/share/polkit-1/actions
install -m 0644 "$REPO"/config/polkit/*.policy /usr/share/polkit-1/actions/
install -m 0644 "$REPO/config/system/zramswap" /etc/default/zramswap
install -m 0644 "$REPO/config/system/earlyoom" /etc/default/earlyoom
install -d /etc/sysctl.d
install -m 0644 "$REPO/config/sysctl/99-azureos.conf" /etc/sysctl.d/99-azureos.conf

section "Plymouth e GRUB"
install -d /usr/share/plymouth/themes/azure
install -m 0644 "$REPO/config/plymouth/azure/azure.plymouth" /usr/share/plymouth/themes/azure/azure.plymouth
install -m 0644 "$REPO/config/plymouth/azure/azure.script" /usr/share/plymouth/themes/azure/azure.script
install -m 0644 "$REPO/config/plymouth/azure/dot.png" /usr/share/plymouth/themes/azure/dot.png
if [ -f "$REPO/assets/logo-256.png" ]; then
  install -m 0644 "$REPO/assets/logo-256.png" /usr/share/plymouth/themes/azure/logo.png
elif [ -f "$REPO/assets/logo.png" ]; then
  install -m 0644 "$REPO/assets/logo.png" /usr/share/plymouth/themes/azure/logo.png
fi
install -d /etc/plymouth
cat > /etc/plymouth/plymouthd.conf <<'EOF'
[Daemon]
Theme=azure
ShowDelay=0
DeviceTimeout=8
EOF

install -d /etc/default/grub.d
install -m 0644 "$REPO/config/grub/azure.cfg" /etc/default/grub.d/90-azure.cfg
install -d /boot/grub/themes/azure
install -m 0644 "$REPO/config/grub/theme/theme.txt" /boot/grub/themes/azure/theme.txt
if [ -f "$REPO/assets/wallpaper.png" ]; then
  install -m 0644 "$REPO/assets/wallpaper.png" /boot/grub/themes/azure/background.png
fi

section "Serviços systemd"
install -d /etc/systemd/system
install -m 0644 "$REPO"/config/systemd/*.service /etc/systemd/system/
install -m 0644 "$REPO"/config/systemd/*.timer /etc/systemd/system/
install -d /usr/lib/systemd/user
install -m 0644 "$REPO"/config/systemd/user/*.service /usr/lib/systemd/user/ 2>/dev/null || true
if [ "$NO_SERVICES" -eq 0 ]; then
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl set-default graphical.target >/dev/null 2>&1 || true
  # Essential services only (disable heavy ones by default for 1 GB RAM)
  for unit in azure-turbo-auto.timer zramswap earlyoom lightdm systemd-binfmt; do
    systemctl enable "$unit" >/dev/null 2>&1 || true
  done
  # NetworkManager started on-demand via dbus; disable auto-start to save ~30 MB RAM
  systemctl disable NetworkManager >/dev/null 2>&1 || true
  # Disable bluetooth, cups, avahi, plymouth by default
  systemctl disable bluetooth >/dev/null 2>&1 || true
  systemctl disable cups >/dev/null 2>&1 || true
  systemctl disable avahi-daemon >/dev/null 2>&1 || true
  systemctl disable plymouth-start >/dev/null 2>&1 || true
  # Mask plymouth to prevent it from being pulled in
  systemctl mask plymouth-start plymouth-read-write plymouth-quit >/dev/null 2>&1 || true
  if command -v systemctl >/dev/null 2>&1; then
    systemctl --global enable azure-wine.service >/dev/null 2>&1 || true
  fi
  log "serviços habilitados: azure-turbo-auto.timer, zramswap, earlyoom, lightdm"
  log "serviços desabilitados por padrão: NetworkManager, bluetooth, cups, avahi-daemon, plymouth"
fi

section "Configuração inicial de novos usuários"
install -d "$SKEL/.config/openbox" "$SKEL/.config/tint2" "$SKEL/.config/xsettingsd"
install -d "$SKEL/.config/rofi" "$SKEL/.config/azureos" "$SKEL/.config/plank"
install -m 0644 "$REPO/config/openbox/rc.xml" "$SKEL/.config/openbox/rc.xml"
install -m 0644 "$REPO/config/openbox/menu.xml" "$SKEL/.config/openbox/menu.xml"
install -m 0644 "$REPO/config/openbox/autostart" "$SKEL/.config/openbox/autostart"
install -m 0644 "$REPO/config/tint2/tint2rc" "$SKEL/.config/tint2/tint2rc"
install -m 0644 "$REPO/config/xsettingsd/xsettingsd.conf" "$SKEL/.config/xsettingsd/xsettingsd.conf"
install -m 0644 "$REPO/config/rofi/config.rasi" "$SKEL/.config/rofi/config.rasi"
install -m 0644 "$REPO/config/rofi/azure.rasi" "$SKEL/.config/rofi/azure.rasi"
rm -rf "$SKEL/.config/plank/dock1"
mkdir -p "$SKEL/.config/plank/dock1"
if [ -f "$REPO/config/skel/.config/plank/dock1/settings" ]; then
  install -m 0644 "$REPO/config/skel/.config/plank/dock1/settings" "$SKEL/.config/plank/dock1/settings"
fi
if [ -d "$REPO/config/skel/.config/plank/dock1/launchers" ]; then
  cp -a "$REPO/config/skel/.config/plank/dock1/launchers" "$SKEL/.config/plank/dock1/"
fi
if [ ! -f "$SKEL/.config/azureos/settings.json" ]; then
  cat > "$SKEL/.config/azureos/settings.json" <<'EOF'
{
  "theme": "Azure",
  "wallpaper": "azure",
  "sounds": true,
  "animations": true,
  "turbo_auto": false,
  "welcome_shown": false,
  "installer_seen": false,
  "check_updates_on_start": true
}
EOF
fi
install -d /etc/skel
cp -a "$SKEL/." /etc/skel/
log "esqueleto de configuração instalado em /etc/skel e /etc/azureos/skel"

section "Caches e integração"
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t /usr/share/icons/Azure >/dev/null 2>&1 || true
  gtk-update-icon-cache -f -t /usr/share/icons/Papirus >/dev/null 2>&1 || true
  gtk-update-icon-cache -f -t /usr/share/icons/Papirus-Dark >/dev/null 2>&1 || true
  gtk-update-icon-cache -f -t /usr/share/icons/Papirus-Light >/dev/null 2>&1 || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
fi
if command -v update-mime-database >/dev/null 2>&1; then
  update-mime-database /usr/share/mime >/dev/null 2>&1 || true
fi

section "Cópia do repositório para /opt/azureos"
if command -v rsync >/dev/null 2>&1; then
  install -d /opt/azureos
  rsync -a --delete --exclude=.git --exclude=build --exclude=iso "$REPO"/ /opt/azureos/ >/dev/null 2>&1 || true
fi

if [ "${AZUREOS_BUILD:-}" != "iso" ]; then
  section "Inicialização"
  if command -v update-initramfs >/dev/null 2>&1; then
    update-initramfs -u -k all >/dev/null 2>&1 && log "initramfs atualizado" || log "aviso: update-initramfs falhou"
  fi
  if command -v update-grub >/dev/null 2>&1; then
    update-grub >/dev/null 2>&1 && log "GRUB atualizado" || log "aviso: update-grub falhou"
  fi
  if command -v sysctl >/dev/null 2>&1; then
    sysctl --system >/dev/null 2>&1 || true
  fi
fi

printf '\nAzureOS configurado. Bom proveito!\n'
