#!/usr/bin/env python3
"""
Generador de fondo de pantalla animado en bucle infinito con estética de arte ASCII denso.

Genera un video MP4 (1920x1080, 30 fps, 12 s por defecto) en bucle matemáticamente
perfecto sobre fondo negro puro (#000000), usando caracteres monoespaciados
(# % 8 0 o x + * .) con luz cálida (blanco, crema y ámbar/dorado suave) frente a
sombras frías (cian y azul oscuro), ondas atmosféricas, reflejos en agua, parpadeo
sutil y partículas a la deriva.

Requisitos:
    pacman/yay: ffmpeg, python-pillow, python-numpy, ttf-jetbrains-mono-nerd

Uso:
    python3 scripts/generate-ascii-wallpaper.py
    python3 scripts/generate-ascii-wallpaper.py --preview /tmp/preview.png
"""

from __future__ import annotations

import argparse
import math
import os
import shutil
import subprocess
import sys
from pathlib import Path

try:
    import numpy as np
    from PIL import Image, ImageDraw, ImageFont
except ImportError as exc:
    sys.stderr.write(
        f"Error: falta dependencia de Python ({exc.name}).\n"
        "Instálalas en Arch con:\n"
        "  sudo pacman -S --needed python-pillow python-numpy\n"
    )
    sys.exit(1)


# Paleta de caracteres solicitada (de menor a mayor densidad visual)
CHAR_RAMP = [" ", ".", "*", "+", "x", "o", "0", "8", "%", "#"]

# Candidatos de fuente monoespaciada (prioriza JetBrainsMono Nerd Font Mono)
FONT_CANDIDATES = [
    "/usr/share/fonts/TTF/JetBrainsMonoNerdFontMono-Medium.ttf",
    "/usr/share/fonts/TTF/JetBrainsMonoNerdFontMono-SemiBold.ttf",
    "/usr/share/fonts/TTF/JetBrainsMonoNerdFontMono-Regular.ttf",
    "/usr/share/fonts/TTF/JetBrainsMonoNLNerdFontMono-Medium.ttf",
    "/usr/share/fonts/TTF/JetBrainsMonoNLNerdFontMono-Regular.ttf",
    "/usr/share/fonts/TTF/DejaVuSansMono-Bold.ttf",
    "/usr/share/fonts/TTF/DejaVuSansMono.ttf",
]


def find_monospace_font(explicit_font: str | None) -> str:
    if explicit_font:
        if Path(explicit_font).is_file():
            return explicit_font
        raise FileNotFoundError(f"Fuente no encontrada: {explicit_font}")
    for candidate in FONT_CANDIDATES:
        if Path(candidate).is_file():
            return candidate
    raise FileNotFoundError(
        "No se encontró una fuente monoespaciada compatible. "
        "Pasa --font /ruta/a/fuente.ttf"
    )


def build_glyph_atlas(
    font_path: str, cell_w: int, cell_h: int, font_size: int
) -> np.ndarray:
    """Pre-renderiza cada carácter de CHAR_RAMP como máscara alfa float32 [0, 1]."""
    font = ImageFont.truetype(font_path, font_size)
    atlas = np.zeros((len(CHAR_RAMP), cell_h, cell_w), dtype=np.float32)

    for idx, ch in enumerate(CHAR_RAMP):
        if ch == " ":
            continue
        img = Image.new("L", (cell_w, cell_h), 0)
        draw = ImageDraw.Draw(img)
        bbox = draw.textbbox((0, 0), ch, font=font)
        gw = bbox[2] - bbox[0]
        gh = bbox[3] - bbox[1]
        ox = (cell_w - gw) / 2.0 - bbox[0]
        oy = (cell_h - gh) / 2.0 - bbox[1]
        draw.text((ox, oy), ch, fill=255, font=font)
        # Curva suave para mantener trazos nítidos sobre #000000 sin halos sucios
        arr = np.asarray(img, dtype=np.float32) / 255.0
        atlas[idx] = np.clip(arr**0.88, 0.0, 1.0)

    return atlas


def smoothstep(edge0: float | np.ndarray, edge1: float | np.ndarray, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / (edge1 - edge0 + 1e-8), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def lerp_color(c0: tuple[float, float, float], c1: tuple[float, float, float], t: np.ndarray) -> np.ndarray:
    t_c = np.clip(t, 0.0, 1.0)[..., None]
    a = np.array(c0, dtype=np.float32)
    b = np.array(c1, dtype=np.float32)
    return a + (b - a) * t_c


class AsciiAtmosphereScene:
    """Escena atmosférica en ASCII denso con bucle temporal exacto [0, 2*pi)."""

    def __init__(self, cols: int, rows: int, seed: int = 42) -> None:
        self.cols = cols
        self.rows = rows
        self.aspect = 16.0 / 9.0

        # Coordenadas normalizadas del centro de cada celda
        xs = (np.arange(cols, dtype=np.float32) + 0.5) / cols
        ys = (np.arange(rows, dtype=np.float32) + 0.5) / rows
        self.X, self.Y = np.meshgrid(xs, ys)  # (rows, cols)

        # Posición de la fuente de luz cálida (sol/luna atmosférica sobre el valle)
        self.sun_x = 0.62
        self.sun_y = 0.33
        self.horizon = 0.675

        # Distancia con corrección de relación de aspecto al foco de luz
        dx = (self.X - self.sun_x) * self.aspect
        dy = self.Y - self.sun_y
        self.sun_dist = np.sqrt(dx * dx + dy * dy)
        self.sun_angle = np.arctan2(dy, dx)

        # Generador determinista para textura por celda, estrellas y partículas
        rng = np.random.default_rng(seed)

        # Fase y frecuencia entera de parpadeo sutil por celda (bucle exacto)
        self.cell_phase = rng.uniform(0.0, 2.0 * np.pi, size=(rows, cols)).astype(np.float32)
        self.cell_freq = rng.choice(np.array([1.0, 2.0, 3.0], dtype=np.float32), size=(rows, cols))
        self.cell_jitter = rng.uniform(-1.0, 1.0, size=(rows, cols)).astype(np.float32)

        # Campo estelar sutil en el cielo superior
        star_rand = rng.random((rows, cols))
        self.star_mask = (star_rand > 0.962).astype(np.float32) * smoothstep(0.55, 0.04, self.Y)
        self.star_strength = rng.uniform(0.45, 1.0, size=(rows, cols)).astype(np.float32)
        self.star_warmth = rng.uniform(0.10, 0.85, size=(rows, cols)).astype(np.float32)

        # Perfiles de 3 capas de montañas (siluetas alpinas dramáticas con valle luminoso)
        x1 = xs
        # Capa lejana (cordillera alta envuelta en bruma cian/ámbar)
        self.far_ridge = (
            0.575
            - 0.170 * np.exp(-((x1 - 0.13) / 0.12) ** 2)
            - 0.155 * np.exp(-((x1 - 0.35) / 0.11) ** 2)
            - 0.095 * np.exp(-((x1 - 0.50) / 0.08) ** 2)
            - 0.165 * np.exp(-((x1 - 0.85) / 0.13) ** 2)
            - 0.095 * np.exp(-((x1 - 0.96) / 0.07) ** 2)
            + 0.022 * np.sin(x1 * 21.0 + 0.4)
            + 0.012 * np.sin(x1 * 47.0 + 1.9)
            + 0.005 * np.cos(x1 * 89.0)
        ).astype(np.float32)

        # Capa media (picos escarpados oscuros enmarcando el valle bajo el astro en x ~ 0.62)
        self.mid_ridge = (
            0.660
            - 0.210 * np.exp(-((x1 - 0.21) / 0.12) ** 2)
            - 0.115 * np.exp(-((x1 - 0.40) / 0.085) ** 2)
            - 0.195 * np.exp(-((x1 - 0.81) / 0.11) ** 2)
            - 0.120 * np.exp(-((x1 - 0.95) / 0.08) ** 2)
            + 0.018 * np.sin(x1 * 29.0 + 2.2)
            + 0.010 * np.sin(x1 * 61.0 + 0.5)
            + 0.004 * np.cos(x1 * 113.0)
        ).astype(np.float32)

        # Primer plano: silueta oscura limpia de promontorios en los extremos inferiores
        self.fg_ridge = (
            1.020
            - 0.310 * np.exp(-((x1 - 0.00) / 0.20) ** 2)
            - 0.120 * np.exp(-((x1 - 0.15) / 0.09) ** 2)
            - 0.270 * np.exp(-((x1 - 1.00) / 0.15) ** 2)
            + 0.010 * np.sin(x1 * 37.0 + 1.1)
            + 0.005 * np.sin(x1 * 77.0)
        ).astype(np.float32)

        # Partículas en bucle exacto (lluvia de luz cálida y brisa fría cian)
        n_particles = 190
        self.p_x0 = rng.uniform(0.0, float(cols), size=n_particles).astype(np.float32)
        self.p_y0 = rng.uniform(0.0, float(rows), size=n_particles).astype(np.float32)
        self.p_is_warm = rng.random(size=n_particles) < 0.56
        self.p_life_offset = rng.uniform(0.0, 1.0, size=n_particles).astype(np.float32)
        self.p_cycles = rng.choice(np.array([1.0, 2.0], dtype=np.float32), size=n_particles)
        self.p_vx = np.where(
            self.p_is_warm,
            rng.uniform(-20.0, -7.0, size=n_particles),
            rng.uniform(10.0, 26.0, size=n_particles),
        ).astype(np.float32)
        self.p_vy = np.where(
            self.p_is_warm,
            rng.uniform(7.0, 18.0, size=n_particles),
            rng.uniform(-2.5, 3.5, size=n_particles),
        ).astype(np.float32)
        self.p_sway_amp = rng.uniform(0.6, 2.0, size=n_particles).astype(np.float32)
        self.p_sway_phase = rng.uniform(0.0, 2.0 * np.pi, size=n_particles).astype(np.float32)
        self.p_glyph = np.where(
            self.p_is_warm,
            rng.choice(np.array([1, 2, 3, 4], dtype=np.int32), size=n_particles),  # . * + x
            rng.choice(np.array([1, 2, 3], dtype=np.int32), size=n_particles),     # . * +
        )
        self.p_brightness = rng.uniform(0.55, 1.0, size=n_particles).astype(np.float32)

    def render_grid(self, t_norm: float) -> tuple[np.ndarray, np.ndarray]:
        """
        Evalúa la escena en el instante normalizado t_norm in [0, 1).
        Devuelve:
            glyph_idx: (rows, cols) int32 en [0, len(CHAR_RAMP)-1]
            rgb:       (rows, cols, 3) float32 en [0, 255]
        """
        phase = 2.0 * math.pi * t_norm
        X, Y = self.X, self.Y

        # ------------------------------------------------------------------
        # 1. CIELO ATMOSFÉRICO DENSO: SOMBRAS FRÍAS CIAN/AZUL + ASTRO CÁLIDO
        # ------------------------------------------------------------------
        sun_pulse = 1.0 + 0.035 * math.sin(phase) + 0.015 * math.cos(2.0 * phase)
        dist = self.sun_dist / sun_pulse

        # Astro compacto y nítido (núcleo blanco puro -> crema -> aura dorada)
        sun_core = np.exp(-((dist / 0.058) ** 3.2))
        sun_inner = np.exp(-((dist / 0.155) ** 1.7))
        sun_outer = np.exp(-((dist / 0.36) ** 1.35))

        # Rayos crepusculares suaves en bucle perfecto
        rays_wave = (
            0.52 * np.sin(self.sun_angle * 8.0 + phase)
            + 0.32 * np.sin(self.sun_angle * 14.0 - 2.0 * phase + 1.0)
            + 0.16 * np.cos(self.sun_angle * 21.0 + phase)
        )
        rays = (
            (np.clip(rays_wave * 0.5 + 0.5, 0.0, 1.0) ** 2.4)
            * np.exp(-dist * 1.9)
            * smoothstep(0.04, 0.11, dist)
            * smoothstep(self.horizon + 0.03, self.horizon - 0.12, Y)
        )

        # Bandas de nubes / niebla atmosférica densas en todo el cielo
        cloud_w1 = np.sin(X * 7.0 + phase + 1.5 * np.sin(Y * 6.5 - phase))
        cloud_w2 = np.sin(X * 15.0 - 2.0 * phase + Y * 10.5)
        cloud_w3 = np.cos(X * 25.0 + phase - Y * 16.0)
        clouds = (0.50 * cloud_w1 + 0.32 * cloud_w2 + 0.18 * cloud_w3) * 0.5 + 0.5
        cloud_band = (
            smoothstep(0.02, 0.20, Y)
            * smoothstep(self.horizon + 0.02, 0.42, Y)
            * smoothstep(0.22, 0.82, clouds)
        )

        # Base fría cian/azul nocturna bien poblada para que destaquen las siluetas
        horizon_haze = np.exp(-(((self.horizon - Y) / 0.24) ** 2))
        sky_cool = (
            0.16 * smoothstep(0.0, 0.55, Y)
            + 0.36 * horizon_haze
            + 0.32 * cloud_band
            + 0.09 * (0.5 + 0.5 * np.sin(X * 9.0 - phase + Y * 12.0)) * smoothstep(0.10, 0.65, Y)
        )
        sky_cool = np.clip(sky_cool, 0.0, 0.78)

        # Componente cálida concentrada alrededor del astro, rayos y nubes iluminadas
        sky_warm = np.clip(
            1.35 * sun_core
            + 0.78 * sun_inner
            + 0.34 * sun_outer
            + 0.34 * rays
            + 0.36 * cloud_band * sun_outer
            + 0.22 * horizon_haze * np.exp(-(((X - self.sun_x) / 0.34) ** 2)),
            0.0,
            1.35,
        )

        # Estrellas sutiles en el firmamento oscuro
        star_twinkle = 0.52 + 0.48 * np.sin(self.cell_freq * phase + self.cell_phase)
        stars = self.star_mask * self.star_strength * star_twinkle * (1.0 - np.clip(sun_inner * 1.6, 0.0, 1.0))

        lum = np.clip(np.maximum(sky_cool * 0.76, sky_warm * 0.92) + 0.18 * sky_cool * sky_warm + stars * 0.72, 0.0, 1.0)
        warmth = np.clip(
            (sky_warm * 1.15 + stars * self.star_warmth * 0.35) / (sky_warm + sky_cool * 0.95 + 0.14),
            0.0,
            1.0,
        )

        # ------------------------------------------------------------------
        # 2. SILUETAS DE MONTAÑAS EN 3 CAPAS CON CONTRALUZ CÁLIDO Y SOMBRA FRÍA
        # ------------------------------------------------------------------
        far_y = self.far_ridge[None, :]
        mid_y = self.mid_ridge[None, :]
        fg_y = self.fg_ridge[None, :]

        # --- Capa lejana (bruma azul/cian luminosa con perfil suave dorado) ---
        in_far = (Y >= far_y) & (Y < self.horizon)
        far_depth = np.clip((Y - far_y) / 0.16, 0.0, 1.0)
        far_rim = np.exp(-((np.maximum(Y - far_y, 0.0) / 0.013) ** 2))
        far_tex = 0.5 + 0.5 * np.sin(X * 58.0 + Y * 38.0 + 0.35 * np.sin(phase + X * 8.0))
        far_sun_face = np.exp(-(((X - self.sun_x) / 0.36) ** 2))
        far_lum = (
            0.26 * (1.0 - 0.58 * far_depth)
            + 0.07 * far_tex * (1.0 - 0.4 * far_depth)
            + 0.50 * far_rim * (0.30 + 0.70 * far_sun_face)
        )
        far_warm = np.clip(0.10 * far_sun_face + 0.80 * far_rim * (0.25 + 0.75 * far_sun_face), 0.0, 0.92)
        lum = np.where(in_far, far_lum, lum)
        warmth = np.where(in_far, far_warm, warmth)

        # --- Capa media (silueta oscura recortada con fuerte contraluz cálido en la cresta) ---
        in_mid = (Y >= mid_y) & (Y < self.horizon)
        mid_depth = np.clip((Y - mid_y) / 0.17, 0.0, 1.0)
        mid_rim = np.exp(-((np.maximum(Y - mid_y, 0.0) / 0.013) ** 2))
        mid_tex = 0.5 + 0.5 * np.sin(X * 82.0 - Y * 52.0 + 0.3 * np.cos(phase + Y * 11.0))
        mid_sun_face = np.exp(-(((X - self.sun_x) / 0.42) ** 2))
        valley_mist = np.exp(-(((self.horizon - Y) / 0.045) ** 2)) * (
            0.55 + 0.45 * np.sin(X * 14.0 - phase)
        )
        mid_lum = (
            0.095 * (1.0 - 0.72 * mid_depth)
            + 0.045 * mid_tex * (1.0 - 0.55 * mid_depth)
            + 0.78 * mid_rim * (0.26 + 0.74 * mid_sun_face)
            + 0.28 * valley_mist
        )
        mid_warm = np.clip(
            0.92 * mid_rim * (0.22 + 0.78 * mid_sun_face) + 0.48 * valley_mist * mid_sun_face,
            0.0,
            0.98,
        )
        lum = np.where(in_mid, mid_lum, lum)
        warmth = np.where(in_mid, mid_warm, warmth)

        # --- Primer plano: promontorios oscuros con borde sutil de contraluz ---
        in_fg = Y >= fg_y
        fg_rim = np.exp(-((np.maximum(Y - fg_y, 0.0) / 0.012) ** 2))
        fg_sun_rim = fg_rim * (
            smoothstep(0.02, 0.22, X) * smoothstep(0.36, 0.14, X)
            + 0.85 * smoothstep(0.84, 0.96, X)
        )
        fg_shadow_tex = 0.055 * (0.5 + 0.5 * np.sin(X * 92.0 + Y * 64.0)) * smoothstep(1.0, 0.72, Y)
        fg_lum = fg_shadow_tex + 0.62 * fg_sun_rim
        fg_warm = np.clip(0.88 * fg_sun_rim, 0.0, 0.95)

        # ------------------------------------------------------------------
        # 3. AGUA / LAGO NOCTURNO CON ONDAS CIAN Y REFLEJO CÁLIDO CENTELLEANTE
        # ------------------------------------------------------------------
        in_water = (Y >= self.horizon) & (~in_fg)
        wy = np.clip((Y - self.horizon) / (1.0 - self.horizon + 1e-6), 0.0, 1.0)
        w_persp = np.log1p(wy * 13.0)

        ripple1 = np.sin(w_persp * 17.0 - 2.0 * phase + np.sin(X * 10.0 + phase))
        ripple2 = np.sin(w_persp * 31.0 + phase + X * 18.0)
        ripple3 = np.cos(X * 26.0 - phase + w_persp * 8.5)
        ripples = 0.52 * ripple1 + 0.30 * ripple2 + 0.18 * ripple3

        # Columna de reflejo dorado/crema fracturada por las olas (más continua cerca del horizonte)
        refl_width = 0.052 + 0.145 * (wy**0.92)
        x_wobble = 0.016 * (0.20 + wy) * ripples
        refl_dx = (X - self.sun_x + x_wobble) / refl_width
        refl_col = np.exp(-(refl_dx * refl_dx) * 1.45)

        crest = smoothstep(-0.28, 0.80, ripples)
        shimmer = refl_col * (0.44 + 0.68 * crest) * (1.0 - 0.22 * wy)

        # Ondas frías cian/azul profundo extendiéndose de lado a lado del lago
        wave_bands = smoothstep(-0.35, 0.85, ripple1 * 0.65 + ripple3 * 0.35)
        cool_water = (
            (0.20 + 0.32 * wave_bands)
            * (1.0 - 0.24 * wy)
            * (0.62 + 0.38 * np.exp(-(((X - 0.52) / 0.75) ** 2)))
        )
        horizon_glow = np.exp(-((wy / 0.055) ** 2)) * (
            0.34 + 0.54 * np.exp(-(((X - self.sun_x) / 0.36) ** 2))
        )

        water_lum = np.clip(np.maximum(cool_water, shimmer * 0.96) + 0.26 * horizon_glow + 0.14 * cool_water * shimmer, 0.0, 1.0)
        water_warm = np.clip(
            (shimmer * 1.38 + horizon_glow * 0.52 * np.exp(-(((X - self.sun_x) / 0.36) ** 2)))
            / (water_lum + 0.14),
            0.0,
            1.0,
        )

        lum = np.where(in_water, water_lum, lum)
        warmth = np.where(in_water, water_warm, warmth)

        # Primer plano (promontorios oscuros) encima del lago
        lum = np.where(in_fg, fg_lum, lum)
        warmth = np.where(in_fg, fg_warm, warmth)

        # ------------------------------------------------------------------
        # 4. VIÑETA MUY SUAVE + PARPADEO ASCII SUTIL
        # ------------------------------------------------------------------
        vx = (X - 0.52) / 0.82
        vy = (Y - 0.50) / 0.78
        vignette = 1.0 - 0.22 * np.clip(vx * vx + vy * vy, 0.0, 1.35)
        vignette = np.clip(vignette, 0.55, 1.0)
        lum = np.clip(lum * vignette, 0.0, 1.0)

        # Parpadeo orgánico por celda
        flicker = np.sin(self.cell_freq * phase + self.cell_phase)
        lum_flickered = np.clip(
            lum + 0.045 * flicker * smoothstep(0.06, 0.32, lum) + 0.018 * self.cell_jitter * lum,
            0.0,
            1.0,
        )

        # Mapeo a índice de carácter en CHAR_RAMP (0 = ' ', 9 = '#')
        n_chars = len(CHAR_RAMP)
        glyph_idx = np.clip(np.floor((lum_flickered**0.92) * (n_chars - 0.001)).astype(np.int32), 0, n_chars - 1)
        # Negro puro #000000 en los bolsillos más profundos de silueta
        glyph_idx = np.where(lum_flickered < 0.045, 0, glyph_idx)

        # ------------------------------------------------------------------
        # 5. PALETA DE COLOR: LUZ CÁLIDA (BLANCO/CREMA/ÁMBAR) VS SOMBRAS FRÍAS (CIAN/AZUL)
        # ------------------------------------------------------------------
        # Rampa fría con presencia clara y atmosférica sobre #000000
        cool_dark = lerp_color((14.0, 44.0, 74.0), (34.0, 96.0, 134.0), smoothstep(0.04, 0.36, lum_flickered))
        cool_mid = lerp_color((34.0, 96.0, 134.0), (104.0, 192.0, 214.0), smoothstep(0.32, 0.78, lum_flickered))
        cool_rgb = np.where((lum_flickered < 0.34)[..., None], cool_dark, cool_mid)

        # Rampa cálida (ámbar profundo -> dorado suave -> crema -> blanco cálido)
        warm_low = lerp_color((156.0, 88.0, 38.0), (235.0, 174.0, 86.0), smoothstep(0.10, 0.48, lum_flickered))
        warm_mid = lerp_color((235.0, 174.0, 86.0), (251.0, 234.0, 196.0), smoothstep(0.46, 0.78, lum_flickered))
        warm_hi = lerp_color((251.0, 234.0, 196.0), (255.0, 253.0, 246.0), smoothstep(0.76, 0.96, lum_flickered))

        warm_rgb = np.where((lum_flickered < 0.46)[..., None], warm_low, warm_mid)
        warm_rgb = np.where((lum_flickered >= 0.77)[..., None], warm_hi, warm_rgb)

        # Transición nítida de contraste cálido vs frío
        w_blend = smoothstep(0.24, 0.76, warmth)[..., None]
        rgb = cool_rgb * (1.0 - w_blend) + warm_rgb * w_blend

        # Ganancia equilibrada para mantener legibilidad sobre negro puro
        intensity_gain = (0.58 + 0.48 * (lum_flickered**0.62))[..., None]
        rgb = np.clip(rgb * intensity_gain, 0.0, 255.0)

        # ------------------------------------------------------------------
        # 6. PARTÍCULAS DE CARACTERES (LLUVIA DE LUZ Y BRISA EN BUCLE EXACTO)
        # ------------------------------------------------------------------
        life = (t_norm * self.p_cycles + self.p_life_offset) % 1.0
        # Envolvente suave sin^2(pi * life): entra y sale en 0 -> bucle perfecto sin saltos
        env = np.sin(math.pi * life) ** 2
        px = (
            self.p_x0
            + self.p_vx * life
            + self.p_sway_amp * np.sin(2.0 * math.pi * life + self.p_sway_phase)
        ) % self.cols
        py = (self.p_y0 + self.p_vy * life) % self.rows

        cols_i = px.astype(np.int32)
        rows_i = py.astype(np.int32)

        for i in range(len(cols_i)):
            e = float(env[i]) * float(self.p_brightness[i])
            if e < 0.22:
                continue
            r = int(rows_i[i])
            c = int(cols_i[i])
            # No tapar el núcleo más intenso del astro
            if lum_flickered[r, c] > 0.82:
                continue

            if self.p_is_warm[i]:
                # Partícula de lluvia de luz: crema / dorado suave
                p_col = np.array(
                    [
                        238.0 + 17.0 * e,
                        192.0 + 50.0 * e,
                        112.0 + 96.0 * e,
                    ],
                    dtype=np.float32,
                ) * (0.45 + 0.55 * e)
                p_glyph = int(self.p_glyph[i]) if e > 0.52 else max(1, int(self.p_glyph[i]) - 1)
            else:
                # Partícula de brisa fría: cian pálido translúcido
                p_col = np.array(
                    [
                        52.0 + 58.0 * e,
                        126.0 + 68.0 * e,
                        156.0 + 62.0 * e,
                    ],
                    dtype=np.float32,
                ) * (0.38 + 0.52 * e)
                p_glyph = int(self.p_glyph[i]) if e > 0.55 else 1

            # Combinar respetando el fondo existente si es más brillante
            if e > 0.42 or glyph_idx[r, c] <= 1:
                glyph_idx[r, c] = max(glyph_idx[r, c], p_glyph)
                rgb[r, c] = np.clip(rgb[r, c] * 0.25 + p_col, 0.0, 255.0)

        # Celdas vacías estrictamente en negro puro #000000
        rgb = np.where((glyph_idx == 0)[..., None], 0.0, rgb)

        return glyph_idx, rgb


def composite_frame(
    glyph_idx: np.ndarray, rgb: np.ndarray, atlas: np.ndarray
) -> np.ndarray:
    """Compone el frame completo (H, W, 3) uint8 en un único paso vectorizado."""
    # masks: (rows, cols, cell_h, cell_w)
    masks = atlas[glyph_idx]
    # frame: (rows, cols, cell_h, cell_w, 3)
    frame = masks[..., None] * rgb[:, :, None, None, :]
    rows, cols, ch, cw, _ = frame.shape
    return (
        frame.transpose(0, 2, 1, 3, 4)
        .reshape(rows * ch, cols * cw, 3)
        .clip(0.0, 255.0)
        .astype(np.uint8)
    )


def parse_args() -> argparse.Namespace:
    repo_root = Path(__file__).resolve().parent.parent
    default_out = repo_root / "dotfiles" / ".config" / "hypr" / "wallpapers" / "ascii-atmosphere.mp4"

    parser = argparse.ArgumentParser(
        description="Genera un video MP4 en bucle perfecto con arte ASCII denso atmosférico."
    )
    parser.add_argument("--output", "-o", type=Path, default=default_out, help="Ruta del MP4 de salida.")
    parser.add_argument("--width", type=int, default=1920, help="Ancho en píxeles (múltiplo de cell-w).")
    parser.add_argument("--height", type=int, default=1080, help="Alto en píxeles (múltiplo de cell-h).")
    parser.add_argument("--cell-w", type=int, default=10, help="Ancho de celda ASCII en píxeles.")
    parser.add_argument("--cell-h", type=int, default=18, help="Alto de celda ASCII en píxeles.")
    parser.add_argument("--font-size", type=int, default=16, help="Tamaño de fuente en puntos/píxeles.")
    parser.add_argument("--font", type=str, default=None, help="Ruta opcional a archivo .ttf monoespaciado.")
    parser.add_argument("--fps", type=int, default=30, help="Fotogramas por segundo.")
    parser.add_argument("--duration", type=float, default=12.0, help="Duración del bucle en segundos.")
    parser.add_argument("--crf", type=int, default=16, help="Calidad H.264 CRF (menor = mejor calidad).")
    parser.add_argument("--seed", type=int, default=42, help="Semilla determinista de la escena.")
    parser.add_argument(
        "--preview",
        type=Path,
        default=None,
        help="Si se indica, guarda un PNG de vista previa (frame 0) y termina sin codificar el MP4.",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()

    if args.width % args.cell_w != 0 or args.height % args.cell_h != 0:
        raise ValueError(
            f"La resolución {args.width}x{args.height} debe ser divisible por la celda {args.cell_w}x{args.cell_h}."
        )

    cols = args.width // args.cell_w
    rows = args.height // args.cell_h
    total_frames = int(round(args.fps * args.duration))

    font_path = find_monospace_font(args.font)
    print(f"Fuente: {font_path}")
    print(f"Rejilla ASCII: {cols}x{rows} celdas ({args.width}x{args.height} px) | {args.fps} fps x {args.duration}s = {total_frames} frames")

    atlas = build_glyph_atlas(font_path, args.cell_w, args.cell_h, args.font_size)
    scene = AsciiAtmosphereScene(cols=cols, rows=rows, seed=args.seed)

    if args.preview is not None:
        args.preview.parent.mkdir(parents=True, exist_ok=True)
        glyph_idx, rgb = scene.render_grid(0.0)
        frame = composite_frame(glyph_idx, rgb, atlas)
        Image.fromarray(frame, mode="RGB").save(args.preview)
        print(f"Vista previa guardada en: {args.preview}")
        return

    if not shutil.which("ffmpeg"):
        raise RuntimeError("No se encontró 'ffmpeg' en PATH.")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    tmp_output = args.output.with_suffix(".tmp.mp4")

    ffmpeg_cmd = [
        "ffmpeg",
        "-y",
        "-hide_banner",
        "-loglevel", "error",
        "-f", "rawvideo",
        "-vcodec", "rawvideo",
        "-pix_fmt", "rgb24",
        "-s", f"{args.width}x{args.height}",
        "-r", str(args.fps),
        "-i", "-",
        "-an",
        "-c:v", "libx264",
        "-preset", "medium",
        "-crf", str(args.crf),
        "-pix_fmt", "yuv420p",
        "-g", str(args.fps * 2),
        "-movflags", "+faststart",
        str(tmp_output),
    ]

    proc = subprocess.Popen(ffmpeg_cmd, stdin=subprocess.PIPE)
    assert proc.stdin is not None

    try:
        for i in range(total_frames):
            t_norm = i / total_frames
            glyph_idx, rgb = scene.render_grid(t_norm)
            frame = composite_frame(glyph_idx, rgb, atlas)
            proc.stdin.write(frame.tobytes())
            if (i + 1) % 60 == 0 or (i + 1) == total_frames:
                pct = 100.0 * (i + 1) / total_frames
                print(f"  Renderizado {i + 1}/{total_frames} ({pct:.0f}%)", flush=True)
        proc.stdin.close()
        ret = proc.wait()
        if ret != 0:
            raise RuntimeError(f"ffmpeg terminó con código {ret}")
        os.replace(tmp_output, args.output)
    except Exception:
        if proc.poll() is None:
            proc.kill()
        if tmp_output.exists():
            tmp_output.unlink()
        raise

    size_mb = args.output.stat().st_size / (1024 * 1024)
    print(f"Video generado correctamente: {args.output} ({size_mb:.2f} MiB)")


if __name__ == "__main__":
    main()
