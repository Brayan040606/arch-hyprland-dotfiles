#!/usr/bin/env python3
"""
scripts/generate-ascii-galaxy.py
Galaxia espiral 3D cinematográfica en arte ASCII de ultra-alta densidad
(480x180 celdas = 86 400 caracteres en 1920x1080) para mpvpaper.

Combina un volumen fractal/FBM con domain warping en el plano galáctico +
~460 000 partículas 3D (bulbo, brazos irregulares, cúmulos estelares H-II y
bandas de polvo oscuro), sombreado real por profundidad Z de cámara, bloom
óptico multicapa en el núcleo (blanco puro -> crema -> ámbar) y transición
orgánica en los brazos hacia cian, azul Catppuccin (#89b4fa) y lavanda
(#b4befe) desvaneciéndose en negro puro (#000000).

Bucle matemáticamente perfecto:
- Simetría rotacional exacta de 180° en el plano XY (z invariante) -> gira
  π rad por ciclo sin salto entre t=0 y t=1.
- Frecuencias enteras para ondas/parpadeos.

Uso:
    python3 scripts/generate-ascii-galaxy.py --preview /tmp/galaxy.png
    python3 scripts/generate-ascii-galaxy.py            # genera el MP4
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

# Paleta cálida (núcleo óptico) + fría Catppuccin (brazos y nebulosas)
PURE_WHITE = hex_rgb("#ffffff")
CREAM = hex_rgb("#fff1d6")
AMBER = hex_rgb("#f2a34d")
DUST_RED = hex_rgb("#9e4e35")

CYAN = hex_rgb("#74c7ec")
TEAL = hex_rgb("#94e2d5")
BLUE = hex_rgb("#89b4fa")
LAVENDER = hex_rgb("#b4befe")
DEEP_BLUE = hex_rgb("#2e4b8a")
INDIGO = hex_rgb("#1c2b59")


def boost_saturation(rgb: np.ndarray, factor: float) -> np.ndarray:
    luma = 0.2126 * rgb[..., 0:1] + 0.7152 * rgb[..., 1:2] + 0.0722 * rgb[..., 2:3]
    return np.clip(luma + (rgb - luma) * factor, 0.0, 255.0)


def fbm_2d(
    size: int,
    rng: np.random.Generator,
    octaves: tuple[tuple[int, float], ...] = ((6, 0.36), (12, 0.26), (24, 0.18), (48, 0.12), (96, 0.08)),
) -> np.ndarray:
    """Ruido fractal FBM suave en [0, 1] con normalización de contraste."""
    acc = np.zeros((size, size), np.float32)
    for freq, wt in octaves:
        grid = rng.random((freq, freq), dtype=np.float32)
        img = Image.fromarray((grid * 255.0).astype(np.uint8), "L").resize((size, size), Image.BICUBIC)
        acc += wt * (np.asarray(img, np.float32) / 255.0)
    acc = (acc - float(acc.mean())) / (float(acc.std()) + 1e-6)
    return np.clip(0.5 + 0.28 * acc, 0.0, 1.0).astype(np.float32)


def symmetrize_180(arr: np.ndarray) -> np.ndarray:
    """Fuerza simetría rotacional exacta de 180°: f(x, y) == f(-x, -y)."""
    return 0.5 * (arr + arr[::-1, ::-1])


def sample_bilinear(tex: np.ndarray, u: np.ndarray, v: np.ndarray) -> np.ndarray:
    """Muestreo bilineal rápido en textura cuadrada con coordenadas [0, size-1]."""
    h, w = tex.shape[:2]
    uf = np.clip(u, 0.0, w - 1.001)
    vf = np.clip(v, 0.0, h - 1.001)
    x0 = uf.astype(np.int32)
    y0 = vf.astype(np.int32)
    fx = uf - x0
    fy = vf - y0
    if tex.ndim == 3:
        fx = fx[..., None]
        fy = fy[..., None]
    v00 = tex[y0, x0]
    v10 = tex[y0, x0 + 1]
    v01 = tex[y0 + 1, x0]
    v11 = tex[y0 + 1, x0 + 1]
    return (v00 * (1 - fx) + v10 * fx) * (1 - fy) + (v01 * (1 - fx) + v11 * fx) * fy


class Galaxy:
    TEX_SIZE = 768
    DISK_EXTENT = 1.65  # radio del dominio [-DISK_EXTENT, +DISK_EXTENT]

    def __init__(self, r: AsciiRenderer, seed: int = 31) -> None:
        self.r = r
        rng = np.random.default_rng(seed)

        # ------------------------------------------------------------------
        # 1. TEXTURA FRACTAL DEL DISCO GALÁCTICO (simétrica 180°)
        # ------------------------------------------------------------------
        S = self.TEX_SIZE
        ext = self.DISK_EXTENT
        lin = np.linspace(-ext, ext, S, dtype=np.float32)
        gx, gy = np.meshgrid(lin, lin)
        gr = np.hypot(gx, gy) + 1e-6
        gphi = np.arctan2(gy, gx)

        # Ruido fractal multicapa para romper la perfección matemática de la espiral
        n1 = symmetrize_180(fbm_2d(S, rng, ((5, 0.40), (11, 0.28), (23, 0.17), (47, 0.10), (91, 0.05))))
        n2 = symmetrize_180(fbm_2d(S, rng, ((7, 0.36), (15, 0.28), (31, 0.20), (63, 0.11), (121, 0.05))))
        n3 = symmetrize_180(fbm_2d(S, rng, ((9, 0.30), (19, 0.25), (39, 0.22), (79, 0.14), (151, 0.09))))

        # Domain warping: deforma el ángulo y radio para brazos orgánicos e irregulares
        pitch = math.radians(19.5)
        tan_p = math.tan(pitch)
        r0 = 0.095
        warp_phi = (n1 - 0.5) * 1.15 + (n2 - 0.5) * 0.55
        warp_r = gr * (1.0 + (n2 - 0.5) * 0.24 + (n3 - 0.5) * 0.10)
        warp_r = np.maximum(warp_r, 0.04)

        log_r = np.log(warp_r / r0) / tan_p
        # 2 brazos grand-design + 2 brazos secundarios más difusos + espolones
        p_main = 2.0 * (gphi - log_r) + warp_phi * 1.4
        arm_main = (0.5 + 0.5 * np.cos(p_main)) ** 2.8
        # Brazo secundario desfasado e irregularmente modulado por ruido fractal
        p_sec = 2.0 * (gphi - log_r * 1.12 - 1.38) + (n2 - 0.5) * 2.2
        arm_sec = ((0.5 + 0.5 * np.cos(p_sec)) ** 3.6) * smoothstep(0.28, 0.72, n1) * 0.62
        # Espolones plumosos que se despegan en un ángulo más abierto
        p_spur = 4.0 * (gphi - np.log(warp_r / r0) / math.tan(math.radians(34.0))) + (n3 - 0.5) * 2.8
        spurs = ((0.5 + 0.5 * np.cos(p_spur)) ** 4.2) * smoothstep(0.32, 0.80, n2) * 0.42

        # Envolvente radial del disco (emergencia suave desde el núcleo hacia el vacío)
        radial_env = np.exp(-((gr / 0.84) ** 1.55)) * smoothstep(1.52, 0.88, gr)
        core_glow = (
            1.42 * np.exp(-((gr / 0.090) ** 1.72))
            + 0.70 * np.exp(-((gr / 0.23) ** 1.38))
            + 0.25 * np.exp(-((gr / 0.54) ** 1.22))
        )
        # Barra galáctica muy suave alargada hacia el nacimiento de los brazos
        bar_rot = gphi - 0.35
        bar_x = gr * np.cos(bar_rot) / 0.26
        bar_y = gr * np.sin(bar_rot) / 0.11
        bar = 0.42 * np.exp(-(bar_x * bar_x + bar_y * bar_y))

        # Filamentos de nubes estelares y cavidades oscuras fractales
        clump_mod = 0.42 + 0.95 * smoothstep(0.26, 0.78, n3 * 0.62 + n2 * 0.38)
        arms_total = (arm_main * 1.15 + arm_sec + spurs) * clump_mod * smoothstep(0.08, 0.30, gr)

        # Disco difuso tenue inter-brazos (da profundidad sin huecos duros)
        inter_arm = (0.14 + 0.20 * n1) * np.exp(-((gr / 0.72) ** 1.4))

        # Bandas de polvo oscuro entre brazos y filamentos fractales cruzando los brazos
        dust_band = (0.5 + 0.5 * np.cos(p_main + 0.82 + (n3 - 0.5) * 1.45)) ** 4.4
        dust_wisp = (0.5 + 0.5 * np.cos(p_sec + 0.70 + (n2 - 0.5) * 1.85)) ** 3.6 * 0.65
        dust_cross = np.clip((n3 - 0.50) * 2.6, 0.0, 1.0) ** 1.6 * 0.55
        dust_filaments = (
            (dust_band + dust_wisp + dust_cross * (0.4 + 0.6 * dust_band))
            * smoothstep(0.28, 0.74, n2 * 0.52 + n3 * 0.48)
            * smoothstep(0.10, 0.26, gr)
            * smoothstep(1.42, 0.60, gr)
        )
        self.tex_dust = dust_filaments.astype(np.float32)

        # Densidad luminosa del disco fractal antes de absorción
        disk_lum = np.clip((arms_total * 0.96 + inter_arm) * radial_env + core_glow + bar, 0.0, 2.6)
        self.tex_lum = disk_lum.astype(np.float32)

        # Color intrínseco continuo:
        # núcleo blanco puro -> crema -> ámbar -> transición lavanda/azul -> brazos cian/azul/índigo
        t_c1 = smoothstep(0.04, 0.22, gr)[..., None]
        t_c2 = smoothstep(0.16, 0.44, gr)[..., None]
        t_c3 = smoothstep(0.38, 0.92, gr)[..., None]
        t_c4 = smoothstep(0.75, 1.42, gr)[..., None]

        # Variación local de nebulosa entre azul (#89b4fa), lavanda (#b4befe) y cian (#74c7ec/#94e2d5)
        neb_sel = smoothstep(0.28, 0.74, n1)[..., None]
        neb_cyan = smoothstep(0.45, 0.82, n3)[..., None]
        cool_arm = BLUE * (1.0 - neb_sel) + LAVENDER * neb_sel
        cool_arm = cool_arm * (1.0 - 0.42 * neb_cyan) + (CYAN * 0.65 + TEAL * 0.35) * (0.42 * neb_cyan)

        outer_col = DEEP_BLUE * (1.0 - 0.55 * neb_sel) + LAVENDER * (0.55 * neb_sel)
        outer_col = outer_col * 0.72 + INDIGO * 0.28

        # En los brazos más intensos (formación estelar), tinte ligeramente más cian-blanco
        knot_tint = smoothstep(0.55, 0.95, arms_total * clump_mod)[..., None] * smoothstep(0.24, 0.50, gr)[..., None]

        disk_rgb = CREAM * (1.0 - t_c1) + AMBER * t_c1
        disk_rgb = disk_rgb * (1.0 - t_c2) + (AMBER * 0.35 + cool_arm * 0.65) * t_c2
        disk_rgb = disk_rgb * (1.0 - t_c3) + cool_arm * t_c3
        disk_rgb = disk_rgb * (1.0 - 0.72 * t_c4) + outer_col * (0.72 * t_c4)
        # Enrojecimiento leve justo detrás de los carriles de polvo
        dust_warm = np.clip(dust_filaments * 0.55, 0.0, 0.5)[..., None] * smoothstep(0.15, 0.65, gr)[..., None]
        disk_rgb = disk_rgb * (1.0 - dust_warm) + DUST_RED * dust_warm
        # Realce cian-blanco en crestas de formación estelar
        disk_rgb = disk_rgb * (1.0 - 0.38 * knot_tint) + (CYAN * 0.5 + PURE_WHITE * 0.5) * (0.38 * knot_tint)
        # Corazón muy caliente (blanco puro)
        core_hot = np.exp(-((gr / 0.068) ** 2.2))[..., None]
        disk_rgb = disk_rgb * (1.0 - 0.85 * core_hot) + PURE_WHITE * (0.85 * core_hot)

        self.tex_rgb = disk_rgb.astype(np.float32)

        # ------------------------------------------------------------------
        # 2. Muestreo de ~460 000 estrellas 3D GUIADAS por el mapa fractal
        # ------------------------------------------------------------------
        prob_flat = np.clip((arms_total * 1.45 + 0.10 * inter_arm) * radial_env, 0.0, None).ravel()
        prob_flat /= float(prob_flat.sum()) + 1e-12

        # Estrellas en cúmulos irregulares (muestreadas según la densidad fractal del brazo)
        n_half_stars = 165000
        chosen = rng.choice(S * S, size=n_half_stars, replace=True, p=prob_flat)
        cy_i = chosen // S
        cx_i = chosen % S
        cell_step = (2.0 * ext) / S
        sx = lin[cx_i] + rng.uniform(-cell_step, cell_step, n_half_stars).astype(np.float32)
        sy = lin[cy_i] + rng.uniform(-cell_step, cell_step, n_half_stars).astype(np.float32)
        sr = np.hypot(sx, sy)
        sphi = np.arctan2(sy, sx)
        sz = (
            0.036 * (sr ** 1.35) * np.sin(2.0 * sphi - 0.45)
            + rng.normal(0.0, 0.014 + 0.034 * np.exp(-sr * 1.8) + 0.018 * sr, n_half_stars)
        ).astype(np.float32)
        scol = self.tex_rgb[cy_i, cx_i].copy()
        sw = (0.35 + 1.35 * (rng.random(n_half_stars) ** 2.1)).astype(np.float32)
        # Algunos astros jóvenes muy brillantes en cúmulos H-II (blanco-cian / lavanda / crema)
        is_bright = rng.random(n_half_stars) > 0.94
        sw[is_bright] *= 2.8
        scol[is_bright] = scol[is_bright] * 0.45 + PURE_WHITE * 0.55

        # Bulbo esférico 3D verdadero (da grosor vertical al rotar)
        n_bulge = 55000
        br = rng.gamma(1.45, 0.072, n_bulge)
        bth = rng.uniform(0.0, TAU, n_bulge)
        bph = np.arccos(rng.uniform(-1.0, 1.0, n_bulge))
        bx = (br * np.sin(bph) * np.cos(bth) * 1.08).astype(np.float32)
        by = (br * np.sin(bph) * np.sin(bth) * 0.96).astype(np.float32)
        bz = (br * np.cos(bph) * 0.62).astype(np.float32)
        bt1 = smoothstep(0.0, 0.08, br)[:, None]
        bt2 = smoothstep(0.07, 0.24, br)[:, None]
        bcol = PURE_WHITE * (1 - bt1) + CREAM * bt1
        bcol = (bcol * (1 - bt2) + AMBER * bt2).astype(np.float32)
        bw = (0.85 * np.exp(-br * 7.5) + 0.20).astype(np.float32)

        # Halo/nebulosa exterior dispersa en 3D
        n_halo = 25000
        hr = 0.45 + rng.gamma(1.8, 0.36, n_halo)
        hmask = hr < 1.62
        hr = hr[hmask]
        hth = rng.uniform(0.0, TAU, len(hr))
        hx = (hr * np.cos(hth)).astype(np.float32)
        hy = (hr * np.sin(hth)).astype(np.float32)
        hz = rng.normal(0.0, 0.06 + 0.05 * hr, len(hr)).astype(np.float32)
        hp = rng.random(len(hr))[:, None]
        hcol = np.where(hp < 0.45, LAVENDER, np.where(hp < 0.80, BLUE, CYAN)).astype(np.float32)
        hw = (0.18 + 0.26 * rng.random(len(hr))).astype(np.float32)

        X = np.concatenate([sx, bx, hx])
        Y = np.concatenate([sy, by, hy])
        Z = np.concatenate([sz, bz, hz])
        W = np.concatenate([sw, bw, hw])
        C = np.concatenate([scol, bcol, hcol])
        TW = (rng.random(len(X)) < 0.08).astype(np.float32) * rng.uniform(0.35, 0.90, len(X)).astype(np.float32)

        # Espejar 180° preservando Z: (x, y, z) -> (-x, -y, z)
        self.X = np.concatenate([X, -X])
        self.Y = np.concatenate([Y, -Y])
        self.Z = np.concatenate([Z, Z])
        self.W = np.concatenate([W, W])
        self.C = np.concatenate([C, C])
        self.TW = np.concatenate([TW, TW])
        self.tw_ph = rng.uniform(0.0, TAU, len(self.X)).astype(np.float32)
        self.tw_fr = rng.integers(1, 4, len(self.X)).astype(np.float32)
        print(f"Estrellas 3D: {len(self.X):,} + volumen fractal {S}x{S}")

        # ------------------------------------------------------------------
        # 3. ESTRELLAS DE FONDO DEL COSMOS (espacio de pantalla, crisp . + *)
        # ------------------------------------------------------------------
        ns = 3200
        self.sx = rng.uniform(0.0, r.cols, ns).astype(np.float32)
        self.sy = rng.uniform(0.0, r.rows, ns).astype(np.float32)
        self.sw = (rng.random(ns) ** 3.6 * 2.4 + 0.14).astype(np.float32)
        sp = rng.random(ns)[:, None]
        self.sc = np.where(
            sp < 0.44, PURE_WHITE,
            np.where(sp < 0.72, LAVENDER, np.where(sp < 0.88, BLUE, CREAM)),
        ).astype(np.float32)
        self.sph = rng.uniform(0.0, TAU, ns).astype(np.float32)
        self.sfr = rng.integers(1, 4, ns).astype(np.float32)

        # Estrellas protagonistas en cruz sutil
        nh = 64
        self.hx = rng.integers(3, r.cols - 3, nh)
        self.hy = rng.integers(3, r.rows - 3, nh)
        self.hw = rng.uniform(0.55, 0.90, nh).astype(np.float32)
        hp = rng.random(nh)[:, None]
        self.hc = np.where(hp < 0.45, PURE_WHITE, np.where(hp < 0.78, CYAN, LAVENDER)).astype(np.float32)
        self.hph = rng.uniform(0.0, TAU, nh).astype(np.float32)
        self.hfr = rng.integers(1, 3, nh).astype(np.float32)

        # Micro-dither determinista (da grano estelar delicado sin banding)
        self.dither = rng.uniform(-0.025, 0.025, (r.rows, r.cols)).astype(np.float32)
        self.dphase = rng.uniform(0.0, TAU, (r.rows, r.cols)).astype(np.float32)

        # Coordenadas de píxel/celda para proyectar el volumen fractal (inverso ray-plane)
        cx_g = (np.arange(r.cols, dtype=np.float32) + 0.5) * r.cell_w - r.width * 0.50
        cy_g = (np.arange(r.rows, dtype=np.float32) + 0.5) * r.cell_h - r.height * 0.50
        self.px_screen, self.py_screen = np.meshgrid(cx_g, cy_g)

        # Calibración en t=0
        L0, _, _, _ = self._render_fields(0.0)
        nz = L0[L0 > 0.01]
        self.l_scale = 1.0 / max(float(np.percentile(nz, 99.5)), 1e-6)

    # Parámetros de cámara (suaves y cíclicos, encuadre completo en 16:9)
    def _cam(self, t: float):
        theta = -math.pi * t
        inc = math.radians(53.0 + 3.0 * math.sin(TAU * t))
        pa = math.radians(-8.0 + 2.0 * math.sin(TAU * t + 0.5))
        return theta, inc, pa, 3.05, 725.0

    def _project_points(self, x, y, z, t: float):
        theta, inc, pa, D, F = self._cam(t)
        ct, st = math.cos(theta), math.sin(theta)
        xr = x * ct - y * st
        yr = x * st + y * ct
        ci, si = math.cos(inc), math.sin(inc)
        y2 = yr * ci - z * si
        depth = yr * si + z * ci
        s = D / (D - depth)
        sx, sy = xr * s, y2 * s
        cp, sp = math.cos(pa), math.sin(pa)
        px = sx * cp - sy * sp
        py = sx * sp + sy * cp
        cx = (self.r.width * 0.50 + px * F) / self.r.cell_w - 0.5
        cy = (self.r.height * 0.50 + py * F) / self.r.cell_h - 0.5
        return cx, cy, s, depth

    def _sample_disk_plane(self, t: float):
        """Intersección inversa pantalla -> plano galáctico z=0 (volumen 3D exacto)."""
        theta, inc, pa, D, F = self._cam(t)
        cp, sp = math.cos(pa), math.sin(pa)
        ci, si = math.cos(inc), math.sin(inc)
        ct, st = math.cos(theta), math.sin(theta)

        # Desrotar ángulo de posición PA y normalizar por focal F
        px = (self.px_screen * cp + self.py_screen * sp) / F
        py = (-self.px_screen * sp + self.py_screen * cp) / F
        # Intersección con plano z=0: py = (yr*ci) / (1 - yr*si/D)  => yr = py / (ci + py*si/D)
        denom = ci + py * (si / D)
        yr = py / np.where(np.abs(denom) < 1e-4, 1e-4, denom)
        depth = yr * si
        valid = (denom > 0.08) & (depth < D - 0.6)
        inv_s = (D - depth) / D
        xr = px * inv_s

        # Desrotar rotación propia de la galaxia (-theta)
        gx = xr * ct + yr * st
        gy = -xr * st + yr * ct

        # Coordenadas de textura [0, TEX_SIZE-1]
        ext = self.DISK_EXTENT
        u = (gx + ext) / (2.0 * ext) * (self.TEX_SIZE - 1)
        v = (gy + ext) / (2.0 * ext) * (self.TEX_SIZE - 1)
        inside = valid & (np.abs(gx) < ext) & (np.abs(gy) < ext)

        v_lum = np.where(inside, sample_bilinear(self.tex_lum, u, v), 0.0)
        v_dust = np.where(inside, sample_bilinear(self.tex_dust, u, v), 0.0)
        v_rgb = sample_bilinear(self.tex_rgb, u, v)
        return v_lum, v_dust, v_rgb, depth, inside

    def _splat(self, cx, cy, weights_list):
        rows, cols = self.r.rows, self.r.cols
        x0 = np.floor(cx).astype(np.int32)
        y0 = np.floor(cy).astype(np.int32)
        fx = cx - x0
        fy = cy - y0
        outs = [np.zeros(rows * cols, np.float32) for _ in weights_list]
        for ox, oy, wk in (
            (0, 0, (1 - fx) * (1 - fy)),
            (1, 0, fx * (1 - fy)),
            (0, 1, (1 - fx) * fy),
            (1, 1, fx * fy),
        ):
            xi, yi = x0 + ox, y0 + oy
            ok = (xi >= 0) & (xi < cols) & (yi >= 0) & (yi < rows)
            idx = yi[ok] * cols + xi[ok]
            ww = wk[ok]
            for o, w in zip(outs, weights_list):
                o += np.bincount(idx, weights=(w[ok] * ww), minlength=rows * cols).astype(np.float32)
        return [o.reshape(rows, cols) for o in outs]

    def _render_fields(self, t: float):
        ph = TAU * t
        # 1) Volumen fractal continuo en perspectiva 3D
        v_lum, v_dust, v_rgb, v_depth, _ = self._sample_disk_plane(t)

        # 2) Nube de estrellas 3D + bulbo esférico + cúmulos H-II
        cx, cy, s, p_depth = self._project_points(self.X, self.Y, self.Z, t)
        tw = 1.0 + self.TW * np.sin(self.tw_fr * ph + self.tw_ph)
        # Variación real por distancia Z (perspectiva y brillo)
        depth_gain = np.clip(0.84 + 0.34 * (p_depth / 1.15), 0.56, 1.32)
        w = self.W * tw * depth_gain * (np.clip(s, 0.72, 1.48) ** 1.35)
        L_p, R_p, G_p, B_p, Z_p = self._splat(
            cx,
            cy,
            [w, w * self.C[:, 0], w * self.C[:, 1], w * self.C[:, 2], w * p_depth],
        )
        p_norm = 1.0 / 34.0
        L_p *= p_norm
        p_rgb = np.stack([R_p, G_p, B_p], -1) * p_norm
        p_z = Z_p / (L_p / p_norm + 1e-6)

        # Fusión del volumen fractal + partículas discretas
        # Bandas de polvo oscuras más nítidas en el lado cercano (silueta 3D real)
        near_factor = smoothstep(-0.7, 0.9, v_depth)
        dust_att = np.exp(-v_dust * (1.05 + 0.95 * near_factor))

        # Gradiente sutil de profundidad Z: lado cercano más brillante/nítido, lejano más frío/atenuado
        z_shade_vol = np.clip(0.80 + 0.32 * (v_depth / 1.10), 0.54, 1.24)
        L_vol = v_lum * dust_att * z_shade_vol * 0.78
        L_stars = L_p * (0.48 + 0.52 * dust_att)

        L_tot = L_vol + L_stars
        col_tot = (v_rgb * L_vol[..., None] + p_rgb * (0.48 + 0.52 * dust_att)[..., None]) / (L_tot[..., None] + 1e-6)
        z_mix = (v_depth * L_vol + p_z * L_stars) / (L_tot + 1e-6)
        return L_tot, col_tot, z_mix, v_dust

    def frame(self, t: float) -> np.ndarray:
        ph = TAU * t
        L, col, z_mix, _ = self._render_fields(t)

        # Tone-mapping cinematográfico (preserva riqueza de brazos + negro puro en el cosmos)
        x = L * self.l_scale
        lum = np.log1p(x * 6.8) / math.log1p(6.8 * 1.92)
        lum = np.clip(lum, 0.0, 1.0)
        lum = smoothstep(0.06, 1.0, lum) ** 0.96

        # Modulación de color según profundidad Z: lejano ligeramente más frío/índigo
        far_t = smoothstep(0.20, -1.05, z_mix)[..., None] * (1.0 - smoothstep(0.65, 0.95, lum)[..., None])
        col = col * (1.0 - 0.30 * far_t) + INDIGO * (0.30 * far_t)

        # Realce de saturación para tonos Catppuccin (#89b4fa / #b4befe / #74c7ec) y ámbar vivo
        col = boost_saturation(col, 1.54)

        # Halo/bloom óptico multicapa centrado en el núcleo del vórtice (pantalla)
        rows, cols = self.r.rows, self.r.cols
        rad_s = np.hypot(self.px_screen / 390.0, self.py_screen / 390.0)
        halo_white = np.exp(-((rad_s / 0.12) ** 2.0))
        halo_cream = np.exp(-((rad_s / 0.30) ** 1.50))
        halo_amber = np.exp(-((rad_s / 0.65) ** 1.30))
        opt_glow = (
            PURE_WHITE * (0.68 * halo_white)[..., None]
            + CREAM * (0.40 * halo_cream)[..., None]
            + AMBER * (0.20 * halo_amber)[..., None]
        )

        # En el núcleo más brillante, llevar suavemente hacia blanco puro
        hot = smoothstep(0.76, 0.98, lum)[..., None]
        col = col * (1.0 - 0.72 * hot) + PURE_WHITE * (0.72 * hot)

        # Mapeo a glifos finos con micro-parpadeo orgánico
        dither = self.dither * (0.75 + 0.45 * np.sin(ph * 2.0 + self.dphase))
        glyph = self.r.lum_to_glyph(lum, dither * smoothstep(0.03, 0.25, lum), cutoff=0.025)

        # Estrellas de fondo del cosmos (solo glifos limpios . : + * nunca números)
        ci = self.r.char_to_idx
        st = 0.50 + 0.50 * np.sin(self.sfr * ph + self.sph)
        sx = np.clip(self.sx.astype(np.int32), 0, cols - 1)
        sy = np.clip(self.sy.astype(np.int32), 0, rows - 1)
        sl = np.clip(self.sw * st * 0.28, 0.0, 0.70)
        bg = np.zeros_like(lum)
        bgc = np.zeros_like(col)
        np.maximum.at(bg, (sy, sx), sl)
        bgc[sy, sx] = self.sc
        use_bg = bg > (lum * 1.15 + 0.02)
        lum = np.where(use_bg, bg, lum)
        col = np.where(use_bg[..., None], bgc, col)
        star_g = np.where(bg > 0.50, ci["*"], np.where(bg > 0.30, ci["+"], np.where(bg > 0.16, ci[":"], ci["."])))
        glyph = np.where(use_bg, star_g, glyph)

        # Estrellas principales fuera de la galaxia
        h_tw = 0.65 + 0.35 * np.sin(self.hfr * ph + self.hph)
        for xi, yi, hw, hc, twi in zip(self.hx, self.hy, self.hw, self.hc, h_tw):
            if lum[yi, xi] < 0.26:
                val = float(hw * twi)
                lum[yi, xi] = max(lum[yi, xi], val)
                col[yi, xi] = hc
                glyph[yi, xi] = ci["*"] if val > 0.56 else ci["+"]
                for ox, oy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    sub = val * 0.35
                    if sub > lum[yi + oy, xi + ox]:
                        lum[yi + oy, xi + ox] = sub
                        col[yi + oy, xi + ox] = hc * 0.85
                        glyph[yi + oy, xi + ox] = ci["."]

        # Intensidad de los caracteres + bloom óptico real en el núcleo y brazos luminosos
        bright = (0.34 + 0.82 * (lum ** 0.70))[..., None]
        rgb = np.clip(col * bright, 0.0, 255.0)
        glow_src = np.clip(col * (lum ** 1.32)[..., None] + opt_glow * 0.70, 0.0, 255.0)
        return self.r.compose(glyph, rgb, glow_src)


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument(
        "-o",
        "--output",
        type=Path,
        default=root / "dotfiles/.config/hypr/wallpapers/ascii-atmosphere.mp4",
    )
    ap.add_argument("--preview", type=Path, default=None, help="Guardar un PNG (t=--t) y salir")
    ap.add_argument("--t", type=float, default=0.0, help="Instante normalizado del preview [0,1)")
    ap.add_argument("--fps", type=int, default=30)
    ap.add_argument("--duration", type=float, default=14.0)
    ap.add_argument("--crf", type=int, default=18)
    ap.add_argument("--seed", type=int, default=31)
    args = ap.parse_args()

    # Rejilla ultra-fina 480x180 (celdas 4x6 px, 86 400 caracteres en 1920x1080)
    r = AsciiRenderer(
        1920,
        1080,
        cell_w=4,
        cell_h=6,
        font_size=6,
        bloom=0.82,
        ramp=[" ", ".", ",", ":", "~", "-", "=", "+", "*", "o", "x", "0", "8", "%", "#", "@"],
        stroke_gain=1.35,
        bloom_radii=(1.6, 5.5, 16.0),
        bloom_weights=(0.30, 0.42, 0.34),
    )
    print(f"Fuente: {r.font_path} | Rejilla: {r.cols}x{r.rows} celdas")
    g = Galaxy(r, seed=args.seed)

    if args.preview:
        save_png(g.frame(args.t), args.preview)
        print(f"Preview: {args.preview}")
        return
    total = int(round(args.fps * args.duration))
    encode_video(g.frame, args.output, r.width, r.height, args.fps, total, args.crf)


if __name__ == "__main__":
    main()
