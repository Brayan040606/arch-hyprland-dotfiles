#!/usr/bin/env python3
"""
scripts/generate-ascii-wave.py
Orilla oceánica en arte ASCII de alta densidad (384x120 celdas, 1920x1080)
sobre fondo negro (#000000), diseñada para SDDM y hyprlock.

Composición de tres zonas con volumen 3D real:
- Izquierda (agua y olas): océano profundo en azules/cian (#0b2038 -> #48a4c4)
  con contraste negro limpio detrás del reloj y el formulario de login,
  culminando en una cresta espumosa diagonal turbulenta (@ # % 8 0 o x +).
- Transición (arena mojada viva): plano húmedo inclinado hacia el mar en tono
  arena mojada (#4a3a2a, sin brecha negra vacía), recorrido por 2-3 curvas
  finas de resaca / líneas de marea paralelas a la orilla que avanzan y se
  desvanecen en bucle periódico exacto de 10 s, con destellos especulares
  fríos (cian/blanco tenue).
- Derecha (arena seca con relieve 3D): campo de altura de 2 escalas (dunas
  amplias oblicuas + rizos de viento ondulados y rotos por FBM) iluminado por
  gradiente direccional desde arriba-izquierda: crestas cálidas (#bfa070 ->
  #e6c896) con caracteres más densos (: ; = + ~) y caras en sombra/valles en
  ocre muy oscuro (#241a10 -> #3d2c1c) con '.' espaciados o micro-grietas,
  cubriendo toda la derecha hasta x = 1919 con claro volumen de claros/oscuros.

Uso:
    python3 scripts/generate-ascii-wave.py --png dotfiles/.config/hypr/wallpapers/ascii-wave.png
    python3 scripts/generate-ascii-wave.py --mp4 dotfiles/.config/hypr/wallpapers/ascii-wave.mp4
"""

from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import numpy as np  # noqa: E402
from PIL import Image  # noqa: E402

from ascii_render import AsciiRenderer, encode_video, hex_rgb, save_png, smoothstep  # noqa: E402

TAU = 2.0 * math.pi

# Paleta de agua y espuma (izquierda y cresta)
PURE_WHITE = hex_rgb("#ffffff")
ICE = hex_rgb("#daf6fc")
FOAM_CYAN = hex_rgb("#88d7e8")
CYAN = hex_rgb("#48a4c4")
DEEP_CYAN = hex_rgb("#1c5d7e")
ABYSS_BLUE = hex_rgb("#0b2038")
CREAM = hex_rgb("#faebd1")

# Paleta de zona de transición (arena húmeda visible + reflejos fríos + líneas de marea)
WET_SHADOW = hex_rgb("#3b2d20")
WET_BASE = hex_rgb("#4a3a2a")
WET_WARM = hex_rgb("#6c553f")
WET_SHEEN = hex_rgb("#9ecae0")
WET_TIDE = hex_rgb("#d6eef8")
WET_SPEC = hex_rgb("#f0faff")

# Paleta de arena seca con relieve 3D por gradiente direccional
SAND_VALLEY = hex_rgb("#281c11")
SAND_SHADE = hex_rgb("#44311f")
SAND_MID = hex_rgb("#826645")
SAND_WARM = hex_rgb("#bfa070")
SAND_CREST = hex_rgb("#e6c896")


def fbm_noise(
    rows: int,
    cols: int,
    rng: np.random.Generator,
    octaves: tuple[tuple[int, float], ...],
    aspect_x: float = 1.78,
    stretch_x: float = 1.0,
) -> np.ndarray:
    """Ruido fractal FBM normalizado aproximadamente en [-1, 1]."""
    acc = np.zeros((rows, cols), np.float32)
    for sy, wt in octaves:
        gh = max(2, sy)
        gw = max(2, int(round(sy * aspect_x / stretch_x)))
        g = rng.random((gh, gw), dtype=np.float32)
        img = Image.fromarray((g * 255.0).astype(np.uint8), "L").resize((cols, rows), Image.BICUBIC)
        acc += wt * (np.asarray(img, dtype=np.float32) / 255.0)
    acc = (acc - float(acc.mean())) / (float(acc.std()) + 1e-6)
    return np.clip(acc * 0.56, -1.7, 1.7).astype(np.float32)


def warp_field(arr: np.ndarray, wx: np.ndarray, wy: np.ndarray) -> np.ndarray:
    """Domain warping rápido en rejilla (rows, cols) con muestreo bilineal."""
    h, w = arr.shape
    xs = np.arange(w, dtype=np.float32)[None, :] + wx * w
    ys = np.arange(h, dtype=np.float32)[:, None] + wy * h
    xf = np.clip(xs, 0.0, w - 1.001)
    yf = np.clip(ys, 0.0, h - 1.001)
    x0 = xf.astype(np.int32)
    y0 = yf.astype(np.int32)
    fx = xf - x0
    fy = yf - y0
    return (
        arr[y0, x0] * (1 - fx) * (1 - fy)
        + arr[y0, x0 + 1] * fx * (1 - fy)
        + arr[y0 + 1, x0] * (1 - fx) * fy
        + arr[y0 + 1, x0 + 1] * fx * fy
    )


class Wave:
    def __init__(self, r: AsciiRenderer, seed: int = 47) -> None:
        self.r = r
        rows, cols = r.rows, r.cols
        rng = np.random.default_rng(seed)

        xs = (np.arange(cols, dtype=np.float32) + 0.5) / cols
        ys = (np.arange(rows, dtype=np.float32) + 0.5) / rows
        self.X, self.Y = np.meshgrid(xs, ys)
        X, Y = self.X, self.Y

        # Ruido FBM en pares ortogonales (a*cos + b*sin -> bucle periódico exacto)
        oct_turb = ((4, 0.34), (9, 0.25), (19, 0.19), (39, 0.13), (78, 0.09))
        oct_fine = ((8, 0.30), (17, 0.26), (35, 0.22), (72, 0.14), (118, 0.08))
        oct_fold = ((5, 0.38), (11, 0.28), (23, 0.20), (49, 0.14))

        self.nw_x_a = fbm_noise(rows, cols, rng, oct_turb)
        self.nw_x_b = fbm_noise(rows, cols, rng, oct_turb)
        self.nw_y_a = fbm_noise(rows, cols, rng, oct_turb)
        self.nw_y_b = fbm_noise(rows, cols, rng, oct_turb)

        self.nt_a = fbm_noise(rows, cols, rng, oct_fine)
        self.nt_b = fbm_noise(rows, cols, rng, oct_fine)

        # Ruido estirado para pliegues y estelas de agua fría
        self.nf_a = fbm_noise(rows, cols, rng, oct_fold, stretch_x=3.8)
        self.nf_b = fbm_noise(rows, cols, rng, oct_fold, stretch_x=3.8)

        # ====================================================================
        # CAMPO DE ALTURA DE 2 ESCALAS PARA LA ARENA (ESTÁTICO -> 0 COSTE EXTRA)
        # ====================================================================
        # 1) Macro-relieve: 2-3 dunas / bancos amplios y suaves oblicuos a la orilla
        oct_dune_warp = ((2, 0.56), (4, 0.30), (8, 0.14))
        oct_dune_body = ((2, 0.52), (5, 0.32), (10, 0.16))
        dune_warp = fbm_noise(rows, cols, rng, oct_dune_warp, stretch_x=1.2)
        dune_body = fbm_noise(rows, cols, rng, oct_dune_body, stretch_x=1.15)

        u_dune = X * 1.25 + Y * 0.48
        dune_ridges = (
            np.sin(u_dune * 17.5 + 1.85 * dune_warp + 0.2)
            + 0.24 * np.sin(u_dune * 35.0 + 3.0 * dune_warp - 0.5)
        )
        h_macro = (0.68 * dune_ridges + 0.32 * np.tanh(dune_body * 1.15)).astype(np.float32)

        # 2) Micro-relieve: rizos de viento (sand ripples) ondulados y ligeramente rotos por FBM
        oct_rip_warp = ((4, 0.48), (9, 0.34), (19, 0.18))
        oct_rip_break = ((8, 0.46), (17, 0.34), (35, 0.20))
        oct_rip_mask = ((3, 0.52), (7, 0.32), (15, 0.16))
        rip_warp = fbm_noise(rows, cols, rng, oct_rip_warp, stretch_x=1.15)
        rip_break = fbm_noise(rows, cols, rng, oct_rip_break, stretch_x=1.2)
        rip_mask = fbm_noise(rows, cols, rng, oct_rip_mask, stretch_x=1.1)

        # Frecuencia calibrada a escala de celdas ASCII (~22-30 celdas por rizo)
        rip_phase = X * 74.0 + Y * 26.0 + 5.2 * rip_warp + 2.0 * rip_break
        rip_wave = np.sin(rip_phase) + 0.28 * np.sin(2.0 * rip_phase - 0.65)
        rip_presence = (0.28 + 0.72 * smoothstep(-0.65, 0.60, rip_mask)) * (0.45 + 0.55 * smoothstep(-0.7, 0.6, h_macro))
        h_micro = (rip_wave * rip_presence).astype(np.float32)

        # 3) Sombreado direccional por gradiente (luz desde arriba-izquierda, coherente con la espuma)
        gx_m = np.gradient(h_macro, axis=1) / float(r.cell_w)
        gy_m = np.gradient(h_macro, axis=0) / float(r.cell_h)
        gx_r = np.gradient(h_micro, axis=1) / float(r.cell_w)
        gy_r = np.gradient(h_micro, axis=0) / float(r.cell_h)

        # Pendientes calibradas: dunas suaves continuas + rizos de viento bien marcados sobre laderas
        nx_raw = -(115.0 * gx_m + 27.0 * gx_r)
        ny_raw = -(115.0 * gy_m + 27.0 * gy_r)
        nz_raw = np.ones_like(nx_raw, dtype=np.float32)
        inv_len = 1.0 / np.sqrt(nx_raw * nx_raw + ny_raw * ny_raw + nz_raw * nz_raw + 1e-6)
        nx, ny, nz = nx_raw * inv_len, ny_raw * inv_len, nz_raw * inv_len

        # Luz direccional arriba-izquierda con altura moderada para que las sombras tengan cuerpo sin ser agujeros negros
        lx, ly, lz = -0.68, -0.44, 0.58
        l_norm = math.sqrt(lx * lx + ly * ly + lz * lz)
        lx, ly, lz = lx / l_norm, ly / l_norm, lz / l_norm

        ndotl = np.clip(nx * lx + ny * ly + nz * lz, 0.0, 1.0)
        ao_macro = 0.52 + 0.48 * smoothstep(-1.15, 0.85, h_macro)
        crest_boost = smoothstep(0.18, 0.95, h_macro) * smoothstep(0.42, 0.88, ndotl) * 0.20

        # Iluminación final: contraste 3D fuerte con valles ocre muy oscuro ('.' sutiles) sin cortes vacíos
        raw_lit = np.clip(ndotl * ao_macro + crest_boost, 0.0, 1.0)
        self.sand_lit = np.clip(0.05 + 0.95 * (smoothstep(0.05, 0.91, raw_lit) ** 1.05), 0.0, 1.0).astype(np.float32)
        self.sand_ripple_hi = np.clip(0.5 + 0.5 * (-gx_r * lx - gy_r * ly) * 26.0, 0.0, 1.0).astype(np.float32)

        # Micro-grano fino de arena
        oct_grain = ((24, 0.45), (56, 0.35), (112, 0.20))
        self.sand_grain = np.clip(fbm_noise(rows, cols, rng, oct_grain) * 0.5 + 0.5, 0.0, 1.0).astype(np.float32)

        # Espina dorsal diagonal de la orilla rompiendo:
        # arriba-centro (x ~ 0.58, y=0.0) -> abajo-izquierda (x ~ 0.23, y=1.0)
        self.base_spine = (
            0.585
            - 0.335 * (Y ** 1.08)
            - 0.046 * np.sin(Y * 4.4 + 0.35)
            - 0.024 * np.sin(Y * 10.2 + 1.2)
            - 0.034 * np.exp(-(((Y - 0.18) / 0.13) ** 2))
        ).astype(np.float32)

        # Protuberancias orgánicas de espuma rompiendo hacia la izquierda
        bursts = [
            (0.06, 0.055, 0.058),
            (0.19, 0.042, 0.084),
            (0.32, 0.060, 0.044),
            (0.45, 0.038, 0.078),
            (0.58, 0.055, 0.056),
            (0.74, 0.048, 0.064),
            (0.89, 0.052, 0.046),
        ]
        burst_prof = np.zeros((rows, 1), np.float32)
        for yc, yw, ya in bursts:
            burst_prof -= ya * np.exp(-(((ys[:, None] - yc) / yw) ** 2))
        self.burst_prof = burst_prof

        # Campos deterministas por celda para textura granular orgánica y destellos
        self.rand1 = rng.random((rows, cols), dtype=np.float32)
        self.rand2 = rng.random((rows, cols), dtype=np.float32)
        self.rand3 = rng.random((rows, cols), dtype=np.float32)
        self.rand4 = rng.random((rows, cols), dtype=np.float32)
        self.tw_ph = rng.uniform(0.0, TAU, (rows, cols)).astype(np.float32)
        self.tw_fr = rng.integers(1, 4, (rows, cols)).astype(np.float32)

        # Partículas de spray/salpicaduras finas arrancadas de la cresta hacia el agua oscura
        n_spray = 880
        self.sp_y0 = rng.uniform(0.02, 0.96, n_spray).astype(np.float32)
        sp_bx = (
            0.585
            - 0.335 * (self.sp_y0 ** 1.08)
            - 0.046 * np.sin(self.sp_y0 * 4.4 + 0.35)
            - 0.024 * np.sin(self.sp_y0 * 10.2 + 1.2)
            - 0.034 * np.exp(-(((self.sp_y0 - 0.18) / 0.13) ** 2))
        )
        self.sp_x0 = (sp_bx - rng.uniform(-0.015, 0.06, n_spray)).astype(np.float32)
        far_mask = rng.random(n_spray) < 0.28
        self.sp_vx = -np.where(far_mask, rng.uniform(0.11, 0.30, n_spray), rng.uniform(0.03, 0.13, n_spray)).astype(np.float32)
        self.sp_vy = -rng.uniform(-0.01, 0.075, n_spray).astype(np.float32)
        self.sp_off = rng.uniform(0.0, 1.0, n_spray).astype(np.float32)
        self.sp_cyc = rng.integers(1, 3, n_spray).astype(np.float32)
        self.sp_br = rng.uniform(0.40, 0.94, n_spray).astype(np.float32)
        self.sp_is_star = rng.random(n_spray) < 0.18

    def frame(self, t: float = 0.0) -> np.ndarray:
        ph = TAU * t
        cp, sp = math.cos(ph), math.sin(ph)
        X, Y = self.X, self.Y
        rows, cols = self.r.rows, self.r.cols
        ci = self.r.char_to_idx

        # Domain warping doble: produce espuma rota, volutas y pliegues de agua reales
        wpx = (self.nw_x_a * cp + self.nw_x_b * sp) * 0.038
        wpy = (self.nw_y_a * cp + self.nw_y_b * sp) * 0.044
        turb_raw = self.nt_a * cp + self.nt_b * sp
        turb = warp_field(turb_raw, wpx, wpy)
        turb2 = warp_field(self.nw_x_a * sp - self.nw_y_b * cp, -wpx * 0.62, wpy * 0.62)
        fold_raw = self.nf_a * cp + self.nf_b * sp
        folds = warp_field(fold_raw, wpx * 0.52, wpy * 0.42)

        # Avance y retroceso periódico de la ola sobre la playa (resaca / swash)
        swash_arg = ph - Y * 1.45
        swash = 0.022 * np.sin(swash_arg) + 0.006 * np.sin(2.0 * swash_arg - 0.55)
        swash_lag = 0.022 * np.sin(swash_arg - 0.95) + 0.006 * np.sin(2.0 * (swash_arg - 0.95) - 0.55)
        recede_band = np.maximum(0.0, swash_lag - swash)

        # Cresta turbulenta y asimétrica
        spine_x = (
            self.base_spine
            + swash
            + self.burst_prof * np.clip(0.55 + 0.60 * turb2, 0.18, 1.40)
            + 0.042 * turb
            + 0.017 * np.sin(Y * 24.0 - ph + 3.8 * turb2)
        )
        dx = X - spine_x  # < 0: océano/agua | ~0: cresta/espuma | > 0: arena mojada -> dunas secas

        # Línea suave de costa (sin los estallidos bruscos de la cresta) para trazar las curvas de marea
        smooth_shore = self.base_spine + 0.55 * swash + 0.018 * turb2 + 0.010 * np.sin(Y * 12.0 - ph)
        d_coast = X - smooth_shore

        # --- Lienzo negro puro #000000 --------------------------------------
        glyph = np.zeros((rows, cols), np.int32)
        rgb = np.zeros((rows, cols, 3), dtype=np.float32)
        lum_map = np.zeros((rows, cols), dtype=np.float32)

        # ====================================================================
        # 1. AGUA Y OLAS EN SOMBRA FRÍA (lado izquierdo, azules/cian profundos)
        # ====================================================================
        wake_reach = 0.12 + 0.31 * (Y ** 1.08)
        dist_left = np.maximum(-dx, 0.0)
        wake_env = np.exp(-((dist_left / wake_reach) ** 1.32)) * smoothstep(-0.46, -0.008, dx)

        fold_wave = np.sin(Y * 68.0 - X * 24.0 + 4.5 * folds - ph) * 0.5 + 0.5
        fold_shadow = smoothstep(0.16, 0.86, fold_wave * 0.65 + (folds * 0.5 + 0.5) * 0.52)
        trough_cut = smoothstep(-0.18, 0.35, folds)
        wake_lum = wake_env * (0.15 + 0.68 * fold_shadow) * (0.38 + 0.62 * trough_cut)

        # Preservar contraste negro limpio detrás del reloj, campos login y botones inf-izq
        top_left_ui = 1.0 - 0.84 * smoothstep(0.35, 0.11, X) * smoothstep(0.56, 0.08, Y)
        bot_left_ui = 1.0 - 0.70 * smoothstep(0.27, 0.06, X) * smoothstep(0.76, 0.96, Y)
        wake_lum *= top_left_ui * bot_left_ui

        under_lip = np.exp(-(((dx + 0.036) / 0.030) ** 2)) * np.clip(-turb2, 0.0, 1.0)
        wake_lum *= (1.0 - 0.54 * under_lip)

        in_wake = (dx < 0.012) & (wake_lum > 0.088)
        wl_j = np.clip(wake_lum + (self.rand1 - 0.5) * 0.15, 0.0, 1.0)
        w_glyph = np.where(
            wl_j > 0.62, ci["o"],
            np.where(wl_j > 0.50, ci["x"],
                     np.where(wl_j > 0.38, ci["+"],
                              np.where(wl_j > 0.27, ci["~"],
                                       np.where(wl_j > 0.18, ci[":"],
                                                np.where(wl_j > 0.12, ci[","], ci["."]))))),
        )
        wt = np.clip(wake_lum * 1.25 + 0.22 * np.exp(-((dx / 0.062) ** 2)), 0.0, 1.0)[..., None]
        w_col = ABYSS_BLUE * (1.0 - wt) + DEEP_CYAN * np.clip(wt * 1.5, 0.0, 1.0)
        w_mid = smoothstep(0.24, 0.72, wake_lum)[..., None]
        w_col = w_col * (1.0 - w_mid) + CYAN * w_mid
        w_hi = smoothstep(0.56, 0.90, wake_lum)[..., None]
        w_col = w_col * (1.0 - 0.65 * w_hi) + FOAM_CYAN * (0.65 * w_hi)
        w_col *= (0.48 + 0.68 * (wake_lum ** 0.78))[..., None]

        wake_keep = in_wake & ((wake_lum > 0.28) | (self.rand2 < wake_lum * 2.6))
        glyph = np.where(wake_keep, w_glyph, glyph)
        rgb = np.where(wake_keep[..., None], w_col, rgb)
        lum_map = np.where(wake_keep, wake_lum, lum_map)

        # ====================================================================
        # 2. ARENA DERECHA: TRANSICIÓN HÚMEDA CON 2-3 CURVAS DE MAREA -> DUNAS 3D
        # ====================================================================
        dist_r = np.maximum(dx, 0.0)
        on_beach = dx >= -0.008
        tw = 0.5 + 0.5 * np.sin(self.tw_fr * ph + self.tw_ph)

        # Franja generosa de orilla húmeda donde corren las 2-3 curvas de resaca
        wet_width = (
            0.165
            + 0.020 * np.sin(Y * 5.8 + 0.4)
            + 0.018 * turb2
            + 0.80 * recede_band
        )
        wet_width = np.clip(wet_width, 0.115, 0.245)

        # Transición orgánica (0 = arena mojada junto a la espuma, 1 = dunas secas 3D)
        dry_t = smoothstep(wet_width * 0.65, wet_width * 1.25, np.maximum(d_coast, 0.0))
        wet_t = 1.0 - dry_t

        # --- 2A. Arena seca con volumen 3D por gradiente direccional ---
        sl = self.sand_lit
        # Color: valles/sombras ocre muy oscuro (#241a10 -> #3d2c1c) -> medios -> crestas (#bfa070 -> #e6c896)
        t_sh = smoothstep(0.05, 0.30, sl)[..., None]
        t_md = smoothstep(0.28, 0.62, sl)[..., None]
        t_wm = smoothstep(0.56, 0.82, sl)[..., None]
        t_cr = smoothstep(0.76, 0.96, sl)[..., None]

        d_sand_col = SAND_VALLEY * (1.0 - t_sh) + SAND_SHADE * t_sh
        d_sand_col = d_sand_col * (1.0 - t_md) + SAND_MID * t_md
        d_sand_col = d_sand_col * (1.0 - t_wm) + SAND_WARM * t_wm
        d_sand_col = d_sand_col * (1.0 - 0.84 * t_cr) + SAND_CREST * (0.84 * t_cr)
        d_sand_col *= (0.86 + 0.24 * self.rand4 + 0.08 * self.sand_grain)[..., None]

        # Rampa ASCII guiada por iluminación 3D:
        # Crestas iluminadas -> : ; = + ~ | Laderas medias -> , : ; - | Sombras/valles -> . espaciados o vacío
        sj = np.clip(sl + (self.rand1 - 0.5) * 0.20, 0.0, 1.0)
        dry_glyph = np.where(
            sj > 0.84,
            np.where(self.rand3 > 0.56, ci["+"], np.where(self.rand3 > 0.24, ci["="], ci["~"])),
            np.where(
                sj > 0.66,
                np.where(self.rand3 > 0.58, ci["~"], np.where(self.rand3 > 0.26, ci["="], ci[";"])),
                np.where(
                    sj > 0.48,
                    np.where(self.rand3 > 0.52, ci[";"], ci[":"]),
                    np.where(
                        sj > 0.30,
                        np.where(self.rand3 > 0.50, ci[":"], np.where(self.rand3 > 0.24, ci["-"], ci[","])),
                        np.where(sj > 0.16, ci[","], ci["."]),
                    ),
                ),
            ),
        )

        # Densidad esculpida por relieve: valles oscuros con '.' sutiles y aire (sin vacíos gigantes),
        # crestas bien pobladas con claro volumen hasta x = 1919
        dry_prob = np.where(
            sl < 0.16,
            0.28 + 1.45 * sl,            # valles sombreados: '.' espaciados sobre ocre muy oscuro
            0.50 + 0.48 * (sl ** 0.78),  # laderas y crestas iluminadas (0.50 -> 0.98)
        )

        # --- 2B. Zona de transición: arena mojada brillante (#4a3a2a) + 3 curvas finas de marea ---
        # 3 curvas finas paralelas a la orilla que avanzan y se desvanecen suavemente en 10 s
        tide_val = np.zeros((rows, cols), dtype=np.float32)
        tide_fresh = np.zeros((rows, cols), dtype=np.float32)
        for k in range(3):
            u = (t + k / 3.0) % 1.0
            reach_k = wet_width * (0.94 + 0.08 * math.sin(k * 2.09))
            if u < 0.64:
                prog = math.sin(0.5 * math.pi * (u / 0.64)) ** 0.82
            else:
                prog = 1.0 - 0.18 * ((u - 0.64) / 0.36)
            # Curva orgánica paralela al contorno de la ola (con suave ondulación viajera en Y)
            r_pos = 0.024 + reach_k * prog + 0.011 * np.sin(Y * 9.0 + k * 2.09 - ph) + 0.008 * turb2
            # Envolvente temporal exacta (0 en u=0 y u=1 -> bucle 100% continuo)
            env_k = float(smoothstep(0.0, 0.12, u) * smoothstep(1.0, 0.26, u))
            # Ancho fino y nítido (~14-22 px = 3-4 celdas) para leerse claramente como curva de marea
            width_k = 0.0085 + 0.0045 * u
            curve_k = np.exp(-(((d_coast - r_pos) / width_k) ** 2))
            lace_mod = 0.68 + 0.32 * smoothstep(-0.55, 0.50, turb * 0.75 + turb2 * 0.45)
            tide_val = np.maximum(tide_val, curve_k * env_k * lace_mod)
            # Película brillante de agua recién extendida detrás de cada línea de marea
            behind_k = smoothstep(r_pos + 0.010, r_pos - 0.048, d_coast) * env_k * 0.85
            tide_fresh = np.maximum(tide_fresh, behind_k)

        # Superficie de arena húmeda visible (#4a3a2a -> #6c553f) suavizada por la resaca (sin brecha negra)
        wet_plane = np.clip(0.54 + 0.24 * sl + 0.22 * tide_fresh + 0.08 * self.sand_grain, 0.36, 1.0)
        w_sand_col = WET_SHADOW * (1.0 - wet_plane[..., None]) + WET_BASE * wet_plane[..., None]
        w_hi_m = smoothstep(0.36, 0.90, wet_plane)[..., None]
        w_sand_col = w_sand_col * (1.0 - 0.64 * w_hi_m) + WET_WARM * (0.64 * w_hi_m)

        # Brillo especular frío de película húmeda (cian/blanco tenue sobre arena mojada)
        sheen_wave = 0.5 + 0.5 * np.sin(Y * 22.0 - X * 20.0 + 2.6 * turb2 + 1.5 * folds - ph)
        sheen_mask = (
            wet_t
            * (0.42 + 0.58 * tide_fresh)
            * np.exp(-((np.maximum(d_coast, 0.0) / (wet_width * 0.96 + 1e-4)) ** 1.28))
            * smoothstep(0.18, 0.80, sheen_wave * 0.56 + (turb * 0.5 + 0.5) * 0.44)
        )
        sheen_mix = np.clip(sheen_mask * 0.66, 0.0, 0.72)[..., None]
        w_sand_col = w_sand_col * (1.0 - sheen_mix) + WET_SHEEN * sheen_mix

        # Curvas finas de resaca / marea bien delineadas (sin competir con la espuma principal)
        tide_m = np.clip(tide_val * smoothstep(wet_width * 1.24, wet_width * 0.82, d_coast) * 1.18, 0.0, 1.0)
        w_sand_col = w_sand_col * (1.0 - 0.86 * tide_m[..., None]) + WET_TIDE * (0.86 * tide_m[..., None])

        # Glifos de arena mojada y curvas de marea
        wj = np.clip(wet_plane + (self.rand1 - 0.5) * 0.18, 0.0, 1.0)
        wet_glyph = np.where(
            tide_m > 0.28,
            np.where(
                tide_m > 0.62,
                np.where(self.rand3 > 0.48, ci["~"], np.where(self.rand3 > 0.22, ci["="], ci["+"])),
                np.where(self.rand3 > 0.48, ci["-"], ci[":"]),
            ),
            np.where(
                sheen_mask > 0.36,
                np.where(self.rand3 > 0.52, ci["~"], np.where(self.rand3 > 0.22, ci[":"], ci["-"])),
                np.where(
                    wj > 0.68, ci[";"],
                    np.where(wj > 0.50, ci[":"],
                             np.where(wj > 0.36, ci[","], ci["."])),
                ),
            ),
        )

        # Mezcla orgánica entre arena mojada (con sus curvas de marea) y dunas 3D de arena seca
        beach_col = w_sand_col * wet_t[..., None] + d_sand_col * dry_t[..., None]
        # Respetar siempre la visibilidad de las curvas de marea hasta su borde exterior
        tide_overlay = np.clip(tide_m * (1.0 - 0.55 * dry_t), 0.0, 1.0)
        beach_col = beach_col * (1.0 - 0.78 * tide_overlay[..., None]) + WET_TIDE * (0.78 * tide_overlay[..., None])
        beach_glyph = np.where((tide_overlay > 0.26) | (self.rand4 >= dry_t), wet_glyph, dry_glyph)

        # Destellos especulares fríos sutiles sobre la arena recién mojada y las curvas de resaca
        wet_glint = (
            on_beach
            & (wet_t > 0.18)
            & ((sheen_mask > 0.24) | (tide_overlay > 0.30))
            & (self.rand3 > (0.962 - 0.032 * tide_overlay))
        )
        beach_glyph = np.where(
            wet_glint,
            np.where(self.rand1 > 0.56, ci["*"], np.where(self.rand1 > 0.26, ci["+"], ci["~"])),
            beach_glyph,
        )
        beach_col = np.where(
            wet_glint[..., None],
            WET_SPEC * (0.74 + 0.26 * tw)[..., None],
            beach_col,
        )

        # Cobertura alta en arena mojada (superficie brillante continua, cero brecha oscura)
        wet_prob = np.clip(0.84 + 0.14 * wet_plane + 0.20 * tide_overlay + 0.12 * sheen_mask, 0.0, 0.99)
        beach_prob = wet_prob * wet_t + dry_prob * dry_t
        show_beach = on_beach & (wet_glint | (tide_overlay > 0.24) | (self.rand2 < beach_prob))

        # Bloom suave: crestas de dunas sobrias frente a la espuma blanca; curvas de marea y reflejos húmedos nítidos
        beach_glow_lum = (
            (0.06 + 0.30 * (sl ** 1.35)) * dry_t
            + (0.20 + 0.36 * sheen_mask) * wet_t
            + 0.46 * tide_overlay
        )
        beach_glow_lum = np.where(wet_glint, 0.86, np.clip(beach_glow_lum, 0.0, 0.92))

        glyph = np.where(show_beach, beach_glyph, glyph)
        rgb = np.where(show_beach[..., None], beach_col, rgb)
        lum_map = np.where(show_beach, beach_glow_lum, lum_map)

        # ====================================================================
        # 3. CRESTA TURBULENTA Y ESPUMA DIAGONAL (@ # % 8 0 o x +)
        # ====================================================================
        crest_w = (0.018 + 0.031 * np.clip(turb2 + 0.55, 0.0, 1.35)) * (1.14 - 0.18 * Y)
        cdist = np.abs(dx - 0.007 * turb2 - 0.005 * turb) / crest_w
        foam_body = np.exp(-(cdist ** 1.90)) * (0.88 + 0.48 * np.clip(turb + 0.42, 0.0, 1.4))

        shred = smoothstep(-0.34, 0.56, turb * 0.96 + turb2 * 0.64)
        cavities = (turb < -0.24) & (self.rand3 < 0.70)
        foam_lum = np.clip(foam_body * (0.34 + 0.94 * shred), 0.0, 1.0)
        foam_lum = np.clip(
            foam_lum + 0.18 * np.exp(-((dx / 0.052) ** 2)) * np.clip(-self.burst_prof * 9.0, 0.0, 1.0),
            0.0,
            1.0,
        )

        in_foam = (foam_lum > 0.22) & (dx > -0.16) & (dx < 0.11) & (~cavities)
        fl = np.clip(foam_lum + (self.rand1 - 0.5) * 0.22, 0.0, 1.0)
        foam_g = np.where(
            fl > 0.86, ci["@"],
            np.where(fl > 0.74, ci["#"],
                     np.where(fl > 0.62, ci["%"],
                              np.where(fl > 0.50, ci["8"],
                                       np.where(fl > 0.39, ci["0"],
                                                np.where(fl > 0.30, ci["o"],
                                                         np.where(fl > 0.22, ci["x"], ci["+"])))))),
        )

        right_w = smoothstep(-0.006, 0.048, dx)[..., None]
        left_c = smoothstep(0.010, -0.040, dx)[..., None]
        peak_w = smoothstep(0.60, 0.92, foam_lum)[..., None]
        foam_col = (ICE * 0.72 + FOAM_CYAN * 0.28) * (1.0 - right_w) + CREAM * right_w
        foam_col = foam_col * (1.0 - 0.70 * left_c) + (CYAN * 0.45 + FOAM_CYAN * 0.55) * (0.70 * left_c)
        foam_col = foam_col * (1.0 - 0.78 * peak_w) + PURE_WHITE * (0.78 * peak_w)
        foam_col *= (0.64 + 0.50 * (foam_lum ** 0.70))[..., None]

        foam_keep = in_foam & ((foam_lum > 0.46) | (self.rand2 < foam_lum * 1.75))
        glyph = np.where(foam_keep, foam_g, glyph)
        rgb = np.where(foam_keep[..., None], foam_col, rgb)
        lum_map = np.where(foam_keep, foam_lum, lum_map)

        # Encaje fino de espuma delgada lamiendo la arena mojada al borde derecho de la cresta
        lace = (
            (dx > 0.012)
            & (dx < 0.072)
            & (turb2 > 0.22)
            & (np.exp(-(((dx - 0.032) / 0.024) ** 2)) * (0.5 + 0.5 * turb) > 0.32)
            & (self.rand2 > 0.44)
        )
        lace_g = np.where(self.rand1 > 0.65, ci["o"], np.where(self.rand1 > 0.35, ci["+"], ci["~"]))
        glyph = np.where(lace, lace_g, glyph)
        rgb = np.where(lace[..., None], (CREAM * 0.60 + ICE * 0.40) * 0.90, rgb)
        lum_map = np.where(lace, 0.74, lum_map)

        # Fragmentos/penachos de espuma desprendidos hacia el agua izquierda
        tuft = (
            (dx > -0.14)
            & (dx < 0.02)
            & (turb2 > 0.58)
            & (turb > 0.24)
            & (self.rand2 > 0.36)
        )
        tg = np.where(self.rand1 > 0.65, ci["#"], np.where(self.rand1 > 0.35, ci["0"], ci["%"]))
        glyph = np.where(tuft, tg, glyph)
        rgb = np.where(tuft[..., None], (PURE_WHITE * 0.48 + ICE * 0.52) * 0.94, rgb)
        lum_map = np.where(tuft, 0.86, lum_map)

        # ====================================================================
        # 4. SALPICADURAS FINAS Y BRISA (. , *) SOBRE EL AGUA IZQUIERDA
        # ====================================================================
        life = (t * self.sp_cyc + self.sp_off) % 1.0
        env = np.sin(math.pi * life) ** 2
        px = ((self.sp_x0 + self.sp_vx * life) * cols).astype(np.int32)
        py = ((self.sp_y0 + self.sp_vy * life) * rows).astype(np.int32)
        ok = (px >= 0) & (px < cols) & (py >= 0) & (py < rows) & (env > 0.14)
        for xi, yi, ev, br, is_st in zip(
            px[ok], py[ok], env[ok], self.sp_br[ok], self.sp_is_star[ok]
        ):
            if xi < int(cols * 0.24) and yi < int(rows * 0.42):
                continue
            val = float(ev * br)
            if val > lum_map[yi, xi] * 1.12:
                lum_map[yi, xi] = max(lum_map[yi, xi], val * 0.86)
                glyph[yi, xi] = ci["*"] if (is_st and val > 0.48) else (ci[","] if val > 0.42 else ci["."])
                cp_col = ICE * 0.68 + CYAN * 0.32
                rgb[yi, xi] = np.clip(cp_col * (0.48 + 0.60 * val), 0.0, 255.0)

        # Garantizar negro puro #000000 en celdas vacías
        rgb = np.where((glyph == 0)[..., None], 0.0, rgb)
        glow = rgb * (np.clip(lum_map, 0.0, 1.0) ** 1.65)[..., None]
        return self.r.compose(glyph, rgb, glow)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--png", type=Path, help="Guardar imagen fija 1920x1080")
    ap.add_argument("--mp4", type=Path, help="Guardar video en bucle perfecto")
    ap.add_argument("--t", type=float, default=0.0)
    ap.add_argument("--fps", type=int, default=30)
    ap.add_argument("--duration", type=float, default=10.0)
    ap.add_argument("--crf", type=int, default=18)
    ap.add_argument("--seed", type=int, default=47)
    args = ap.parse_args()
    if not args.png and not args.mp4:
        ap.error("Indica --png y/o --mp4")

    # Incluye ;, - y = para el relieve direccional 3D de arena y curvas de resaca
    r = AsciiRenderer(
        1920,
        1080,
        cell_w=5,
        cell_h=9,
        font_size=8.5,
        bloom=0.52,
        ramp=[" ", ".", ",", ":", "~", "+", "x", "o", "0", "8", "%", "#", "@"],
        extra_chars=[";", "-", "=", "*"],
        stroke_gain=1.28,
        bloom_radii=(1.3, 4.2, 11.0),
        bloom_weights=(0.30, 0.44, 0.26),
    )
    print(f"Fuente: {r.font_path} | Rejilla: {r.cols}x{r.rows} celdas")
    w = Wave(r, seed=args.seed)
    if args.png:
        save_png(w.frame(args.t), args.png)
        print(f"PNG: {args.png}")
    if args.mp4:
        encode_video(w.frame, args.mp4, r.width, r.height, args.fps, int(round(args.fps * args.duration)), args.crf)


if __name__ == "__main__":
    main()
