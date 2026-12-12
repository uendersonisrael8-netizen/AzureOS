#!/usr/bin/env python3
"""Derive the Azure-Midnight and Azure-Daylight GTK skins from the Azure skin."""
from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASE = ROOT / "config" / "themes" / "Azure" / "gtk-3.0" / "gtk.css"
SOURCE = BASE.read_text(encoding="utf-8")

MIDNIGHT = {
    "az_bg": "#01050b",
    "az_bg2": "#04101d",
    "az_panel": "#061a2c",
    "az_panel2": "#020b15",
    "az_glass": "rgba(65, 190, 235, 0.14)",
    "az_line": "rgba(80, 190, 235, 0.25)",
    "az_line_strong": "rgba(95, 213, 255, 0.50)",
    "az_accent": "#2bb8f0",
    "az_accent2": "#075b8c",
    "az_ink": "#e6f9ff",
    "az_muted": "#7298ab",
    "az_btn1": "rgba(60, 170, 220, 0.18)",
    "az_btn2": "rgba(5, 36, 58, 0.62)",
    "az_btn_hover1": "rgba(80, 210, 255, 0.28)",
    "az_btn_hover2": "rgba(10, 65, 100, 0.68)",
    "az_entry": "rgba(0, 6, 13, 0.78)",
    "az_menu": "rgba(1, 9, 17, 0.98)",
    "az_row": "rgba(255, 255, 255, 0.045)",
    "az_row_hover": "rgba(65, 195, 240, 0.11)",
    "az_sel": "rgba(43, 184, 240, 0.28)",
    "az_shadow": "rgba(0, 0, 0, 0.60)",
}

DAYLIGHT = {
    "az_bg": "#eaf9ff",
    "az_bg2": "#f7fdff",
    "az_panel": "#d3f0fb",
    "az_panel2": "#eafaff",
    "az_glass": "rgba(255, 255, 255, 0.62)",
    "az_line": "rgba(20, 130, 180, 0.25)",
    "az_line_strong": "rgba(8, 116, 170, 0.55)",
    "az_accent": "#0a86c4",
    "az_accent2": "#056093",
    "az_ink": "#06344f",
    "az_muted": "#578ca3",
    "az_dark": "#ffffff",
    "az_ok": "#087f5b",
    "az_warn": "#986000",
    "az_danger": "#bc2547",
    "az_btn1": "rgba(255, 255, 255, 0.88)",
    "az_btn2": "rgba(178, 229, 245, 0.90)",
    "az_btn_hover1": "#ffffff",
    "az_btn_hover2": "#b6eaf9",
    "az_entry": "rgba(255, 255, 255, 0.92)",
    "az_menu": "rgba(248, 253, 255, 0.99)",
    "az_row": "rgba(8, 80, 120, 0.055)",
    "az_row_hover": "rgba(10, 135, 190, 0.12)",
    "az_sel": "rgba(16, 145, 200, 0.24)",
    "az_shadow": "rgba(8, 55, 85, 0.28)",
}


def render(palette: dict[str, str], light: bool) -> str:
    css = SOURCE
    for name, value in palette.items():
        css = re.sub(rf"^@define-color {re.escape(name)} .*;$",
                     f"@define-color {name} {value};", css, flags=re.M)
    if light:
        css = css.replace(
            "resource:///org/gtk/libgtk/theme/Adwaita/gtk-contained-dark.css",
            "resource:///org/gtk/libgtk/theme/Adwaita/gtk-contained.css",
        )
        css = css.replace("  text-shadow: 0 1px 1px alpha(@az_shadow, 0.55);\n", "")
        css = css.replace("  text-shadow: 0 1px alpha(@az_shadow, 0.4);\n", "")
        css = css.replace(
            "color: rgba(235, 252, 255, 0.82);",
            "color: rgba(3, 41, 63, 0.78);",
        )
        css = css.replace(
            "box-shadow: inset 0 1px alpha(#ffffff, 0.22);",
            "box-shadow: inset 0 1px alpha(#ffffff, 0.90);",
        )
    return css


def main():
    targets = {
        "Azure-Midnight": render(MIDNIGHT, light=False),
        "Azure-Daylight": render(DAYLIGHT, light=True),
    }
    for name, css in targets.items():
        out = ROOT / "config" / "themes" / name / "gtk-3.0" / "gtk.css"
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(css, encoding="utf-8")
        print("wrote", out.relative_to(ROOT))


if __name__ == "__main__":
    main()
