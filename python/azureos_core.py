#!/usr/bin/env python3
"""Shared AzureOS helpers for the Python desktop applications.

The module deliberately has no GTK/Tk imports: every front-end (GTK3, Tkinter
or a plain shell script) can use it, and it stays importable in rescue tools.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path

APP_NAME = "AzureOS"
VERSION_FILE = Path("/etc/azureos/version.json")
SETTINGS_DIR = Path.home() / ".config" / "azureos"
SETTINGS_FILE = SETTINGS_DIR / "settings.json"
CACHE_DIR = Path.home() / ".cache" / "azureos"
PICOM_CONFIG = Path("/etc/azureos/picom.conf")
PICOM_LITE_CONFIG = Path("/etc/azureos/picom-lite.conf")
PICOM_SAFE_CONFIG = Path("/etc/azureos/picom-safe.conf")

# Limites de RAM (MB) para o perfil automático do compositor:
# >= FULL_RAM_MB  -> vidro completo (blur + sombras + animações)
# >= LITE_RAM_MB  -> perfil "lite" (sem blur, o efeito mais caro em GPUs antigas)
# abaixo         -> perfil seguro (sem efeitos)
FULL_RAM_MB = 1536
LITE_RAM_MB = 512
XSETTINGSD_CONFIG = Path.home() / ".config" / "xsettingsd" / "xsettingsd.conf"
OPENBOX_RC = Path.home() / ".config" / "openbox" / "rc.xml"
SOUND_DIR = Path("/usr/share/sounds/Azure/stereo")
WALLPAPER_DIR = Path("/usr/share/backgrounds/azureos")
REPO = "uendersonisrael8-netizen/AzureOS"
BRANCH = "main"
REMOTE_VERSION_URL = f"https://raw.githubusercontent.com/{REPO}/{BRANCH}/version.json"

THEMES = {
    "Azure": {
        "label": "Azure Glass",
        "short": "Azul profundo",
        "gtk": "Azure",
        "openbox": "Azure",
        "wallpaper": "wallpaper.png",
        "swatch": "#2fb9e8",
        "description": "Vidro azul profundo com reflexos de cristal.",
    },
    "Azure-Midnight": {
        "label": "Midnight Sapphire",
        "short": "Noite",
        "gtk": "Azure-Midnight",
        "openbox": "Azure-Midnight",
        "wallpaper": "wallpaper-midnight.png",
        "swatch": "#0b6da8",
        "description": "Azul safira escuro, ideal para ambientes com pouca luz.",
    },
    "Azure-Daylight": {
        "label": "Daylight Aqua",
        "short": "Dia",
        "gtk": "Azure-Daylight",
        "openbox": "Azure-Daylight",
        "wallpaper": "wallpaper-daylight.png",
        "swatch": "#9fe9fb",
        "description": "Água-viva clara e luminosa para salas iluminadas.",
    },
}

DEFAULT_SETTINGS = {
    "theme": "Azure",
    "wallpaper": "azure",
    "sounds": True,
    "animations": True,
    "turbo_auto": False,
    "welcome_shown": False,
    "installer_seen": False,
    "check_updates_on_start": True,
}


# ---------------------------------------------------------------------------
# Processes
# ---------------------------------------------------------------------------

def run(cmd, *, input_text: str | None = None, timeout: int | None = None,
        env: dict | None = None, check: bool = False) -> subprocess.CompletedProcess:
    """Run a command without a shell, capturing text output."""
    merged_env = os.environ.copy()
    if env:
        merged_env.update({k: str(v) for k, v in env.items()})
    try:
        result = subprocess.run(
            [str(part) for part in cmd],
            input=input_text,
            text=True,
            encoding="utf-8",
            errors="replace",
            capture_output=True,
            timeout=timeout,
            env=merged_env,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return subprocess.CompletedProcess(cmd, 127, "", str(exc))
    if check and result.returncode != 0:
        raise RuntimeError(f"command failed ({result.returncode}): {' '.join(map(str, cmd))}\n{result.stderr}")
    return result


def spawn(cmd, *, env: dict | None = None, log_path: Path | None = None) -> subprocess.Popen | None:
    merged_env = os.environ.copy()
    if env:
        merged_env.update({k: str(v) for k, v in env.items()})
    out = subprocess.DEVNULL
    if log_path:
        out = open(log_path, "ab")
    try:
        return subprocess.Popen(
            [str(part) for part in cmd],
            stdout=out,
            stderr=subprocess.STDOUT,
            start_new_session=True,
            env=merged_env,
        )
    except OSError:
        return None


def run_privileged(cmd, *, timeout: int | None = None, input_text: str | None = None):
    """Run as root via pkexec when needed (never uses a shell)."""
    if os.geteuid() == 0:
        return run(cmd, timeout=timeout, input_text=input_text)
    return run(["pkexec", *[str(part) for part in cmd]], timeout=timeout, input_text=input_text)


def have(command: str) -> bool:
    return shutil.which(command) is not None


def is_root() -> bool:
    return os.geteuid() == 0


# ---------------------------------------------------------------------------
# Files, settings and versions
# ---------------------------------------------------------------------------

def read_json(path: Path, default=None):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return default


def write_json(path: Path, value) -> None:
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def get_settings() -> dict:
    data = read_json(SETTINGS_FILE, {})
    if not isinstance(data, dict):
        data = {}
    merged = dict(DEFAULT_SETTINGS)
    merged.update(data)
    return merged


def save_settings(settings: dict) -> None:
    current = get_settings()
    current.update(settings)
    write_json(SETTINGS_FILE, current)


def local_version() -> dict:
    data = read_json(VERSION_FILE, {})
    if not isinstance(data, dict) or not data.get("version"):
        data = {
            "version": "1.0.0",
            "codename": "Azure Wave",
            "repo": REPO,
            "branch": BRANCH,
            "changelog": [],
        }
    data.setdefault("repo", REPO)
    data.setdefault("branch", BRANCH)
    return data


def version_tuple(value: str) -> tuple:
    parts = []
    for chunk in re.split(r"[.+\-]", str(value).strip()):
        try:
            parts.append(int(chunk))
        except ValueError:
            parts.append(chunk)
    return tuple(parts)


def is_newer(remote: str, local: str) -> bool:
    try:
        return version_tuple(remote) > version_tuple(local)
    except TypeError:
        return str(remote) != str(local)


def fetch_json(url: str, timeout: int = 15):
    request = urllib.request.Request(url, headers={"User-Agent": f"AzureOS/{local_version().get('version', '1.0')}"})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return json.loads(response.read().decode("utf-8", "replace"))


def remote_version() -> dict:
    data = fetch_json(f"{REMOTE_VERSION_URL}?t={int(time.time())}")
    if not isinstance(data, dict) or "version" not in data:
        raise ValueError("version.json remoto inválido")
    return data


# ---------------------------------------------------------------------------
# System information
# ---------------------------------------------------------------------------

def _meminfo() -> dict[str, int]:
    values = {}
    try:
        for line in Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            key, _, rest = line.partition(":")
            parts = rest.split()
            if parts:
                values[key] = int(parts[0])  # kB
    except OSError:
        pass
    return values


@dataclass
class Memory:
    total_mb: float
    available_mb: float
    used_mb: float
    percent: float
    swap_total_mb: float
    swap_used_mb: float
    swap_percent: float


def memory() -> Memory:
    info = _meminfo()
    total = info.get("MemTotal", 1) / 1024
    available = info.get("MemAvailable", info.get("MemFree", 1)) / 1024
    used = max(0.0, total - available)
    swap_total = info.get("SwapTotal", 0) / 1024
    swap_free = info.get("SwapFree", 0) / 1024
    swap_used = max(0.0, swap_total - swap_free)
    return Memory(
        total_mb=total,
        available_mb=available,
        used_mb=used,
        percent=(used / total * 100.0) if total else 0.0,
        swap_total_mb=swap_total,
        swap_used_mb=swap_used,
        swap_percent=(swap_used / swap_total * 100.0) if swap_total else 0.0,
    )


def cpu_percent(sample: float = 0.12) -> float:
    def snapshot():
        try:
            fields = Path("/proc/stat").read_text(encoding="utf-8").splitlines()[0].split()[1:]
            numbers = [int(x) for x in fields]
            idle = numbers[3] + (numbers[4] if len(numbers) > 4 else 0)
            total = sum(numbers)
            return idle, total
        except (OSError, ValueError, IndexError):
            return 0, 0

    idle1, total1 = snapshot()
    if total1 == 0:
        return 0.0
    time.sleep(sample)
    idle2, total2 = snapshot()
    total_delta = total2 - total1
    idle_delta = idle2 - idle1
    if total_delta <= 0:
        return 0.0
    return max(0.0, min(100.0, (1.0 - idle_delta / total_delta) * 100.0))


def disk_usage(path: str = "/") -> tuple[float, float, float]:
    try:
        stats = os.statvfs(path)
        total = stats.f_blocks * stats.f_frsize
        free = stats.f_bavail * stats.f_frsize
        used = max(0, total - free)
        pct = (used / total * 100.0) if total else 0.0
        return used / 1e9, total / 1e9, pct
    except OSError:
        return 0.0, 0.0, 0.0


def uptime_text() -> str:
    try:
        seconds = float(Path("/proc/uptime").read_text().split()[0])
    except (OSError, ValueError, IndexError):
        return "—"
    days, rest = divmod(int(seconds), 86400)
    hours, rest = divmod(rest, 3600)
    minutes = rest // 60
    if days:
        return f"{days}d {hours}h"
    if hours:
        return f"{hours}h {minutes}min"
    return f"{minutes}min"


def cpu_model() -> str:
    try:
        for line in Path("/proc/cpuinfo").read_text(encoding="utf-8", errors="replace").splitlines():
            if line.lower().startswith("model name"):
                return line.split(":", 1)[1].strip()
    except OSError:
        pass
    return "Processador desconhecido"


def kernel() -> str:
    return run(["uname", "-r"]).stdout.strip() or "—"


def human_bytes(num: float) -> str:
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if abs(num) < 1024.0:
            return f"{num:.1f} {unit}" if unit != "B" else f"{int(num)} B"
        num /= 1024.0
    return f"{num:.1f} PB"


# ---------------------------------------------------------------------------
# Sounds and notifications
# ---------------------------------------------------------------------------

def play_sound(name: str = "click.wav") -> None:
    path = SOUND_DIR / name
    if not get_settings().get("sounds", True):
        return
    if not path.exists():
        return
    if have("paplay"):
        spawn(["paplay", str(path)])
    elif have("aplay"):
        spawn(["aplay", "-q", str(path)])


def notify(title: str, body: str = "", icon: str = "azure-control-center") -> None:
    if have("notify-send"):
        run(["notify-send", "-a", "AzureOS", "-i", icon, title, body])


# ---------------------------------------------------------------------------
# Theme, wallpaper, animation and sound application
# ---------------------------------------------------------------------------

def _replace_key(text: str, key: str, value: str) -> str:
    line = f'{key} "{value}"'
    pattern = re.compile(rf"^{re.escape(key)}\s+.*$", re.MULTILINE)
    if pattern.search(text):
        return pattern.sub(line, text)
    return text.rstrip() + "\n" + line + "\n"


def reload_xsettings() -> None:
    spawn(["pkill", "-x", "xsettingsd"])
    time.sleep(0.12)
    config = XSETTINGSD_CONFIG if XSETTINGSD_CONFIG.exists() else Path("/etc/xdg/xsettingsd/xsettingsd.conf")
    args = ["xsettingsd"]
    if config.exists():
        args += ["-c", str(config)]
    spawn(args)


def apply_theme(theme_name: str) -> list[str]:
    theme = THEMES.get(theme_name)
    if not theme:
        return [f"Tema desconhecido: {theme_name}"]

    messages: list[str] = []
    settings = get_settings()
    settings["theme"] = theme_name

    # xsettingsd: GTK theme + font + cursor are all published over XSETTINGS.
    text = ""
    for source in (XSETTINGSD_CONFIG, Path("/etc/xdg/xsettingsd/xsettingsd.conf")):
        try:
            text = source.read_text(encoding="utf-8")
            break
        except OSError:
            continue
    if not text:
        text = (
            'Net/ThemeName "Azure"\nNet/IconThemeName "Azure"\nNet/CursorThemeName "Adwaita"\n'
            'Net/CursorThemeSize 24\nGtk/FontName "Cantarell 10"\n'
            'Gtk/MonospaceFontName "DejaVu Sans Mono 9"\nGtk/EnableAnimations 1\n'
            'Xft/Antialias 1\nXft/Hinting 1\nXft/HintStyle "hintslight"\nXft/RGBA "rgb"\nXft/DPI 96\n'
        )
    text = _replace_key(text, "Net/ThemeName", theme["gtk"])
    text = _replace_key(text, "Net/IconThemeName", "Azure")
    text = _replace_key(text, "Gtk/EnableAnimations", "1" if settings.get("animations", True) else "0")
    XSETTINGSD_CONFIG.parent.mkdir(parents=True, exist_ok=True)
    XSETTINGSD_CONFIG.write_text(text, encoding="utf-8")
    reload_xsettings()

    # Openbox titlebars.
    try:
        openbox_text = OPENBOX_RC.read_text(encoding="utf-8")
    except OSError:
        openbox_text = ""
    if openbox_text:
        openbox_text = re.sub(
            r"(<theme>.*?<name>)[^<]+(</name>)",
            rf"\g<1>{theme['openbox']}\g<2>",
            openbox_text,
            count=1,
            flags=re.DOTALL,
        )
        animate = "yes" if settings.get("animations", True) else "no"
        openbox_text = re.sub(r"<animateIconify>[^<]+</animateIconify>",
                              f"<animateIconify>{animate}</animateIconify>", openbox_text)
        try:
            OPENBOX_RC.write_text(openbox_text, encoding="utf-8")
            spawn(["openbox", "--reconfigure"])
        except OSError as exc:
            messages.append(f"Não foi possível atualizar o Openbox: {exc}")

    # Desktop wallpaper. Keep settings["wallpaper"] in sync with the theme.
    wallpaper = WALLPAPER_DIR / theme["wallpaper"]
    if wallpaper.exists():
        spawn(["feh", "--no-fehbg", "--bg-fill", str(wallpaper)])
        settings["wallpaper"] = theme["wallpaper"].replace("wallpaper-", "").replace(".png", "")
        if settings["wallpaper"] == "wallpaper":
            settings["wallpaper"] = "azure"
    else:
        messages.append(f"Papel de parede ausente: {wallpaper}")

    # GSettings covers GTK3 apps that do not read XSETTINGS, plus the greeter
    # when the same settings database is used.
    if have("gsettings"):
        for key, value in (
            ("org.gnome.desktop.interface gtk-theme", theme["gtk"]),
            ("org.gnome.desktop.interface icon-theme", "Azure"),
            ("org.gnome.desktop.interface color-scheme", "default" if theme_name == "Azure-Daylight" else "prefer-dark"),
            ("org.gnome.desktop.background picture-uri", f"file://{wallpaper}"),
            ("org.gnome.desktop.background picture-uri-dark", f"file://{wallpaper}"),
        ):
            schema, _, setting = key.partition(" ")
            run(["gsettings", "set", schema, setting, value])

    save_settings(settings)
    play_sound("window-open.wav")
    return messages


def apply_wallpaper(value: str) -> None:
    """value is azure, midnight or daylight (also accepts a file name)."""
    mapping = {
        "azure": "wallpaper.png",
        "midnight": "wallpaper-midnight.png",
        "daylight": "wallpaper-daylight.png",
    }
    filename = mapping.get(value, value)
    wallpaper = WALLPAPER_DIR / filename
    if not wallpaper.exists():
        return
    spawn(["feh", "--no-fehbg", "--bg-fill", str(wallpaper)])
    settings = get_settings()
    settings["wallpaper"] = value
    save_settings(settings)
    if have("gsettings"):
        run(["gsettings", "set", "org.gnome.desktop.background", "picture-uri", f"file://{wallpaper}"])
        run(["gsettings", "set", "org.gnome.desktop.background", "picture-uri-dark", f"file://{wallpaper}"])


def pick_picom_config(animations: bool = True) -> Path:
    """Escolhe o perfil do compositor conforme a RAM total da máquina.

    Animações desligadas pelo usuário -> sempre o perfil seguro.
    Com animações ligadas, o vidro líquido se adapta ao hardware:
    >= 1,5 GB usa blur; 512 MB-1,5 GB usa o perfil lite (sem blur);
    abaixo de 512 MB cai no perfil seguro para não travar PCs antigos.
    """
    if not animations:
        return PICOM_SAFE_CONFIG
    total_mb = memory().total_mb
    if total_mb >= FULL_RAM_MB:
        return PICOM_CONFIG
    if total_mb >= LITE_RAM_MB and PICOM_LITE_CONFIG.exists():
        return PICOM_LITE_CONFIG
    if total_mb >= LITE_RAM_MB:
        return PICOM_CONFIG
    return PICOM_SAFE_CONFIG


def restart_picom() -> bool:
    animations = bool(get_settings().get("animations", True))
    config = pick_picom_config(animations)
    spawn(["pkill", "-x", "picom"])
    time.sleep(0.2)
    binary = "/usr/local/bin/picom" if Path("/usr/local/bin/picom").exists() else "picom"
    if not Path(binary).exists() and not have(binary):
        return False
    args = [binary]
    if config.exists():
        args += ["--config", str(config)]
    elif animations:
        # Never silently start with an unknown configuration.
        return False
    proc = spawn(args)
    return proc is not None


def apply_animations(enabled: bool) -> None:
    settings = get_settings()
    settings["animations"] = bool(enabled)
    save_settings(settings)
    restart_picom()
    if OPENBOX_RC.exists():
        try:
            text = OPENBOX_RC.read_text(encoding="utf-8")
            text = re.sub(r"<animateIconify>[^<]+</animateIconify>",
                          f"<animateIconify>{'yes' if enabled else 'no'}</animateIconify>", text)
            OPENBOX_RC.write_text(text, encoding="utf-8")
            spawn(["openbox", "--reconfigure"])
        except OSError:
            pass


def apply_sounds(enabled: bool) -> None:
    settings = get_settings()
    settings["sounds"] = bool(enabled)
    save_settings(settings)
    if have("gsettings"):
        run(["gsettings", "set", "org.gnome.desktop.sound", "event-sounds", "true" if enabled else "false"])
        run(["gsettings", "set", "org.gnome.desktop.sound", "input-feedback-sounds", "false"])
        run(["gsettings", "set", "org.gnome.desktop.sound", "theme-name", "Azure"])
    text = ""
    try:
        text = XSETTINGSD_CONFIG.read_text(encoding="utf-8")
    except OSError:
        text = ""
    if text:
        text = _replace_key(text, "Gtk/EnableSounds", "1" if enabled else "0")
        XSETTINGSD_CONFIG.write_text(text, encoding="utf-8")
        reload_xsettings()
    if enabled:
        play_sound("notify.wav")


def apply_turbo_auto(enabled: bool) -> tuple[bool, str]:
    action = "enable" if enabled else "disable"
    result = run_privileged(["systemctl", action, "azure-turbo-auto.timer"])
    if result.returncode == 0:
        settings = get_settings()
        settings["turbo_auto"] = bool(enabled)
        save_settings(settings)
        return True, "Turbo automático ativado." if enabled else "Turbo automático desativado."
    return False, (result.stderr or result.stdout or "Falha ao alterar o timer.").strip()


# ---------------------------------------------------------------------------
# Packages
# ---------------------------------------------------------------------------

def package_installed(package: str) -> bool:
    result = run(["dpkg-query", "-W", "-f=${Status}", package])
    return result.returncode == 0 and "install ok installed" in result.stdout


def apt_command(packages: list[str]) -> list[str]:
    """Return the command that installs the packages with one polkit prompt."""
    clean = [p for p in packages if p]
    if not clean:
        return []
    if Path("/usr/local/bin/azure-apt-install").exists():
        if os.geteuid() == 0:
            return ["/usr/local/bin/azure-apt-install", *clean]
        return ["pkexec", "/usr/local/bin/azure-apt-install", *clean]
    env = ["env", "DEBIAN_FRONTEND=noninteractive"]
    install = ["apt-get", "install", "-y", "--no-install-recommends", *clean]
    if os.geteuid() == 0:
        return [*env, *install]
    return ["pkexec", *env, *install]


def apt_install(packages: list[str]) -> subprocess.Popen | None:
    """Install packages through the polkit-protected Azure helper."""
    command = apt_command(packages)
    return spawn(command) if command else None


def open_url(url: str) -> None:
    spawn(["xdg-open", url])


def center_on_screen(window) -> None:
    """Best-effort centering for GTK windows without a WM hint."""
    try:
        screen = window.get_screen()
        monitor = screen.get_display().get_primary_monitor() or screen.get_display().get_monitor(0)
        geo = monitor.get_geometry()
        width, height = window.get_size()
        window.move(geo.x + max(0, (geo.width - width) // 2),
                    geo.y + max(0, (geo.height - height) // 3))
    except Exception:
        pass


# ---------------------------------------------------------------------------
# CLI helpers used by small shell wrappers
# ---------------------------------------------------------------------------

def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv or argv[0] in ("-h", "--help"):
        print("azureos_core — biblioteca interna do AzureOS")
        return 0
    if argv[0] == "memory":
        mem = memory()
        print(f"{mem.percent:.0f}% ({mem.used_mb:.0f}/{mem.total_mb:.0f} MB)")
        return 0
    if argv[0] == "version":
        data = local_version()
        print(f"{data.get('version')} — {data.get('codename')}")
        return 0
    print(f"comando desconhecido: {argv[0]}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
