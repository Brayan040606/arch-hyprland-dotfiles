#!/usr/bin/env python3
"""
scripts/generate-ascii-wave.py
Ola oceánica dramática y turbulenta rompiendo en diagonal en arte ASCII de alta
densidad (384x120 celdas, 1920x1080) sobre negro puro (#000000).

- Contraste dramático: cielo superior izquierdo y hueco inferior derecho en
  #000000 puro frente a la cresta espumosa iluminada en blanco/crema/hielo.
- Cresta orgánica y asimétrica esculpida con domain warping (doble capa FBM):
  espuma rota, volutas desprendidas y salpicaduras finas (. , *).
- Lomo y pliegues de agua en sombra cian/azul oscuro (~ + x o) frente a la
  cara iluminada cálida (blanco -> crema -> ámbar -> bronce -> #000000) con
  pliegues oscuros que dan volumen real.
- Rampa fina solicitada: @ # % 8 0 o x + ~ : . (más , y * para brisa/brillos).
- Animación periódica exacta en t ∈ [0, 1) para PNG (hyprlock) o MP4 (SDDM).

Uso:
    python3 scripts/generate-ascii-wave.py --png dotfiles/.config/hypr/wallpapers/ascii-wave.png
    python3 scripts/generate-ascii-wave.py --mp4 /ruta/ascii-wave.mp4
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

# Paleta de alto contraste sobre #000000
PURE_WHITE = hex_rgb("#ffffff")
ICE = hex_rgb("#daf6fc")
FOAM_CYAN = hex_rgb("#88d7e8")
CYAN = hex_rgb("#48a4c4")
DEEP_CYAN = hex_rgb("#1c5d7e")
ABYSS_BLUE = hex_rgb("#0c243d")

CREAM = hex_rgb("#faebd1")
GOLD = hex_rgb("#f0c27d")
AMBER = hex_rgb("#d99247")
BRONZE = hex_rgb("#7e4a23")
UMBER = hex_rgb("#3d2212")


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

        # Ruido FBM en pares ortogonales (a*cos + b*sin -> bucle exacto)
        oct_turb = ((4, 0.34), (9, 0.25), (19, 0.19), (39, 0.13), (78, 0.09))
        oct_fine = ((8, 0.30), (17, 0.26), (35, 0.22), (72, 0.14), (118, 0.08))
        oct_fold = ((5, 0.38), (11, 0.28), (23, 0.20), (49, 0.14))

        self.nw_x_a = fbm_noise(rows, cols, rng, oct_turb)
        self.nw_x_b = fbm_noise(rows, cols, rng, oct_turb)
        self.nw_y_a = fbm_noise(rows, cols, rng, oct_turb)
        self.nw_y_b = fbm_noise(rows, cols, rng, oct_turb)

        self.nt_a = fbm_noise(rows, cols, rng, oct_fine)
        self.nt_b = fbm_noise(rows, cols, rng, oct_fine)

        # Ruido estirado horizontalmente para pliegues y estelas de agua fría
        self.nf_a = fbm_noise(rows, cols, rng, oct_fold, stretch_x=3.8)
        self.nf_b = fbm_noise(rows, cols, rng, oct_fold, stretch_x=3.8)

        # Espina dorsal asimétrica de la ola rompiendo (NO recta ni simétrica)
        # Sube desde abajo-izquierda (x ~ 0.19, y=1.0) hacia arriba-centro-derecha (x ~ 0.63, y=0.0)
        self.base_spine = (
            0.615
            - 0.365 * (Y ** 1.12)
            - 0.055 * np.sin(Y * 4.4 + 0.35)
            - 0.032 * np.sin(Y * 10.5 + 1.2)
            - 0.045 * np.exp(-(((Y - 0.18) / 0.13) ** 2))  # saliente superior dramático
        ).astype(np.float32)

        # Protuberancias irregulares de espuma rompiendo hacia la izquierda (estallidos asimétricos)
        bursts = [
            (0.06, 0.055, 0.075),
            (0.19, 0.042, 0.105),
            (0.32, 0.060, 0.052),
            (0.45, 0.038, 0.095),
            (0.58, 0.055, 0.068),
            (0.74, 0.048, 0.078),
            (0.89, 0.052, 0.055),
        ]
        burst_prof = np.zeros((rows, 1), np.float32)
        for yc, yw, ya in bursts:
            burst_prof -= ya * np.exp(-(((ys[:, None] - yc) / yw) ** 2))
        self.burst_prof = burst_prof

        # Contorno cóncavo derecho que abre el hueco oscuro inferior derecho (#000000 puro)
        self.right_edge = (
            1.02
            - 0.38 * (np.clip((Y - 0.12) / 0.88, 0.0, 1.0) ** 1.65)
            + 0.065 * np.sin(Y * 5.8 - 0.4)
            - 0.055 * np.exp(-(((Y - 0.0) / 0.24) ** 2))  # recoge levemente la esquina sup-der
        ).astype(np.float32)

        # Campos deterministas por celda para textura orgánica y destellos
        self.rand1 = rng.random((rows, cols), dtype=np.float32)
        self.rand2 = rng.random((rows, cols), dtype=np.float32)
        self.rand3 = rng.random((rows, cols), dtype=np.float32)
        self.tw_ph = rng.uniform(0.0, TAU, (rows, cols)).astype(np.float32)
        self.tw_fr = rng.integers(1, 4, (rows, cols)).astype(np.float32)

        # Patrón rítmico sutil de trama fina (como la referencia fotográfica)
        ri = np.arange(rows)[:, None]
        ci = np.arange(cols)[None, :]
        self.stipple = ((ci + ri) % 2 == 0).astype(np.float32)

        # Partículas de spray/salpicaduras finas arrancadas por el viento hacia la izquierda y arriba
        n_spray = 1100
        self.sp_y0 = rng.uniform(0.01, 0.96, n_spray).astype(np.float32)
        sp_bx = (
            0.615
            - 0.365 * (self.sp_y0 ** 1.12)
            - 0.055 * np.sin(self.sp_y0 * 4.4 + 0.35)
            - 0.032 * np.sin(self.sp_y0 * 10.5 + 1.2)
            - 0.045 * np.exp(-(((self.sp_y0 - 0.18) / 0.13) ** 2))
        )
        self.sp_x0 = (sp_bx - rng.uniform(-0.02, 0.07, n_spray)).astype(np.float32)
        # Algunas gotas llegan muy lejos en el cielo negro izquierdo (contraste dramático)
        far_mask = rng.random(n_spray) < 0.35
        self.sp_vx = -np.where(far_mask, rng.uniform(0.14, 0.38, n_spray), rng.uniform(0.03, 0.16, n_spray)).astype(np.float32)
        self.sp_vy = -rng.uniform(-0.01, 0.095, n_spray).astype(np.float32)
        self.sp_off = rng.uniform(0.0, 1.0, n_spray).astype(np.float32)
        self.sp_cyc = rng.integers(1, 3, n_spray).astype(np.float32)
        self.sp_br = rng.uniform(0.42, 1.0, n_spray).astype(np.float32)
        self.sp_is_star = rng.random(n_spray) < 0.24
        self.sp_warm = rng.random(n_spray) < 0.22

        # Rocío cálido sutil flotando sobre la zona oscura derecha
        n_m = 220
        self.m_x0 = rng.uniform(0.32, 0.96, n_m).astype(np.float32)
        self.m_y0 = rng.uniform(0.03, 0.96, n_m).astype(np.float32)
        self.m_vx = -rng.uniform(0.01, 0.04, n_m).astype(np.float32)
        self.m_vy = rng.uniform(-0.015, 0.015, n_m).astype(np.float32)
        self.m_off = rng.uniform(0.0, 1.0, n_m).astype(np.float32)
        self.m_br = rng.uniform(0.35, 0.85, n_m).astype(np.float32)

    def frame(self, t: float = 0.0) -> np.ndarray:
        ph = TAU * t
        cp, sp = math.cos(ph), math.sin(ph)
        X, Y = self.X, self.Y
        rows, cols = self.r.rows, self.r.cols
        ci = self.r.char_to_idx

        # Domain warping doble: produce espuma rota, volutas y pliegues de agua reales
        wpx = (self.nw_x_a * cp + self.nw_x_b * sp) * 0.042
        wpy = (self.nw_y_a * cp + self.nw_y_b * sp) * 0.048
        turb_raw = self.nt_a * cp + self.nt_b * sp
        turb = warp_field(turb_raw, wpx, wpy)
        turb2 = warp_field(self.nw_x_a * sp - self.nw_y_b * cp, -wpx * 0.65, wpy * 0.65)
        fold_raw = self.nf_a * cp + self.nf_b * sp
        folds = warp_field(fold_raw, wpx * 0.55, wpy * 0.45)

        # Cresta turbulenta y fuertemente asimétrica
        spine_x = (
            self.base_spine
            + self.burst_prof * np.clip(0.55 + 0.65 * turb2, 0.15, 1.45)
            + 0.052 * turb
            + 0.024 * np.sin(Y * 26.0 - ph + 4.2 * turb2)
        )
        dx = X - spine_x  # < 0: lado izquierdo/cielo/sombra fría | > 0: cara iluminada cálida

        # Borde derecho hacia el hueco negro puro #000000
        edge_r = self.right_edge + 0.060 * turb2 + 0.022 * np.sin(Y * 13.0 + ph)
        right_fade = smoothstep(edge_r + 0.02, edge_r - 0.30, X)

        # --- Lienzo negro puro #000000 --------------------------------------
        glyph = np.zeros((rows, cols), np.int32)
        rgb = np.zeros((rows, cols, 3), dtype=np.float32)
        lum_map = np.zeros((rows, cols), dtype=np.float32)

        # ====================================================================
        # 1. PLIEGUES DE AGUA EN SOMBRA FRÍA (lado izquierdo, cian/azul oscuro)
        # ====================================================================
        # Alcance contenido: preserva cielo superior izquierdo en #000000 puro
        wake_reach = 0.095 + 0.31 * (Y ** 1.18)
        dist_left = np.maximum(-dx, 0.0)
        wake_env = np.exp(-((dist_left / wake_reach) ** 1.38)) * smoothstep(-0.42, -0.01, dx)
        # Pliegues curvos turbulentos de agua (no líneas rectas uniformes)
        fold_wave = np.sin(Y * 72.0 - X * 22.0 + 4.8 * folds - ph) * 0.5 + 0.5
        fold_shadow = smoothstep(0.16, 0.86, fold_wave * 0.65 + (folds * 0.5 + 0.5) * 0.52)
        # Sub-pliegues oscuros dentro de la sombra azul
        trough_cut = smoothstep(-0.18, 0.35, folds)
        wake_lum = wake_env * (0.12 + 0.66 * fold_shadow) * (0.38 + 0.62 * trough_cut)
        # Apagar la esquina superior izquierda para contraste dramático
        wake_lum *= (0.12 + 0.88 * smoothstep(0.05, 0.34, Y))

        # Sombra profunda bajo el labio saliente (aumenta volumen 3D de la ola)
        under_lip = np.exp(-(((dx + 0.038) / 0.032) ** 2)) * np.clip(-turb2, 0.0, 1.0)
        wake_lum *= (1.0 - 0.58 * under_lip)

        in_wake = (dx < 0.01) & (wake_lum > 0.095)
        # Textura fría usando la rampa fina: . , : ~ + x o
        wl_j = np.clip(wake_lum + (self.rand1 - 0.5) * 0.16, 0.0, 1.0)
        w_glyph = np.where(
            wl_j > 0.62, ci["o"],
            np.where(wl_j > 0.50, ci["x"],
                     np.where(wl_j > 0.38, ci["+"],
                              np.where(wl_j > 0.27, ci["~"],
                                       np.where(wl_j > 0.18, ci[":"],
                                                np.where(wl_j > 0.12, ci[","], ci["."]))))),
        )
        # Paleta cian/azul abisal -> cian luminoso -> hielo cerca del labio
        wt = np.clip(wake_lum * 1.25 + 0.22 * np.exp(-((dx / 0.065) ** 2)), 0.0, 1.0)[..., None]
        w_col = ABYSS_BLUE * (1 - wt) + DEEP_CYAN * np.clip(wt * 1.5, 0.0, 1.0)
        w_mid = smoothstep(0.24, 0.72, wake_lum)[..., None]
        w_col = w_col * (1 - w_mid) + CYAN * w_mid
        w_hi = smoothstep(0.56, 0.90, wake_lum)[..., None]
        w_col = w_col * (1 - 0.65 * w_hi) + FOAM_CYAN * (0.65 * w_hi)
        w_col *= (0.48 + 0.68 * (wake_lum ** 0.78))[..., None]

        # Dejar grietas de negro puro #000000 entre los pliegues
        wake_keep = in_wake & ((wake_lum > 0.30) | (self.rand2 < wake_lum * 2.5))
        glyph = np.where(wake_keep, w_glyph, glyph)
        rgb = np.where(wake_keep[..., None], w_col, rgb)
        lum_map = np.where(wake_keep, wake_lum, lum_map)

        # ====================================================================
        # 2. CARA ILUMINADA CÁLIDA (blanco -> crema -> ámbar -> bronce -> #000)
        # ====================================================================
        dist_r = np.maximum(dx, 0.0)
        # Pliegues de luz y sombra atravesando la cara curva de la ola
        swell_folds = 0.5 + 0.5 * np.sin(Y * 26.0 - X * 14.0 + 3.8 * turb2 + 2.0 * folds - ph)
        swell_mod = 0.48 + 0.64 * smoothstep(0.15, 0.85, swell_folds * 0.60 + (turb * 0.5 + 0.5) * 0.50)

        # Caída dramática hacia negro puro en el borde derecho y la esquina inf-der
        light_env = right_fade * np.exp(-((dist_r / 0.44) ** 1.38))
        face_lum = np.clip(light_env * (0.58 + 0.56 * swell_mod), 0.0, 1.0)
        # Refuerzo de luz intensa justo detrás de la cresta rota
        face_lum = np.clip(face_lum + 0.34 * np.exp(-((dist_r / 0.095) ** 1.45)) * (0.65 + 0.35 * swell_mod), 0.0, 1.0)
        # Hueco negro dramático abajo-derecha
        trough_cut_r = 1.0 - 0.92 * smoothstep(0.50, 0.92, X) * smoothstep(0.36, 0.96, Y)
        # Sombra sutil en la esquina superior derecha para encuadrar la ola
        top_r_vign = 1.0 - 0.72 * smoothstep(0.68, 1.0, X) * smoothstep(0.28, 0.0, Y)
        face_lum *= trough_cut_r * top_r_vign

        in_face = (dx >= -0.005) & (face_lum > 0.075)

        # Degradado cálido rico: blanco/hielo en la cresta -> crema -> oro -> ámbar -> bronce
        t_ice = np.exp(-((dist_r / 0.045) ** 1.5))[..., None]
        t_gold = smoothstep(0.04, 0.24, dist_r)[..., None]
        t_amber = smoothstep(0.16, 0.46, dist_r)[..., None]
        t_dark = smoothstep(0.30, 0.85, 1.0 - face_lum)[..., None]

        f_col = CREAM * (1 - t_gold) + GOLD * t_gold
        f_col = f_col * (1 - t_amber) + AMBER * t_amber
        f_col = f_col * (1 - 0.76 * t_dark) + BRONZE * (0.76 * t_dark)
        f_col = f_col * (1 - 0.48 * (1.0 - face_lum[..., None])) + UMBER * (0.48 * (1.0 - face_lum[..., None]))
        f_col = f_col * (1 - 0.65 * t_ice) + ICE * (0.65 * t_ice)
        f_col *= (0.34 + 0.82 * (face_lum ** 0.72))[..., None]

        # Rampa fina y aireada en la cara cálida (evita paredes sólidas de 'o'/'0')
        fl_j = np.clip(face_lum + (self.rand1 - 0.5) * 0.30, 0.0, 1.0)
        f_glyph = np.where(
            fl_j > 0.88, ci["x"],
            np.where(fl_j > 0.72, ci["+"],
                     np.where(fl_j > 0.56, ci["~"],
                              np.where(fl_j > 0.40, ci[":"],
                                       np.where(fl_j > 0.24, ci[","], ci["."])))),
        )
        # Mezclar 'o'/'0' solo cerca del borde más iluminado de la cresta
        near_crest_lace = (dist_r < 0.068) & (face_lum > 0.62) & (self.rand1 > 0.56)
        f_glyph = np.where(near_crest_lace, np.where(self.rand2 > 0.52, ci["0"], ci["o"]), f_glyph)
        # En la cara amplia cálida, intercalar puntos y cruces aireados para textura fotográfica
        far_face = dist_r > 0.075
        f_glyph = np.where(
            far_face,
            np.where(fl_j > 0.66, ci["+"], np.where(fl_j > 0.48, ci[":"], np.where(fl_j > 0.30, ci[","], ci["."]))),
            f_glyph,
        )
        # Micro-textura de ondas sutiles '~' sobre la cara iluminada
        f_glyph = np.where(
            far_face & (swell_mod > 0.76) & (self.rand1 > 0.72),
            ci["~"],
            f_glyph,
        )

        # Destellos luminosos de sol/luna sobre el agua (*, o, +)
        tw = 0.5 + 0.5 * np.sin(self.tw_fr * ph + self.tw_ph)
        is_glint = (self.rand3 > (0.984 - 0.014 * face_lum)) & (face_lum > 0.14)
        glint_g = np.where(self.rand1 > 0.58, ci["*"], np.where(self.rand1 > 0.28, ci["o"], ci["+"]))
        f_glyph = np.where(is_glint, glint_g, f_glyph)
        f_col = np.where(
            is_glint[..., None],
            (PURE_WHITE * 0.60 + CREAM * 0.40) * (0.76 + 0.30 * tw)[..., None],
            f_col,
        )

        # Densidad progresiva: aireada con negro entre glifos en la cara cálida, más tupida junto a la cresta
        show_prob = (
            smoothstep(0.05, 0.52, face_lum) * (0.34 + 0.44 * self.stipple)
            + 0.22 * np.exp(-((dist_r / 0.062) ** 1.6)) * face_lum
        )
        show_face = in_face & (is_glint | (self.rand2 < show_prob))
        glyph = np.where(show_face, f_glyph, glyph)
        rgb = np.where(show_face[..., None], f_col, rgb)
        lum_map = np.where(show_face, np.where(is_glint, np.maximum(face_lum, 0.90), face_lum * 0.78), lum_map)

        # ====================================================================
        # 3. CRESTA TURBULENTA ROMPIENDO (@ # % 8 0 o x + ~ : .)
        # ====================================================================
        # Espesor muy variable: picos densos + cuellos finos + huecos rotos
        crest_w = (0.019 + 0.033 * np.clip(turb2 + 0.55, 0.0, 1.35)) * (1.16 - 0.20 * Y)
        cdist = np.abs(dx - 0.008 * turb2 - 0.006 * turb) / crest_w
        foam_body = np.exp(-(cdist ** 1.92)) * (0.88 + 0.48 * np.clip(turb + 0.42, 0.0, 1.4))

        # Perforación agresiva (espuma rota en volutas, no una banda sólida)
        shred = smoothstep(-0.36, 0.58, turb * 0.98 + turb2 * 0.65)
        cavities = (turb < -0.22) & (self.rand3 < 0.72)
        foam_lum = np.clip(foam_body * (0.32 + 0.96 * shred), 0.0, 1.0)
        # Realce en los picos superiores y salientes izquierdos
        foam_lum = np.clip(foam_lum + 0.18 * np.exp(-((dx / 0.055) ** 2)) * np.clip(-self.burst_prof * 9.0, 0.0, 1.0), 0.0, 1.0)

        in_foam = (foam_lum > 0.22) & (dx > -0.17) & (dx < 0.12) & (~cavities)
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
        # Alto contraste cromático en el labio: blanco puro en picos -> crema cálido derecha / cian hielo izquierda
        right_w = smoothstep(-0.008, 0.052, dx)[..., None]
        left_c = smoothstep(0.010, -0.042, dx)[..., None]
        peak_w = smoothstep(0.66, 0.96, foam_lum)[..., None]
        foam_col = (ICE * 0.72 + FOAM_CYAN * 0.28) * (1.0 - right_w) + CREAM * right_w
        foam_col = foam_col * (1.0 - 0.72 * left_c) + (CYAN * 0.45 + FOAM_CYAN * 0.55) * (0.72 * left_c)
        foam_col = foam_col * (1.0 - 0.70 * peak_w) + PURE_WHITE * (0.70 * peak_w)
        foam_col *= (0.56 + 0.56 * (foam_lum ** 0.72))[..., None]

        foam_keep = in_foam & ((foam_lum > 0.48) | (self.rand2 < foam_lum * 1.72))
        glyph = np.where(foam_keep, foam_g, glyph)
        rgb = np.where(foam_keep[..., None], foam_col, rgb)
        lum_map = np.where(foam_keep, foam_lum, lum_map)

        # Fragmentos/penachos de espuma desprendidos flotando cerca de la cresta rota
        tuft = (
            (dx > -0.15)
            & (dx < 0.02)
            & (turb2 > 0.58)
            & (turb > 0.24)
            & (self.rand2 > 0.35)
        )
        tg = np.where(self.rand1 > 0.65, ci["#"], np.where(self.rand1 > 0.35, ci["0"], ci["%"]))
        glyph = np.where(tuft, tg, glyph)
        rgb = np.where(tuft[..., None], (PURE_WHITE * 0.45 + ICE * 0.55) * 0.92, rgb)
        lum_map = np.where(tuft, 0.85, lum_map)

        # ====================================================================
        # 4. SALPICADURAS FINAS Y BRISA (. , *) EN BUCLE EXACTO
        # ====================================================================
        life = (t * self.sp_cyc + self.sp_off) % 1.0
        env = np.sin(math.pi * life) ** 2
        px = ((self.sp_x0 + self.sp_vx * life) * cols).astype(np.int32)
        py = ((self.sp_y0 + self.sp_vy * life) * rows).astype(np.int32)
        ok = (px >= 0) & (px < cols) & (py >= 0) & (py < rows) & (env > 0.14)
        for xi, yi, ev, br, is_st, warm in zip(
            px[ok], py[ok], env[ok], self.sp_br[ok], self.sp_is_star[ok], self.sp_warm[ok]
        ):
            val = float(ev * br)
            if val > lum_map[yi, xi] * 1.12:
                lum_map[yi, xi] = max(lum_map[yi, xi], val * 0.88)
                glyph[yi, xi] = ci["*"] if (is_st and val > 0.48) else (ci[","] if val > 0.42 else ci["."])
                cp_col = (CREAM * 0.65 + GOLD * 0.35) if warm else (ICE * 0.68 + CYAN * 0.32)
                rgb[yi, xi] = np.clip(cp_col * (0.48 + 0.62 * val), 0.0, 255.0)

        # Rocío disperso sobre el lado derecho y el hueco negro
        ml = (t + self.m_off) % 1.0
        me = np.sin(math.pi * ml) ** 2
        mx = ((self.m_x0 + self.m_vx * ml) % 1.0 * cols).astype(np.int32)
        my = ((self.m_y0 + self.m_vy * ml) % 1.0 * rows).astype(np.int32)
        mok = (me > 0.25) & (mx >= 0) & (mx < cols) & (my >= 0) & (my < rows)
        for xi, yi, ev, br in zip(mx[mok], my[mok], me[mok], self.m_br[mok]):
            if glyph[yi, xi] == 0:
                val = float(ev * br * 0.56)
                lum_map[yi, xi] = val
                glyph[yi, xi] = ci["*"] if val > 0.42 else (ci[","] if val > 0.28 else ci["."])
                rgb[yi, xi] = (GOLD * 0.5 + CREAM * 0.5) * (0.50 + 0.58 * val)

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

    # Rampa fina solicitada: @ # % 8 0 o x + ~ : . (+ , y * para brisa y destellos)
    r = AsciiRenderer(
        1920,
        1080,
        cell_w=5,
        cell_h=9,
        font_size=8.5,
        bloom=0.52,
        ramp=[" ", ".", ",", ":", "~", "+", "x", "o", "0", "8", "%", "#", "@"],
        extra_chars=["*"],
        stroke_gain=1.26,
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
