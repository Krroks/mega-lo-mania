"""Saca de la ROM japonesa la portada de Mega lo Mania: out/ solo trae la de Tyrants. Deja title_mega.png junto al juego."""
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from rom import JAPAN, load, save, tiles, tileset, u16, u32  # noqa: E402
from tilemaps import render  # noqa: E402

data = load(JAPAN)
vram = np.concatenate([tiles(data, ptr, n) for ptr, n, _ in tileset(data, 8, 0x24C20) if n])
palette = u16(data, u32(data, 0x2477C + 4 * 8)[0], 64)
layers = [(0x68434, 1, 0, 0xE000, 0), (0x646B4, 17, 0, 0xE000, 0x4F)]
save(render(vram, layers, data)[:224], palette, HERE / "title_mega.png")
print("title_mega.png")
