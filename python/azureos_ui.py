#!/usr/bin/env python3
"""Small GTK3 toolkit shared by the AzureOS applications.

Everything here is optional sugar over plain GTK3. The applications remain
usable if the custom theme is missing; the CSS below only adds layout polish.
"""
from __future__ import annotations

import os
import subprocess
from pathlib import Path

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, GLib, Gtk  # noqa: E402

from azureos_core import THEMES, human_bytes, memory, play_sound  # noqa: E402

APP_CSS = Path("/usr/share/azureos/azureos.css")
LOGO = Path("/usr/share/icons/Azure/256x256/apps/azureos-logo.png")


def setup_gtk(app_id: str = "org.azureos.App") -> Gtk.Application:
    Gtk.Settings.get_default().set_property("gtk-application-prefer-dark-theme", True)
    try:
        Gdk.set_program_class(app_id)
    except Exception:
        pass
    return Gtk.Application(application_id=app_id, flags=0)


def load_css() -> None:
    screen = Gdk.Screen.get_default()
    if screen is None:
        return
    provider = Gtk.CssProvider()
    path = APP_CSS
    if not path.exists():
        # Development fallback (running from a checkout).
        candidate = Path(__file__).resolve().parent.parent / "config" / "azureos" / "azureos.css"
        if candidate.exists():
            path = candidate
    if path.exists():
        try:
            provider.load_from_path(str(path))
        except GLib.Error:
            return
        Gtk.StyleContext.add_provider_for_screen(
            screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )


def set_window_icon(window: Gtk.Window, name: str = "azureos-logo") -> None:
    theme = Gtk.IconTheme.get_default()
    candidates = []
    if LOGO.exists():
        candidates.append(str(LOGO))
    for size in (256, 128, 64):
        candidates.append(f"/usr/share/icons/Azure/{size}x{size}/apps/{name}.png")
    for path in candidates:
        if Path(path).exists():
            try:
                window.set_icon_from_file(path)
                return
            except GLib.Error:
                continue
    try:
        window.set_icon_name(name)
    except Exception:
        pass


def label(text: str = "", css: str | None = None, *, xalign: float = 0.0,
          wrap: bool = False, selectable: bool = False) -> Gtk.Label:
    widget = Gtk.Label(label=text, xalign=xalign)
    widget.set_line_wrap(wrap)
    if wrap:
        widget.set_line_wrap_mode(2)  # Pango.WrapMode.WORD_CHAR
    widget.set_selectable(selectable)
    if css:
        widget.get_style_context().add_class(css)
    return widget


def box(orientation=Gtk.Orientation.VERTICAL, spacing: int = 0, css: str | None = None):
    widget = Gtk.Box(orientation=orientation, spacing=spacing)
    if css:
        widget.get_style_context().add_class(css)
    return widget


def scroll(widget: Gtk.Widget) -> Gtk.ScrolledWindow:
    scroller = Gtk.ScrolledWindow()
    scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
    scroller.add(widget)
    return scroller


def button(text: str, icon: str | None = None, css: str | None = None) -> Gtk.Button:
    if icon:
        widget = Gtk.Button.new_with_mnemonic(text)
        image = Gtk.Image.new_from_icon_name(icon, Gtk.IconSize.BUTTON)
        widget.set_image(image)
        widget.set_always_show_image(True)
    else:
        widget = Gtk.Button(label=text)
    if css:
        widget.get_style_context().add_class(css)
    return widget


def link_button(text: str, callback) -> Gtk.Button:
    widget = Gtk.Button(label=text)
    widget.get_style_context().add_class("flat")
    widget.get_style_context().add_class("accent")
    widget.connect("clicked", lambda *_: callback())
    return widget


def pill(text: str, kind: str = "") -> Gtk.Label:
    widget = Gtk.Label(label=text)
    widget.get_style_context().add_class("pill")
    if kind:
        widget.get_style_context().add_class(f"pill-{kind}")
    return widget


def separator() -> Gtk.Separator:
    widget = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
    widget.set_margin_top(6)
    widget.set_margin_bottom(6)
    return widget


def card(*children, css: str = "card", spacing: int = 10) -> Gtk.Box:
    frame = box(Gtk.Orientation.VERTICAL, spacing, css)
    for child in children:
        frame.pack_start(child, False, False, 0)
    return frame


def hero(title: str, subtitle: str, *, icon: str = "azureos-logo") -> Gtk.Box:
    frame = box(Gtk.Orientation.HORIZONTAL, 18, "hero")
    frame.set_margin_bottom(4)
    image_path = Path(f"/usr/share/icons/Azure/256x256/apps/{icon}.png")
    if image_path.exists():
        image = Gtk.Image.new_from_file(str(image_path))
        image.set_pixel_size(92)
        frame.pack_start(image, False, False, 0)
    text = box(Gtk.Orientation.VERTICAL, 4)
    text.set_valign(Gtk.Align.CENTER)
    title_label = label(title, "hero-title")
    subtitle_label = label(subtitle, "hero-subtitle", wrap=True)
    text.pack_start(title_label, False, False, 0)
    text.pack_start(subtitle_label, False, False, 0)
    frame.pack_start(text, True, True, 0)
    return frame


def app_header(title: str, subtitle: str, *, icon: str = "azureos-logo") -> Gtk.Box:
    header = box(Gtk.Orientation.HORIZONTAL, 12, "app-header")
    image_path = Path(f"/usr/share/icons/Azure/128x128/apps/{icon}.png")
    if image_path.exists():
        image = Gtk.Image.new_from_file(str(image_path))
        image.set_pixel_size(46)
        header.pack_start(image, False, False, 0)
    text = box(Gtk.Orientation.VERTICAL, 1)
    text.set_valign(Gtk.Align.CENTER)
    text.pack_start(label(title, "app-title"), False, False, 0)
    text.pack_start(label(subtitle, "app-subtitle"), False, False, 0)
    header.pack_start(text, True, True, 0)
    return header


def stat_card(title: str, value: str, hint: str = "", *, css: str = "card") -> Gtk.Box:
    frame = box(Gtk.Orientation.VERTICAL, 2, css)
    frame.pack_start(label(title, "stat-label"), False, False, 0)
    frame.pack_start(label(value, "stat-value"), False, False, 0)
    # Always create the hint row: dashboards update it by position.
    frame.pack_start(label(hint, "muted tiny", wrap=True), False, False, 0)
    return frame


def memory_stat() -> Gtk.Box:
    mem = memory()
    hint = f"{human_bytes(mem.available_mb * 1024 * 1024)} livres de {human_bytes(mem.total_mb * 1024 * 1024)}"
    return stat_card("Memória em uso", f"{mem.percent:.0f}%", hint)


def form_row(title: str, widget: Gtk.Widget, hint: str = "") -> Gtk.Box:
    row = box(Gtk.Orientation.VERTICAL, 4)
    row.pack_start(label(title, "form-label"), False, False, 0)
    row.pack_start(widget, False, False, 0)
    if hint:
        row.pack_start(label(hint, "muted tiny", wrap=True), False, False, 0)
    return row


def switch_row(title: str, subtitle: str, active: bool, callback) -> tuple[Gtk.Box, Gtk.Switch]:
    row = box(Gtk.Orientation.HORIZONTAL, 14, "switch-row")
    text = box(Gtk.Orientation.VERTICAL, 1)
    text.pack_start(label(title, "row-title"), False, False, 0)
    text.pack_start(label(subtitle, "muted tiny", wrap=True), False, False, 0)
    row.pack_start(text, True, True, 0)
    toggle = Gtk.Switch()
    toggle.set_active(active)
    toggle.set_valign(Gtk.Align.CENTER)
    toggle.connect("notify::active", lambda widget, _p: callback(widget.get_active()))
    row.pack_start(toggle, False, False, 0)
    return row, toggle


def scrolled_vbox(spacing: int = 12, margin: int = 18) -> tuple[Gtk.ScrolledWindow, Gtk.Box]:
    content = box(Gtk.Orientation.VERTICAL, spacing)
    content.set_margin_start(margin)
    content.set_margin_end(margin)
    content.set_margin_top(margin)
    content.set_margin_bottom(margin)
    viewport = Gtk.Viewport()
    viewport.set_shadow_type(Gtk.ShadowType.NONE)
    viewport.add(content)
    scroller = Gtk.ScrolledWindow()
    scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
    scroller.add(viewport)
    return scroller, content


def clear_box(widget: Gtk.Box) -> None:
    for child in widget.get_children():
        widget.remove(child)


def show_error(parent: Gtk.Window | None, title: str, message: str) -> None:
    dialog = Gtk.MessageDialog(
        transient_for=parent,
        modal=True,
        message_type=Gtk.MessageType.ERROR,
        buttons=Gtk.ButtonsType.CLOSE,
        text=title,
    )
    dialog.format_secondary_text(message[:4000])
    dialog.run()
    dialog.destroy()


def show_info(parent: Gtk.Window | None, title: str, message: str) -> None:
    dialog = Gtk.MessageDialog(
        transient_for=parent,
        modal=True,
        message_type=Gtk.MessageType.INFO,
        buttons=Gtk.ButtonsType.CLOSE,
        text=title,
    )
    dialog.format_secondary_text(message[:4000])
    dialog.run()
    dialog.destroy()


def confirm(parent: Gtk.Window | None, title: str, message: str,
            ok_text: str = "Continuar", cancel_text: str = "Cancelar") -> bool:
    dialog = Gtk.MessageDialog(
        transient_for=parent,
        modal=True,
        message_type=Gtk.MessageType.WARNING,
        buttons=Gtk.ButtonsType.NONE,
        text=title,
    )
    dialog.format_secondary_text(message)
    dialog.add_button(cancel_text, Gtk.ResponseType.CANCEL)
    dialog.add_button(ok_text, Gtk.ResponseType.OK)
    dialog.set_default_response(Gtk.ResponseType.CANCEL)
    response = dialog.run()
    dialog.destroy()
    return response == Gtk.ResponseType.OK


class LogView(Gtk.ScrolledWindow):
    """Read-only monospace log with bounded memory use."""

    def __init__(self, height: int = 180):
        super().__init__()
        self.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC)
        self.set_min_content_height(height)
        self.buffer = Gtk.TextBuffer()
        self.view = Gtk.TextView(buffer=self.buffer)
        self.view.set_editable(False)
        self.view.set_cursor_visible(False)
        self.view.set_monospace(True)
        self.view.set_wrap_mode(Gtk.WrapMode.WORD_CHAR)
        self.view.get_style_context().add_class("log-view")
        self.add(self.view)
        self.lines = 0

    def append(self, text: str) -> None:
        text = text.rstrip("\n")
        if not text:
            return
        self.lines += 1
        if self.lines > 2500:
            start = self.buffer.get_start_iter()
            end = self.buffer.get_iter_at_line(min(500, self.buffer.get_line_count() - 1))
            self.buffer.delete(start, end)
            self.lines -= 500
        end = self.buffer.get_end_iter()
        prefix = "" if self.buffer.get_char_count() == 0 else "\n"
        self.buffer.insert(end, prefix + text)
        mark = self.buffer.create_mark(None, self.buffer.get_end_iter(), False)
        self.view.scroll_mark_onscreen(mark)
        self.buffer.delete_mark(mark)

    def clear(self) -> None:
        self.buffer.set_text("")
        self.lines = 0


class ProcessRunner:
    """Run a command and stream its output into a callback on the GTK loop."""

    def __init__(self, command: list[str], *, on_line=None, on_done=None,
                 env: dict | None = None, cwd: str | None = None):
        self.command = [str(part) for part in command]
        self.on_line = on_line
        self.on_done = on_done
        self.env = {**os.environ, **(env or {})}
        self.cwd = cwd
        self.process: subprocess.Popen | None = None
        self._buffer = ""

    def start(self) -> bool:
        try:
            self.process = subprocess.Popen(
                self.command,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL,
                text=True,
                encoding="utf-8",
                errors="replace",
                bufsize=1,
                env=self.env,
                cwd=self.cwd,
                start_new_session=True,
            )
        except OSError as exc:
            if self.on_line:
                self.on_line(f"ERRO: {exc}")
            if self.on_done:
                self.on_done(127)
            return False
        GLib.io_add_watch(self.process.stdout, GLib.IO_IN | GLib.IO_HUP, self._readable)
        return True

    def _readable(self, stream, condition) -> bool:
        line = stream.readline()
        if line:
            self._buffer += line
            if self.on_line:
                for part in self._buffer.splitlines():
                    if part:
                        self.on_line(part)
                self._buffer = ""
            return True
        code = self.process.wait() if self.process else 1
        if self._buffer and self.on_line:
            self.on_line(self._buffer.strip())
            self._buffer = ""
        if self.on_done:
            self.on_done(code)
        return False


def theme_swatch(theme_key: str) -> Gtk.Widget:
    theme = THEMES[theme_key]
    frame = box(Gtk.Orientation.VERTICAL, 7, "theme-card")
    color = Gtk.DrawingArea()
    color.set_size_request(-1, 54)
    rgba = Gdk.RGBA()
    rgba.parse(theme["swatch"])
    color.connect("draw", _draw_swatch, rgba)
    frame.pack_start(color, False, False, 0)
    frame.pack_start(label(theme["label"], "theme-title"), False, False, 0)
    frame.pack_start(label(theme["description"], "muted tiny", wrap=True), False, False, 0)
    return frame


def _draw_swatch(widget: Gtk.Widget, cr, rgba: Gdk.RGBA) -> bool:
    width = widget.get_allocated_width()
    height = widget.get_allocated_height()
    gradient = __import__("cairo").LinearGradient(0, 0, width, height)
    gradient.add_color_stop_rgba(0.0, min(1, rgba.red + 0.25), min(1, rgba.green + 0.3), min(1, rgba.blue + 0.2), 0.95)
    gradient.add_color_stop_rgba(0.55, rgba.red, rgba.green, rgba.blue, 0.75)
    gradient.add_color_stop_rgba(1.0, rgba.red * 0.12, rgba.green * 0.22, rgba.blue * 0.32, 0.95)
    cr.set_source(gradient)
    cr.rectangle(0, 0, width, height)
    cr.fill()
    cr.set_source_rgba(1, 1, 1, 0.22)
    cr.set_line_width(1)
    cr.rectangle(0.5, 0.5, width - 1, height - 1)
    cr.stroke()
    return False


def play_preview(name: str = "notify.wav") -> None:
    play_sound(name)


def apply_theme_from_ui(parent: Gtk.Window | None, theme_key: str) -> None:
    from azureos_core import apply_theme
    errors = apply_theme(theme_key)
    if errors:
        show_error(parent, "Tema aplicado com avisos", "\n".join(errors))
