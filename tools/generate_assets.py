#!/usr/bin/env python3
"""
AzureOS asset forge.

Generates every binary asset shipped by the distribution so the whole look can
be reproduced from source:

  * Frutiger Aero / macOS-inspired wallpapers (3 palettes)
  * AzureOS logo and the complete Azure icon theme
  * soft crystal/water UI sounds (WAV, 44.1 kHz stereo)
  * Openbox titlebar button masks (XBM)

Usage:  python3 tools/generate_assets.py [--all|--wallpapers|--icons|--sounds|--theme]
"""
from __future__ import annotations

import argparse
import math
import os
import struct
import wave
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets"
ICON_BASE = ROOT / "config" / "icons" / "Azure"
THEME_BASE = ROOT / "config" / "themes"
SOUND_BASE = ROOT / "config" / "sounds"

W, H = 2560, 1440

PALETTES = {
    "azure": {
        "sky": [(0.00, (2, 14, 38)), (0.34, (5, 63, 132)), (0.60, (14, 148, 206)),
                (0.75, (71, 211, 240)), (1.00, (198, 250, 255))],
        "glow": (232, 255, 255),
        "glow_pos": (0.70, 0.18),
        "glow_radius": 0.72,
        "sea_top": (12, 95, 168),
        "sea_deep": (2, 27, 72),
        "crest": (196, 252, 255),
        "foam": (245, 255, 255),
        "bubble": (176, 246, 255),
        "vignette": 0.34,
    },
    "midnight": {
        "sky": [(0.00, (1, 5, 16)), (0.34, (2, 23, 52)), (0.58, (4, 70, 119)),
                (0.74, (11, 133, 187)), (1.00, (88, 220, 244))],
        "glow": (92, 224, 255),
        "glow_pos": (0.76, 0.16),
        "glow_radius": 0.55,
        "sea_top": (5, 48, 88),
        "sea_deep": (0, 5, 15),
        "crest": (100, 217, 245),
        "foam": (198, 247, 255),
        "bubble": (100, 215, 245),
        "vignette": 0.55,
    },
    "daylight": {
        "sky": [(0.00, (26, 105, 190)), (0.32, (60, 169, 229)), (0.55, (137, 224, 246)),
                (0.75, (216, 249, 255)), (1.00, (255, 255, 255))],
        "glow": (255, 255, 255),
        "glow_pos": (0.64, 0.14),
        "glow_radius": 0.80,
        "sea_top": (45, 161, 210),
        "sea_deep": (8, 81, 151),
        "crest": (255, 255, 255),
        "foam": (255, 255, 255),
        "bubble": (222, 250, 255),
        "vignette": 0.18,
    },
}

ICON_PALETTES = {
    "default": ((92, 220, 255), (8, 81, 190), (3, 42, 110)),
    "midnight": ((67, 176, 240), (6, 48, 121), (1, 16, 48)),
    "daylight": ((182, 249, 255), (37, 147, 221), (9, 87, 164)),
}


def _lerp(a, b, t):
    return a + (b - a) * t


def _palette_color(stops, t):
    t = float(np.clip(t, 0.0, 1.0))
    for i in range(len(stops) - 1):
        p0, c0 = stops[i]
        p1, c1 = stops[i + 1]
        if p0 <= t <= p1:
            f = (t - p0) / max(p1 - p0, 1e-6)
            return tuple(_lerp(c0[k], c1[k], f) for k in range(3))
    return stops[-1][1]


def _vertical_stops(stops, height=H):
    col = np.zeros((height, 3), dtype=np.float32)
    ys = np.linspace(0.0, 1.0, height)
    for i in range(height):
        col[i] = _palette_color(stops, ys[i])
    return col


def _smoothstep(edge0, edge1, x):
    t = np.clip((x - edge0) / max(edge1 - edge0, 1e-6), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _add_glow(img, cx, cy, radius, color, strength):
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    nx = xx / W
    ny = yy / H
    d = np.sqrt(((nx - cx) * 1.0) ** 2 + ((ny - cy) * 0.72) ** 2)
    falloff = np.exp(-(d / radius) ** 2 * 2.6).astype(np.float32) * strength
    for k in range(3):
        img[:, :, k] += falloff * (color[k] / 255.0)


def _wave_curve(xs, base, amps, freqs, phases):
    y = np.full_like(xs, base, dtype=np.float32)
    for a, f, p in zip(amps, freqs, phases):
        y += a * np.sin(xs * f + p)
    return y


def make_wallpaper(name: str) -> Image.Image:
    pal = PALETTES[name]
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    nx = xx / W
    ny = yy / H

    grad = _vertical_stops(pal["sky"])
    img = np.repeat(grad[:, None, :], W, axis=1)
    img = img / 255.0

    _add_glow(img, pal["glow_pos"][0], pal["glow_pos"][1], pal["glow_radius"], pal["glow"], 0.95)
    _add_glow(img, 0.18, 0.85, 0.55, pal["bubble"], 0.20)
    _add_glow(img, 0.92, 0.62, 0.45, pal["crest"], 0.22)

    # faint high-altitude light bands (aurora / caustics)
    band = (np.sin(nx * 8.0 + ny * 3.0) + np.sin(nx * 5.0 - ny * 6.0 + 1.2)) * 0.5
    band = np.clip(band, 0, 1) ** 3 * (1.0 - ny) * 0.10
    for k in range(3):
        img[:, :, k] += band * (pal["glow"][k] / 255.0)

    # ---- ocean ---------------------------------------------------------
    layers = [
        dict(base=0.585, amps=(0.020, 0.010, 0.005), freqs=(2.2, 5.7, 12.0),
             phases=(0.4, 2.1, 0.0), alpha=0.72),
        dict(base=0.640, amps=(0.030, 0.012, 0.006), freqs=(1.8, 4.4, 9.5),
             phases=(2.2, 0.3, 1.1), alpha=0.82),
        dict(base=0.710, amps=(0.040, 0.016, 0.007), freqs=(1.5, 3.3, 8.0),
             phases=(4.1, 1.8, 2.0), alpha=0.90),
        dict(base=0.800, amps=(0.055, 0.020, 0.009), freqs=(1.1, 2.7, 6.4),
             phases=(1.0, 3.4, 0.6), alpha=0.96),
    ]
    for idx, layer in enumerate(layers):
        curve = _wave_curve(nx, layer["base"], layer["amps"], layer["freqs"], layer["phases"])
        depth = np.clip((ny - curve) / (1.0 - curve + 1e-5), 0.0, 1.0)
        mask = (ny >= curve).astype(np.float32)
        mask = np.clip(mask * layer["alpha"], 0.0, 1.0)
        top = np.array(pal["sea_top"], dtype=np.float32) / 255.0
        deep = np.array(pal["sea_deep"], dtype=np.float32) / 255.0
        # vertical light in each band, plus a little cyan at the crest
        c = top[None, None, :] * (1.0 - depth[:, :, None]) + deep[None, None, :] * depth[:, :, None]
        crest_factor = np.exp(-(((ny - curve) / 0.012) ** 2)).astype(np.float32)
        c = c + crest_factor[:, :, None] * (np.array(pal["crest"], dtype=np.float32) / 255.0) * 0.55
        # caustic filaments inside water
        caustic = (np.sin(nx * 34 + ny * 9 + idx) + np.sin(nx * 17 - ny * 21 + idx * 2.3)) * 0.5
        caustic = np.clip(caustic, 0, 1) ** 5 * (0.05 + 0.05 * (1.0 - depth))
        c = c + caustic[:, :, None] * (np.array(pal["foam"], dtype=np.float32) / 255.0)
        img = img * (1.0 - mask[:, :, None]) + c * mask[:, :, None]

    # glossy foam line on the top wave
    curve = _wave_curve(nx, 0.585, (0.020, 0.010, 0.005), (2.2, 5.7, 12.0), (0.4, 2.1, 0.0))
    foam = np.exp(-(((ny - curve) / 0.0032) ** 2)).astype(np.float32)
    foam *= 0.92
    for k in range(3):
        img[:, :, k] = img[:, :, k] * (1 - foam) + (pal["foam"][k] / 255.0) * foam

    # vignette
    d = np.sqrt((nx - 0.5) ** 2 + ((ny - 0.5) * 0.75) ** 2)
    vig = np.clip((d - 0.38) / 0.62, 0, 1) ** 2 * pal["vignette"]
    img *= (1.0 - vig[:, :, None])

    # light grain
    rng = np.random.default_rng(7 if name == "azure" else 13)
    img += rng.normal(0, 0.0022, (H, W, 1)).astype(np.float32)

    img = np.clip(img, 0, 1)
    base = Image.fromarray((img * 255).astype(np.uint8), "RGB").convert("RGBA")

    base = _draw_bubbles(base, pal, rng)
    base = _draw_droplets(base, pal, rng)
    base = _draw_lens_flare(base, pal)

    # very subtle lens softness
    base = base.filter(ImageFilter.GaussianBlur(0.35))
    return base.convert("RGB")


def _bubble_sprite(radius: int, color):
    r = max(radius, 2)
    size = r * 2 + 8
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = size / 2
    # soft halo
    halo = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    hd = ImageDraw.Draw(halo)
    hd.ellipse((2, 2, size - 3, size - 3), fill=(color[0], color[1], color[2], 26))
    halo = halo.filter(ImageFilter.GaussianBlur(max(2, r * 0.18)))
    img = Image.alpha_composite(img, halo)
    d = ImageDraw.Draw(img)
    # glass body
    body = (color[0], color[1], color[2], 34)
    d.ellipse((4, 4, size - 5, size - 5), fill=body)
    # rim
    d.arc((4, 4, size - 5, size - 5), 0, 360, fill=(255, 255, 255, 135), width=max(1, r // 10))
    # inner cyan rim
    d.arc((6 + r * 0.12, 6 + r * 0.12, size - 7 - r * 0.12, size - 7 - r * 0.12),
          15, 170, fill=(color[0], color[1], color[2], 110), width=max(1, r // 14))
    # highlight
    hx = cx - r * 0.34
    hy = cx - r * 0.38
    d.ellipse((hx - r * 0.24, hy - r * 0.18, hx + r * 0.24, hy + r * 0.18),
              fill=(255, 255, 255, 160))
    d.ellipse((hx - r * 0.10, hy - r * 0.08, hx + r * 0.10, hy + r * 0.08),
              fill=(255, 255, 255, 230))
    # bottom reflected light
    d.arc((r * 0.45, r * 0.70, size - r * 0.45, size - r * 0.25),
          40, 140, fill=(255, 255, 255, 70), width=max(1, r // 12))
    return img


def _draw_bubbles(base: Image.Image, pal, rng) -> Image.Image:
    canvas = Image.new("RGBA", base.size, (0, 0, 0, 0))
    specs = [
        (0.78, 0.26, 120), (0.86, 0.38, 62), (0.68, 0.34, 38),
        (0.92, 0.18, 46), (0.74, 0.12, 24), (0.62, 0.24, 18),
        (0.94, 0.52, 88), (0.56, 0.44, 26), (0.83, 0.60, 34),
        (0.48, 0.17, 20), (0.35, 0.30, 14), (0.21, 0.20, 26),
        (0.10, 0.42, 16), (0.90, 0.73, 20),
    ]
    for fx, fy, r in specs:
        sprite = _bubble_sprite(int(r * (W / 2560)), pal["bubble"])
        x = int(fx * W - sprite.width / 2)
        y = int(fy * H - sprite.height / 2)
        # soft drop shadow
        shadow = Image.new("RGBA", base.size, (0, 0, 0, 0))
        sd = ImageDraw.Draw(shadow)
        sd.ellipse((x + r * 0.25, y + r * 0.6, x + sprite.width - r * 0.1,
                    y + sprite.height - r * 0.05), fill=(0, 20, 45, 42))
        shadow = shadow.filter(ImageFilter.GaussianBlur(max(3, r * 0.25)))
        canvas = Image.alpha_composite(canvas, shadow)
        canvas.alpha_composite(sprite, (x, y))
    return Image.alpha_composite(base, canvas)


def _draw_droplets(base: Image.Image, pal, rng) -> Image.Image:
    canvas = Image.new("RGBA", base.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(canvas)
    for _ in range(70):
        x = int(rng.uniform(0.03, 0.97) * W)
        y = int(rng.uniform(0.04, 0.72) * H)
        r = int(rng.uniform(1.5, 7.0) * (W / 2560))
        alpha = int(rng.uniform(45, 120))
        d.ellipse((x - r, y - r * 0.75, x + r, y + r * 0.75),
                  fill=(pal["bubble"][0], pal["bubble"][1], pal["bubble"][2], alpha))
        d.ellipse((x - r * 0.55, y - r * 0.55, x + r * 0.10, y + r * 0.10),
                  fill=(255, 255, 255, min(230, alpha + 90)))
    canvas = canvas.filter(ImageFilter.GaussianBlur(0.6))
    return Image.alpha_composite(base, canvas)


def _draw_lens_flare(base: Image.Image, pal) -> Image.Image:
    overlay = Image.new("RGBA", base.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    fx, fy = int(0.70 * W), int(0.18 * H)
    for radius, alpha in ((420, 14), (240, 22), (120, 30)):
        d.ellipse((fx - radius, fy - radius, fx + radius, fy + radius),
                  fill=(pal["glow"][0], pal["glow"][1], pal["glow"][2], alpha))
    overlay = overlay.filter(ImageFilter.GaussianBlur(40))
    return Image.alpha_composite(base, overlay)


# ---------------------------------------------------------------------------
# Logo / icons
# ---------------------------------------------------------------------------

def _squircle_mask(size: int, radius_ratio=0.235) -> Image.Image:
    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)
    r = int(size * radius_ratio)
    d.rounded_rectangle((0, 0, size - 1, size - 1), radius=r, fill=255)
    return mask


def _gradient_square(size: int, top, bottom) -> Image.Image:
    y = np.linspace(0, 1, size, dtype=np.float32)[:, None]
    rows = np.zeros((size, 3), dtype=np.float32)
    for k in range(3):
        rows[:, k] = top[k] + (bottom[k] - top[k]) * y[:, 0]
    arr = np.repeat(rows[:, None, :], size, axis=1)
    # diagonal glass band
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    diag = np.clip(1.0 - ((xx + yy) / (size * 1.8)), 0, 1) ** 2 * 0.25
    arr += diag[:, :, None] * (np.array([255, 255, 255], dtype=np.float32) - arr) * 0.9
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB").convert("RGBA")


def _draw_glyph(d: ImageDraw.ImageDraw, glyph: str, s: int):
    """Draw a white line glyph on a transparent layer, coordinates in 0..1."""
    lw = max(3, int(s * 0.055))
    white = (255, 255, 255, 255)
    cyan = (214, 252, 255, 255)
    def P(x, y):
        return (int(x * s), int(y * s))
    def line(x1, y1, x2, y2, fill=white, w=lw):
        d.line([P(x1, y1), P(x2, y2)], fill=fill, width=w, joint="curve")
    def circle(cx, cy, r, fill=white, w=lw):
        d.arc((int((cx - r) * s), int((cy - r) * s), int((cx + r) * s), int((cy + r) * s)),
              0, 360, fill=fill, width=w)
    if glyph == "menu":
        for i, y in enumerate((0.38, 0.50, 0.62)):
            line(0.30, y, 0.70 - i * 0.05, y)
    elif glyph in ("control", "settings"):
        for y, x in ((0.36, 0.62), (0.50, 0.39), (0.64, 0.56)):
            line(0.27, y, 0.73, y, fill=(225, 251, 255, 255), w=max(3, lw - 1))
            circle(x, y, 0.062, fill=white, w=lw)
    elif glyph == "installer":
        line(0.50, 0.27, 0.50, 0.58)
        line(0.37, 0.46, 0.50, 0.59)
        line(0.63, 0.46, 0.50, 0.59)
        d.rounded_rectangle((P(0.28, 0.66)[0], P(0.28, 0.66)[1],
                             P(0.72, 0.76)[0], P(0.72, 0.76)[1]),
                            radius=int(s * 0.035), outline=white, width=lw)
    elif glyph == "store":
        d.rounded_rectangle((P(0.28, 0.38)[0], P(0.28, 0.38)[1],
                             P(0.72, 0.76)[0], P(0.72, 0.76)[1]),
                            radius=int(s * 0.04), outline=white, width=lw)
        d.arc((P(0.39, 0.26)[0], P(0.39, 0.26)[1], P(0.61, 0.50)[0], P(0.61, 0.50)[1]),
              180, 360, fill=white, width=lw)
        circle(0.42, 0.55, 0.028, fill=cyan, w=1)
        circle(0.58, 0.55, 0.028, fill=cyan, w=1)
    elif glyph == "driver":
        d.rounded_rectangle((P(0.31, 0.31)[0], P(0.31, 0.31)[1],
                             P(0.69, 0.69)[0], P(0.69, 0.69)[1]),
                            radius=int(s * 0.05), outline=white, width=lw)
        d.rounded_rectangle((P(0.43, 0.43)[0], P(0.43, 0.43)[1],
                             P(0.57, 0.57)[0], P(0.57, 0.57)[1]),
                            radius=int(s * 0.02), fill=cyan)
        for t in (0.39, 0.50, 0.61):
            line(0.22, t, 0.29, t, w=max(3, lw - 2))
            line(0.71, t, 0.78, t, w=max(3, lw - 2))
            line(t, 0.22, t, 0.29, w=max(3, lw - 2))
            line(t, 0.71, t, 0.78, w=max(3, lw - 2))
    elif glyph == "updater":
        d.arc((P(0.27, 0.27)[0], P(0.27, 0.27)[1], P(0.73, 0.73)[0], P(0.73, 0.73)[1]),
              35, 320, fill=white, width=lw)
        line(0.52, 0.22, 0.70, 0.24)
        line(0.70, 0.24, 0.67, 0.40)
        line(0.72, 0.78, 0.54, 0.76)
        line(0.54, 0.76, 0.57, 0.60)
    elif glyph == "turbo":
        d.pieslice((P(0.25, 0.30)[0], P(0.25, 0.30)[1], P(0.75, 0.80)[0], P(0.75, 0.80)[1]),
                   180, 360, fill=None, outline=white, width=lw)
        line(0.33, 0.57, 0.58, 0.45, w=lw)
        circle(0.50, 0.56, 0.045, fill=cyan, w=1)
        for y in (0.24, 0.16):
            line(0.08, y, 0.20, y, fill=(220, 252, 255, 160), w=max(3, lw - 2))
    elif glyph == "terminal":
        line(0.32, 0.36, 0.45, 0.49)
        line(0.45, 0.49, 0.32, 0.62)
        line(0.54, 0.64, 0.70, 0.64)
    elif glyph == "files":
        d.rounded_rectangle((P(0.27, 0.39)[0], P(0.27, 0.39)[1],
                             P(0.73, 0.68)[0], P(0.73, 0.68)[1]),
                            radius=int(s * 0.03), outline=white, width=lw)
        d.polygon([P(0.27, 0.39), P(0.27, 0.31), P(0.44, 0.31), P(0.49, 0.39)],
                  fill=white)
    elif glyph == "browser":
        circle(0.50, 0.50, 0.23, fill=white, w=lw)
        d.ellipse((P(0.38, 0.27)[0], P(0.38, 0.27)[1], P(0.62, 0.73)[0], P(0.62, 0.73)[1]),
                  outline=white, width=max(2, lw - 2))
        line(0.27, 0.50, 0.73, 0.50)
        line(0.30, 0.40, 0.70, 0.40, w=max(2, lw - 2))
        line(0.30, 0.60, 0.70, 0.60, w=max(2, lw - 2))
    elif glyph == "power":
        d.arc((P(0.29, 0.29)[0], P(0.29, 0.29)[1], P(0.71, 0.71)[0], P(0.71, 0.71)[1]),
              300, 240, fill=white, width=lw)
        line(0.50, 0.25, 0.50, 0.49)
    elif glyph == "network":
        for r in (0.10, 0.17, 0.24):
            d.arc((P(0.50 - r, 0.68 - r)[0], P(0.50 - r, 0.68 - r)[1],
                   P(0.50 + r, 0.68 + r)[0], P(0.50 + r, 0.68 + r)[1]),
                  225, 315, fill=white, width=max(3, lw - 1))
        circle(0.50, 0.68, 0.028, fill=cyan, w=1)
    elif glyph == "volume":
        d.polygon([P(0.30, 0.43), P(0.40, 0.43), P(0.52, 0.32), P(0.52, 0.68),
                   P(0.40, 0.58), P(0.30, 0.58)], fill=white)
        d.arc((P(0.46, 0.38)[0], P(0.46, 0.38)[1], P(0.68, 0.62)[0], P(0.68, 0.62)[1]),
              300, 60, fill=cyan, width=max(3, lw - 1))
        d.arc((P(0.42, 0.31)[0], P(0.42, 0.31)[1], P(0.76, 0.69)[0], P(0.76, 0.69)[1]),
              300, 60, fill=white, width=max(2, lw - 2))
    elif glyph == "wine":
        d.polygon([P(0.36, 0.24), P(0.64, 0.24), P(0.61, 0.44), P(0.57, 0.57),
                   P(0.55, 0.71), P(0.45, 0.71), P(0.43, 0.57), P(0.39, 0.44)],
                  outline=white, width=lw)
        line(0.50, 0.24, 0.50, 0.12)
        line(0.42, 0.71, 0.58, 0.71)
        line(0.37, 0.34, 0.63, 0.34, fill=cyan, w=max(3, lw - 2))
    elif glyph == "sound":
        circle(0.42, 0.65, 0.08, fill=white, w=lw)
        line(0.49, 0.65, 0.49, 0.32)
        line(0.49, 0.32, 0.66, 0.27)
        line(0.66, 0.27, 0.66, 0.58)
        circle(0.59, 0.58, 0.065, fill=white, w=lw)
    elif glyph == "animations":
        d.rounded_rectangle((P(0.28, 0.34)[0], P(0.28, 0.34)[1],
                             P(0.58, 0.64)[0], P(0.58, 0.64)[1]),
                            radius=int(s * 0.04), outline=(215, 252, 255, 190), width=max(3, lw - 1))
        d.rounded_rectangle((P(0.42, 0.44)[0], P(0.42, 0.44)[1],
                             P(0.72, 0.74)[0], P(0.72, 0.74)[1]),
                            radius=int(s * 0.04), outline=white, width=lw)
        line(0.63, 0.32, 0.73, 0.32, fill=cyan, w=max(3, lw - 2))
        line(0.73, 0.32, 0.73, 0.42, fill=cyan, w=max(3, lw - 2))
    elif glyph == "wallpaper":
        d.rounded_rectangle((P(0.27, 0.30)[0], P(0.27, 0.30)[1],
                             P(0.73, 0.70)[0], P(0.73, 0.70)[1]),
                            radius=int(s * 0.04), outline=white, width=lw)
        circle(0.40, 0.41, 0.045, fill=cyan, w=1)
        d.polygon([P(0.31, 0.65), P(0.45, 0.48), P(0.53, 0.57), P(0.60, 0.50),
                   P(0.70, 0.65)], fill=white)
    elif glyph == "screenshot":
        d.rounded_rectangle((P(0.27, 0.36)[0], P(0.27, 0.36)[1],
                             P(0.73, 0.72)[0], P(0.73, 0.72)[1]),
                            radius=int(s * 0.05), outline=white, width=lw)
        circle(0.50, 0.54, 0.13, fill=None, w=lw)
        circle(0.50, 0.54, 0.05, fill=cyan, w=1)
        d.rounded_rectangle((P(0.40, 0.27)[0], P(0.40, 0.27)[1],
                             P(0.60, 0.38)[0], P(0.60, 0.38)[1]),
                            radius=int(s * 0.02), fill=white)
    elif glyph == "search":
        circle(0.46, 0.45, 0.17, fill=white, w=lw)
        line(0.59, 0.58, 0.72, 0.71, w=max(4, lw + 1))
    elif glyph == "logo":
        # glossy wave inside the badge
        d.arc((P(0.14, 0.36)[0], P(0.14, 0.36)[1], P(0.86, 0.82)[0], P(0.86, 0.82)[1]),
              195, 345, fill=white, width=max(5, lw + 1))
        d.arc((P(0.06, 0.48)[0], P(0.06, 0.48)[1], P(0.78, 0.94)[0], P(0.78, 0.94)[1]),
              198, 342, fill=(194, 250, 255, 210), width=max(3, lw - 1))
        circle(0.69, 0.38, 0.035, fill=(255, 255, 255, 230), w=1)
    else:
        circle(0.50, 0.50, 0.20, fill=white, w=lw)


def make_icon(glyph: str, size: int = 1024, palette: str = "default") -> Image.Image:
    top, bottom, shadow = ICON_PALETTES[palette]
    S = size * 2
    mask = _squircle_mask(S)
    body = _gradient_square(S, top, bottom)
    # radial glow at the top-left
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
    d = np.sqrt((xx / S - 0.30) ** 2 + (yy / S - 0.22) ** 2)
    glow = np.exp(-(d / 0.45) ** 2)[:, :, None] * 0.22
    arr = np.asarray(body.convert("RGB"), dtype=np.float32) / 255.0
    arr = arr * (1 - glow) + glow * np.array([255, 255, 255]) / 255.0
    body = Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8), "RGB").convert("RGBA")
    body.putalpha(mask)
    # inner rim
    rim = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rim)
    rd.rounded_rectangle((S * 0.006, S * 0.006, S * 0.994, S * 0.994),
                         radius=int(S * 0.233), outline=(255, 255, 255, 70), width=max(2, S // 220))
    body = Image.alpha_composite(body, rim)
    # glass shine
    shine_mask = Image.new("L", (S, S), 0)
    sd = ImageDraw.Draw(shine_mask)
    sd.ellipse((-S * 0.20, -S * 0.55, S * 0.95, S * 0.42), fill=62)
    shine = Image.new("RGBA", (S, S), (255, 255, 255, 255))
    shine.putalpha(shine_mask.filter(ImageFilter.GaussianBlur(S * 0.03)))
    body = Image.alpha_composite(body, Image.composite(shine, Image.new("RGBA", (S, S), (0, 0, 0, 0)), mask))
    # glyph layer with a soft shadow
    glyph_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glyph_layer)
    _draw_glyph(gd, glyph, S)
    shadow_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow_alpha = glyph_layer.split()[3].point(lambda a: int(a * 0.35))
    black = Image.new("RGBA", (S, S), (0, 12, 32, 255))
    black.putalpha(shadow_alpha)
    shadow_layer = Image.alpha_composite(shadow_layer,
                                         black.transform(black.size, Image.Transform.AFFINE,
                                                         (1, 0, 0, 0, 1, S * 0.012)))
    shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(S * 0.012))
    body = Image.alpha_composite(body, shadow_layer)
    body = Image.alpha_composite(body, glyph_layer)
    return body.resize((size, size), Image.LANCZOS)


def make_logo(size=1024) -> Image.Image:
    img = make_icon("logo", size, "default")
    return img


# ---------------------------------------------------------------------------
# Sounds
# ---------------------------------------------------------------------------

SR = 44100


def _note(freq, dur, amp=0.3, attack=0.006, decay=6.0, pan=0.0, shimmer=0.0):
    n = int(SR * dur)
    t = np.arange(n, dtype=np.float32) / SR
    env = np.minimum(t / max(attack, 1e-4), 1.0) * np.exp(-decay * t)
    wave_ = np.zeros(n, dtype=np.float32)
    partials = [(1.0, 1.0), (2.003, 0.34), (3.008, 0.18), (4.12, 0.10), (5.43, 0.055)]
    for ratio, pa in partials:
        wave_ += np.sin(2 * np.pi * freq * ratio * t + 0.4 * ratio) * pa
    if shimmer:
        wave_ += np.sin(2 * np.pi * freq * 7.01 * t) * shimmer * (0.5 + 0.5 * np.sin(2 * np.pi * 13 * t))
    wave_ *= env * amp
    left = wave_ * (1.0 - max(0.0, pan) * 0.35)
    right = wave_ * (1.0 + min(0.0, pan) * 0.35)
    return left, right


def _mix(dest, src, at=0.0, gain=1.0):
    start = int(at * SR)
    n = min(len(src) - start, len(dest)) if start >= 0 else 0
    if n > 0:
        dest[start:start + n] += src[:n] * gain


def _reverb(left, right, wet=0.18):
    # cheap, soft multi-tap water-room reverb
    out_l = left.copy()
    out_r = right.copy()
    taps = [(0.031, 0.42), (0.047, 0.32), (0.071, 0.24), (0.113, 0.18), (0.161, 0.12), (0.229, 0.08)]
    for delay, g in taps:
        d = int(delay * SR)
        out_l[d:] += right[:-d] * g * wet
        out_r[d:] += left[:-d] * g * wet * 0.9
    return out_l, out_r


def _noise_whoosh(dur, amp=0.2, bright=0.5):
    n = int(SR * dur)
    rng = np.random.default_rng(int(dur * 1000) + 3)
    noise = rng.normal(0, 1, n).astype(np.float32)
    # moving average low-pass
    k = max(2, int(80 * (1.0 - bright)))
    kernel = np.ones(k, dtype=np.float32) / k
    smooth = np.convolve(noise, kernel, mode="same")
    t = np.arange(n) / SR
    env = np.sin(np.pi * np.clip(t / dur, 0, 1)) ** 1.6
    return smooth * env * amp


def _write_wav(path: Path, left, right):
    peak = max(1e-6, float(max(np.max(np.abs(left)), np.max(np.abs(right)))))
    gain = min(1.0, 0.72 / peak)
    left = np.clip(left * gain, -1, 1)
    right = np.clip(right * gain, -1, 1)
    data = np.empty((len(left) * 2,), dtype=np.int16)
    data[0::2] = (left * 32767).astype(np.int16)
    data[1::2] = (right * 32767).astype(np.int16)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(data.tobytes())


def make_sounds(out: Path):
    out.mkdir(parents=True, exist_ok=True)
    # startup: rising crystal arpeggio with a water shimmer
    dur = 3.2
    n = int(SR * dur)
    L = np.zeros(n, dtype=np.float32)
    R = np.zeros(n, dtype=np.float32)
    notes = [(523.25, 0.0, 0.16), (659.25, 0.14, 0.14), (783.99, 0.28, 0.13),
             (987.77, 0.42, 0.12), (1174.66, 0.56, 0.10)]
    for i, (f, at, amp) in enumerate(notes):
        l, r = _note(f, 2.6, amp=amp, decay=2.0, pan=(-0.25 + i * 0.13), shimmer=0.02)
        _mix(L, l, at, 1.0)
        _mix(R, r, at + 0.004, 1.0)
    pad_l, pad_r = _note(261.63, 3.1, amp=0.07, decay=1.1, pan=0.0)
    _mix(L, pad_l, 0.0)
    _mix(R, pad_r, 0.01)
    whoosh = _noise_whoosh(1.8, 0.035, 0.7)
    _mix(L, whoosh, 0.1, 0.7)
    _mix(R, whoosh[::-1], 0.1, 0.65)
    # gentle high sparkle
    for i, f in enumerate((2093.0, 2637.0)):
        l, r = _note(f, 1.0, amp=0.022, decay=5.0, pan=0.3 - i * 0.5, shimmer=0.01)
        _mix(L, l, 0.65 + i * 0.18)
        _mix(R, r, 0.66 + i * 0.18)
    L, R = _reverb(L, R, 0.22)
    _write_wav(out / "startup.wav", L, R)

    # click: short glass tick
    L = np.zeros(int(SR * 0.16), dtype=np.float32)
    R = np.zeros_like(L)
    l, r = _note(1567.98, 0.16, amp=0.18, decay=22.0, pan=-0.1, shimmer=0.05)
    _mix(L, l); _mix(R, r)
    nz = _noise_whoosh(0.05, 0.03, 0.9)
    _mix(L, nz, 0.0); _mix(R, nz, 0.002)
    _write_wav(out / "click.wav", L, R)

    # window open: rising two-note aqua blip
    L = np.zeros(int(SR * 0.55), dtype=np.float32)
    R = np.zeros_like(L)
    for i, f in enumerate((740.0, 1108.73)):
        l, r = _note(f, 0.42, amp=0.10, decay=7.0, pan=-0.2 + i * 0.4, shimmer=0.01)
        _mix(L, l, i * 0.055); _mix(R, r, i * 0.055 + 0.003)
    L, R = _reverb(L, R, 0.08)
    _write_wav(out / "window-open.wav", L, R)

    # window close: falling note
    L = np.zeros(int(SR * 0.45), dtype=np.float32)
    R = np.zeros_like(L)
    for i, f in enumerate((880.0, 659.25)):
        l, r = _note(f, 0.36, amp=0.085, decay=8.0, pan=0.15 - i * 0.3, shimmer=0.01)
        _mix(L, l, i * 0.045); _mix(R, r, i * 0.045)
    L, R = _reverb(L, R, 0.07)
    _write_wav(out / "window-close.wav", L, R)

    # notification: soft crystal bell chord
    L = np.zeros(int(SR * 1.3), dtype=np.float32)
    R = np.zeros_like(L)
    for i, f in enumerate((1046.5, 1318.51, 1567.98)):
        l, r = _note(f, 1.25, amp=0.09, decay=3.4, pan=-0.3 + i * 0.3, shimmer=0.008)
        _mix(L, l, i * 0.03); _mix(R, r, i * 0.03 + 0.004)
    L, R = _reverb(L, R, 0.2)
    _write_wav(out / "notify.wav", L, R)

    # error: low, soft water drop (never harsh)
    L = np.zeros(int(SR * 0.8), dtype=np.float32)
    R = np.zeros_like(L)
    for i, f in enumerate((392.0, 349.23)):
        l, r = _note(f, 0.7, amp=0.11, decay=6.0, pan=-0.15 + i * 0.3, shimmer=0.0)
        _mix(L, l, i * 0.12); _mix(R, r, i * 0.12)
    L, R = _reverb(L, R, 0.16)
    _write_wav(out / "error.wav", L, R)

    # turbo: watery whoosh
    n = int(SR * 1.15)
    L = _noise_whoosh(1.15, 0.13, 0.55)
    R = _noise_whoosh(1.15, 0.13, 0.6)[::-1]
    t = np.arange(n) / SR
    L += np.sin(2 * np.pi * (180 + 420 * t) * t) * np.exp(-3.5 * t) * 0.05
    R += np.sin(2 * np.pi * (185 + 430 * t) * t) * np.exp(-3.5 * t) * 0.05
    L, R = _reverb(L, R, 0.24)
    _write_wav(out / "turbo.wav", L, R)

    # login/lock
    L = np.zeros(int(SR * 0.9), dtype=np.float32)
    R = np.zeros_like(L)
    for i, f in enumerate((659.25, 987.77)):
        l, r = _note(f, 0.85, amp=0.10, decay=4.5, pan=-0.2 + i * 0.4, shimmer=0.01)
        _mix(L, l, i * 0.08); _mix(R, r, i * 0.08)
    L, R = _reverb(L, R, 0.18)
    _write_wav(out / "login.wav", L, R)


# ---------------------------------------------------------------------------
# Openbox XBM button masks
# ---------------------------------------------------------------------------

def _xbm(bits, w, h, name):
    rows = []
    for y in range(h):
        value = 0
        for x in range(w):
            if bits[y][x]:
                value |= 1 << (x % 8)
            if x % 8 == 7:
                rows.append(value)
                value = 0
        if w % 8:
            rows.append(value)
    data = ", ".join(f"0x{v:02x}" for v in rows)
    return (f"#define {name}_width {w}\n#define {name}_height {h}\n"
            f"static unsigned char {name}_bits[] = {{\n  {data}\n}};\n")


def _button_bits(kind, state, size=18):
    cx = cy = (size - 1) / 2
    bits = [[False] * size for _ in range(size)]
    if state == "disabled":
        radius = 8.0
        for y in range(size):
            for x in range(size):
                d = math.hypot(x - cx, y - cy)
                if abs(d - radius) < 0.65:
                    bits[y][x] = True
        return bits
    radius = 6.2 if state != "pressed" else 5.4
    if state == "hover":
        radius = 6.6
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - cx, y - cy)
            if d <= radius + 0.35:
                bits[y][x] = True
    # outer halo on hover
    if state == "hover":
        for y in range(size):
            for x in range(size):
                d = math.hypot(x - cx, y - cy)
                if 7.5 <= d <= 8.2:
                    bits[y][x] = True

    def cut(px, py):
        if 0 <= px < size and 0 <= py < size:
            bits[py][px] = False

    if kind == "close":
        for t in range(-4, 5):
            for o in (-1, 0, 1):
                cut(int(round(cx + t)), int(round(cy + t + o)))
                cut(int(round(cx + t)), int(round(cy - t + o)))
    elif kind == "iconify":
        for dx in range(-4, 5):
            for o in (0, 1):
                cut(int(round(cx + dx)), int(round(cy + 4 + o)))
    elif kind in ("max", "max_toggled"):
        def square(ox, oy, half):
            for dx in range(-half, half + 1):
                cut(int(round(cx + ox + dx)), int(round(cy + oy - half)))
                cut(int(round(cx + ox + dx)), int(round(cy + oy + half)))
            for dy in range(-half, half + 1):
                cut(int(round(cx + ox - half)), int(round(cy + oy + dy)))
                cut(int(round(cx + ox + half)), int(round(cy + oy + dy)))
        if kind == "max":
            square(0, 0, 3)
        else:
            square(-1, -1, 2)
            square(1, 1, 2)
    return bits


def make_theme_buttons(out_dir: Path):
    out_dir.mkdir(parents=True, exist_ok=True)
    kinds = {
        "close": ["", "_pressed", "_hover", "_disabled"],
        "iconify": ["", "_pressed", "_hover", "_disabled"],
        "max": ["", "_pressed", "_hover", "_disabled"],
    }
    for kind, states in kinds.items():
        for suffix in states:
            state = suffix.lstrip("_") or "normal"
            bits = _button_bits(kind, "normal" if state == "normal" else state)
            name = f"{kind}{suffix}"
            (out_dir / f"{name}.xbm").write_text(_xbm(bits, 18, 18, name), encoding="utf-8")
    for suffix in ["", "_pressed", "_hover"]:
        state = suffix.lstrip("_") or "normal"
        bits = _button_bits("max_toggled", "normal" if state == "normal" else state)
        name = f"max_toggled{suffix}"
        (out_dir / f"{name}.xbm").write_text(_xbm(bits, 18, 18, name), encoding="utf-8")


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--wallpapers", action="store_true")
    ap.add_argument("--icons", action="store_true")
    ap.add_argument("--sounds", action="store_true")
    ap.add_argument("--theme", action="store_true")
    args = ap.parse_args()
    if not any(vars(args).values()):
        args.all = True

    if args.all or args.wallpapers:
        ASSETS.mkdir(parents=True, exist_ok=True)
        print("wallpaper azure...")
        img = make_wallpaper("azure")
        img.save(ASSETS / "wallpaper.png", optimize=True)
        img.resize((1920, 1080), Image.LANCZOS).save(ASSETS / "wallpaper-1920.jpg", quality=93, optimize=True)
        print("wallpaper midnight...")
        make_wallpaper("midnight").save(ASSETS / "wallpaper-midnight.png", optimize=True)
        print("wallpaper daylight...")
        make_wallpaper("daylight").save(ASSETS / "wallpaper-daylight.png", optimize=True)
        print("logo...")
        make_logo(1024).save(ASSETS / "logo.png", optimize=True)
        make_logo(256).save(ASSETS / "logo-256.png", optimize=True)

    if args.all or args.icons:
        ICON_BASE.mkdir(parents=True, exist_ok=True)
        glyphs = {
            "azure-menu": "menu",
            "azure-control-center": "control",
            "azure-installer": "installer",
            "azure-store": "store",
            "azure-driver": "driver",
            "azure-updater": "updater",
            "azure-turbo": "turbo",
            "azure-terminal": "terminal",
            "azure-files": "files",
            "azure-browser": "browser",
            "azure-settings": "settings",
            "azure-power": "power",
            "azure-network": "network",
            "azure-volume": "volume",
            "azure-wine": "wine",
            "azure-sound": "sound",
            "azure-animations": "animations",
            "azure-wallpaper": "wallpaper",
            "azure-screenshot": "screenshot",
            "azure-search": "search",
            "azureos-logo": "logo",
        }
        for name, glyph in glyphs.items():
            print("icon", name)
            base = make_icon(glyph, 1024, "default")
            for size in (64, 128, 256, 512):
                d = ICON_BASE / f"{size}x{size}" / "apps"
                d.mkdir(parents=True, exist_ok=True)
                base.resize((size, size), Image.LANCZOS).save(d / f"{name}.png", optimize=True)
        # a few aliases so third-party launchers look at home
        aliases = {
            "azure-files": ["system-file-manager", "folder"],
            "azure-terminal": ["utilities-terminal", "terminal"],
            "azure-settings": ["preferences-system"],
            "azure-browser": ["web-browser"],
            "azure-store": ["software-store"],
        }
        for target, names in aliases.items():
            for size in (64, 128, 256, 512):
                src = ICON_BASE / f"{size}x{size}" / "apps" / f"{target}.png"
                for alias in names:
                    dst = src.with_name(f"{alias}.png")
                    if not dst.exists():
                        dst.write_bytes(src.read_bytes())

    if args.all or args.sounds:
        print("sounds...")
        make_sounds(SOUND_BASE)

    if args.all or args.theme:
        print("openbox button masks...")
        for theme in ("Azure", "Azure-Midnight", "Azure-Daylight"):
            make_theme_buttons(THEME_BASE / theme / "openbox-3")
        # copy masks from Azure to variants not generated? they are generated above.

    print("done")


if __name__ == "__main__":
    main()
