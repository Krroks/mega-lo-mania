"""Datos y utilidades comunes: carga verificada de la ROM, paletas CRAM y tiles 4bpp."""
import hashlib
import struct
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
USA = "Tyrants - Fight through Time (USA).bin", "99ae974fccebfbf6f5a4738e953ad55181144a99"
JAPAN = "Mega lo Mania (Japan).bin", "66e391c69dfbe7329654550ebf4464b4f426c5a0"

PALETTE_TABLE, PALETTE_COUNT = 0x2404E, 10   # punteros a juegos de 64 colores (rutina 0x16AC)
TILESET_TABLE, TILESET_COUNT = 0x244F2, 10   # listas {ptr.l, palabras-1.w, ranura.w} (rutina 0x1776)


def load(which=USA):
    name, sha1 = which
    data = (HERE / name).read_bytes()
    if hashlib.sha1(data).hexdigest() != sha1:
        raise SystemExit(f"{name}: SHA1 inesperado; los offsets solo valen para {sha1}")
    return data


def u16(data, offset, count=1):
    return struct.unpack_from(f">{count}H", data, offset)


def u32(data, offset, count=1):
    return struct.unpack_from(f">{count}I", data, offset)


def cstr(data, offset):
    return data[offset:data.index(b"\0", offset)].decode("latin-1")


def rgb(word):
    """Color CRAM 0000BBB0GGG0RRR0 a RGB de 8 bits (escala lineal)."""
    return tuple((word >> shift & 7) * 255 // 7 for shift in (1, 5, 9))


def cram(data, index):
    """Las 64 palabras CRAM del juego de paletas `index`."""
    return u16(data, u32(data, PALETTE_TABLE + 4 * index)[0], 64)


def tileset(data, index, table=TILESET_TABLE):
    """Bloques (ptr, n_tiles, ranura) de un tileset, en orden de carga en VRAM."""
    p, blocks = u32(data, table + 4 * index)[0], []
    while (ptr := u32(data, p)[0]) != 0xFFFFFFFF:
        words, slot = u16(data, p + 4, 2)
        blocks.append((ptr, (words + 1) // 16 if ptr else 0, slot))
        p += 8
    return blocks


def tiles(data, offset, count):
    """`count` tiles 4bpp como array (count, 8, 8) de índices 0-15."""
    raw = np.frombuffer(data, np.uint8, count * 32, offset)
    return np.stack((raw >> 4, raw & 15), -1).reshape(count, 8, 8)


def tileset_tiles(data, index):
    return np.concatenate([tiles(data, p, n) for p, n, _ in tileset(data, index) if n])


def sheet(tile_array, columns=32):
    """Hoja de tiles en orden de VRAM, por filas."""
    rows = -(-len(tile_array) // columns)
    full = np.zeros((rows * columns, 8, 8), np.uint8)
    full[:len(tile_array)] = tile_array
    return full.reshape(rows, columns, 8, 8).swapaxes(1, 2).reshape(rows * 8, columns * 8)


def save(pixels, words, path, transparent=False):
    """PNG indexado: el índice de cada píxel es su posición en CRAM (línea*16 + color)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    image = Image.fromarray(np.ascontiguousarray(pixels, np.uint8), "P")
    image.putpalette([c for w in words for c in rgb(w)])
    image.save(path, **({"transparency": 0} if transparent else {}))
