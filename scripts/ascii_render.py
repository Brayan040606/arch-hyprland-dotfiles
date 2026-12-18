"""
scripts/ascii_render.py
Motor compartido de render ASCII de alta densidad (usado por los generadores de
fondos de pantalla). Convierte campos de luminancia/color por celda en frames
RGB con glifos monoespaciados finos, halo de "bloom" cinematográfico y salida
a PNG o a MP4 (H.264) vía ffmpeg.

Dependencias: python-numpy, python-pillow, ffmpeg, ttf-jetbrains-mono-nerd
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Callable

try:
    import numpy as np
    from PIL import Image, ImageDraw, ImageFilter, ImageFont
except ImportError as exc:  # pragma: no cover
    sys.stderr.write(
        f"Error: falta dependencia de Python ({exc.name}).\n"
        "Instálalas con: sudo pacman -S --needed python-pillow python-numpy\n"
    )
    sys.exit(1)

# Rampa de densidad visual por defecto (de vacío a máximo)
CHAR_RAMP = [" ", ".", ":", "-", "=", "+", "*", "o", "x", "0", "8", "%", "#", "@"]

FONT_CANDIDATES = [
    "/usr/share/fonts/TTF/JetBrainsMonoNerdFontMono-Regular.ttf",
    "/usr/share/fonts/TTF/JetBrainsMonoNLNerdFontMono-Regular.ttf",
    "/usr/share/fonts/TTF/JetBrainsMonoNerdFontMono-Medium.ttf",
    "/usr/share/fonts/TTF/DejaVuSansMono.ttf",
]


def find_font(explicit: str | None = None) -> str:
    if explicit:
        if Path(explicit).is_file():
            return explicit
        raise FileNotFoundError(f"Fuente no encontrada: {explicit}")
    for cand in FONT_CANDIDATES:
        if Path(cand).is_file():
            return cand
    raise FileNotFoundError("No se encontró fuente monoespaciada; usa --font")


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0 + 1e-8), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def hex_rgb(h: str) -> np.ndarray:
    h = h.lstrip("#")
    return np.array([int(h[i : i + 2], 16) for i in (0, 2, 4)], dtype=np.float32)


class AsciiRenderer:
    """Compone frames a partir de (glyph, rgb) por celda."""

    def __init__(
        self,
        width: int = 1920,
        height: int = 1080,
        cell_w: int = 6,
        cell_h: int = 10,
        font_size: int | float = 10,
        font: str | None = None,
        bloom: float = 0.55,
        ramp: list[str] | None = None,
        extra_chars: list[str] | None = None,
        stroke_gain: float = 1.25,
        bloom_radii: tuple[float, float, float] = (1.2, 4.0, 12.0),
        bloom_weights: tuple[float, float, float] = (0.30, 0.42, 0.28),
    ) -> None:
        if width % cell_w or height % cell_h:
            raise ValueError("La resolución debe ser divisible por el tamaño de celda")
        self.width, self.height = width, height
        self.cell_w, self.cell_h = cell_w, cell_h
        self.cols, self.rows = width // cell_w, height // cell_h
        self.bloom = bloom
        self.bloom_radii = bloom_radii
        self.bloom_weights = bloom_weights
        self.ramp = list(ramp) if ramp is not None else list(CHAR_RAMP)
        self.chars = list(self.ramp)
        for ch in extra_chars or []:
            if ch not in self.chars:
                self.chars.append(ch)
        self.char_to_idx = {ch: i for i, ch in enumerate(self.chars)}
        self.stroke_gain = stroke_gain
        self.font_path = find_font(font)
        self.atlas = self._build_atlas(font_size)

    def _build_atlas(self, font_size: int | float) -> np.ndarray:
        cw, ch = self.cell_w, self.cell_h
        atlas = np.zeros((len(self.chars), ch, cw), dtype=np.float32)
        # Supersampling adaptativo (más muestras para celdas pequeñas 4x6 / 5x9)
        ss = 6 if cw <= 5 else 4
        font_ss = ImageFont.truetype(self.font_path, max(8, int(round(font_size * ss))))
        for i, c in enumerate(self.chars):
            if c == " ":
                continue
            img = Image.new("L", (cw * ss, ch * ss), 0)
            d = ImageDraw.Draw(img)
            bb = d.textbbox((0, 0), c, font=font_ss)
            ox = (cw * ss - (bb[2] - bb[0])) / 2 - bb[0]
            oy = (ch * ss - (bb[3] - bb[1])) / 2 - bb[1]
            d.text((ox, oy), c, fill=255, font=font_ss)
            img = img.resize((cw, ch), Image.LANCZOS)
            arr = np.asarray(img, dtype=np.float32) / 255.0
            atlas[i] = np.clip((arr ** 0.90) * self.stroke_gain, 0, 1)
        return atlas

    def lum_to_glyph(self, lum: np.ndarray, dither: np.ndarray | None = None, cutoff: float = 0.018) -> np.ndarray:
        n = len(self.ramp)
        x = lum if dither is None else np.clip(lum + dither, 0.0, 1.0)
        idx = np.floor(x * (n - 0.001)).astype(np.int32)
        idx = np.clip(idx, 0, n - 1)
        idx[lum < cutoff] = 0
        return idx

    def compose(self, glyph: np.ndarray, rgb: np.ndarray, glow_rgb: np.ndarray | None = None) -> np.ndarray:
        """glyph (rows, cols) int, rgb (rows, cols, 3) 0..255 -> frame uint8 (H, W, 3)."""
        rows, cols = glyph.shape
        masks = self.atlas[glyph]
        frame = masks[..., None] * rgb[:, :, None, None, :]
        frame = frame.transpose(0, 2, 1, 3, 4).reshape(rows * self.cell_h, cols * self.cell_w, 3)

        if self.bloom > 0:
            src = rgb if glow_rgb is None else glow_rgb
            small = Image.fromarray(np.clip(src, 0, 255).astype(np.uint8), "RGB")
            glow = np.zeros_like(frame)
            for rad, wt in zip(self.bloom_radii, self.bloom_weights):
                if wt <= 0:
                    continue
                g = small.filter(ImageFilter.GaussianBlur(rad))
                g = np.asarray(g.resize((self.width, self.height), Image.BICUBIC), dtype=np.float32)
                glow += wt * g
            frame = frame + self.bloom * glow
        return np.clip(frame, 0, 255).astype(np.uint8)


def save_png(frame: np.ndarray, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(frame, "RGB").save(path, optimize=True)


def encode_video(
    render_frame: Callable[[float], np.ndarray],
    output: Path,
    width: int,
    height: int,
    fps: int,
    total_frames: int,
    crf: int = 19,
) -> None:
    if not shutil.which("ffmpeg"):
        raise RuntimeError("No se encontró ffmpeg")
    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = output.with_suffix(".tmp.mp4")
    cmd = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{width}x{height}",
        "-r", str(fps), "-i", "-", "-an",
        "-c:v", "libx264", "-preset", "slow", "-crf", str(crf),
        "-tune", "animation", "-pix_fmt", "yuv420p",
        "-g", str(fps * 2), "-movflags", "+faststart", str(tmp),
    ]
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE)
    assert proc.stdin is not None
    try:
        for i in range(total_frames):
            proc.stdin.write(render_frame(i / total_frames).tobytes())
            if (i + 1) % 30 == 0 or i + 1 == total_frames:
                print(f"  Frame {i + 1}/{total_frames} ({100 * (i + 1) / total_frames:.0f}%)", flush=True)
        proc.stdin.close()
        if proc.wait() != 0:
            raise RuntimeError("ffmpeg falló")
        os.replace(tmp, output)
    except BaseException:
        if proc.poll() is None:
            proc.kill()
        tmp.unlink(missing_ok=True)
        raise
    print(f"Video: {output} ({output.stat().st_size / 2**20:.1f} MiB)")
