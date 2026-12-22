"""Monta las pantallas completas (tiles + tilemap + paleta) en out/screens/."""
import json

import numpy as np

from rom import OUT, cram, load, save, tiles, tileset_tiles, u16

INTRO_TILES = [(0x29ED6, 411), (0x2D236, 489), (0x30F56, 170)]  # tabla 0x1904
VIRGIN_LOGO = 0x64496, 414

# nombre: (código, tileset o bloque (ptr, n), paleta, capas de fondo a frente)
# capa: (tilemap, fila, columna, atributos que suma el código, primer tile). Rutinas 0x1968 y 0x19D2.
SCREENS = {
    "map_background": (0x5D0, 3, 2, [(0x6B0E6, 0, 0, 0x0000, 0)]),
    "sunset": (0x466, 1, 2, [(0x6BA4A, 0, 0, 0x0000, 0)]),
    "player_select": (0x1452, 2, 2, [(0x6CD32, 0, 0, 0x8000, 1)]),
    "intro_art": (0x118C, 0, 0, [(0x69472, 4, 6, 0xA000, 0x137), (0x6915E, 4, 6, 0x8000, 0)]),
    "intro_text1": (0x1824, INTRO_TILES[0], 0, [(0x6996A, 0, 0, 0xC000, 0)]),
    "intro_text2": (0x1824, INTRO_TILES[1], 0, [(0x6A13E, 0, 0, 0xC000, 0)]),
    "intro_text3": (0x1824, INTRO_TILES[2], 0, [(0x6A912, 0, 0, 0xC000, 0)]),
    "title": (0xD3A, 8, 8, [(0x6DE6A, 1, 0, 0xE000, 0), (0x69786, 16, 0, 0xE000, 0x2F)]),
    "ending": (0x136C, 6, 4, [(0x6898A, 4, 6, 0xA000, 0x175), (0x681B6, 4, 6, 0x8000, 0)]),
    "region_lock": (0xCF6, 9, 9, [(0x6F280, 3, 0, 0x8000, 0)]),
    # Ninguna llamada directa en la ROM USA lleva a 0xA78, pero sus gráficos siguen dentro.
    "virgin_logo_unused": (0xA78, VIRGIN_LOGO, 7, [(0x6D696, 3, 0, 0x8000, 0)]),
}


def render(vram, layers, data, height=30, width=40):
    """Compone las capas como el VDP: primero celdas de baja prioridad y luego de alta."""
    page = np.zeros((height * 8, width * 8), np.uint8)
    for priority in (0, 1):
        for tilemap, row, col, attributes, base in layers:
            w, h = u16(data, tilemap, 2)
            for n, cell in enumerate(u16(data, tilemap + 4, w * h)):
                y, x = row + n // w, col + n % w
                word = cell & 0xF800 | attributes
                if word >> 15 != priority or y >= height or x >= width:
                    continue
                tile = vram[(cell & 0x7FF) + base]
                tile = tile[::-1] if word & 0x1000 else tile
                tile = tile[:, ::-1] if word & 0x0800 else tile
                area = page[y * 8:y * 8 + 8, x * 8:x * 8 + 8]
                area[tile > 0] = tile[tile > 0] + (word >> 13 & 3) * 16
    return page


def main():
    data, out, info = load(), OUT / "screens", {}
    for name, (code, source, palette, layers) in SCREENS.items():
        vram = tileset_tiles(data, source) if isinstance(source, int) else tiles(data, *source)
        save(render(vram, layers, data), cram(data, palette), out / f"{name}.png")
        info[name] = {"code": hex(code), "tileset": source if isinstance(source, int) else hex(source[0]),
                      "palette_set": palette, "tilemaps": [hex(layer[0]) for layer in layers]}
        for tilemap, *_ in layers:
            w, h = u16(data, tilemap, 2)
            cells = u16(data, tilemap + 4, w * h)
            (out / f"tilemap_{tilemap:05x}.csv").write_text(
                "\n".join(",".join(f"{c:04X}" for c in cells[r * w:r * w + w]) for r in range(h)) + "\n")
    (out / "screens.json").write_text(json.dumps(info, indent=1), encoding="utf-8")
    print(f"tilemaps: {len(info)} pantallas")


if __name__ == "__main__":
    main()
