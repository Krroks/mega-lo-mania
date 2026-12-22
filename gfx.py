"""Extrae tilesets, sprites, objetos animados y fuentes a out/gfx/ y out/fonts/ (PNG indexados + JSON)."""
import json
import struct

import numpy as np

from rom import OUT, TILESET_COUNT, cram, load, save, sheet, tiles, tileset, tileset_tiles, u16, u32

SPRITE_TABLE, SPRITE_COUNT = 0x713F2, 501    # {ptr.l, ancho.w, alto.w} en tiles; límite en 0x2BC0
TILE_AREA = 0x25696, 0x67E36                 # gráficos contiguos sin comprimir
TILESET_PALETTE = {0: 0, 1: 2, 2: 2, 3: 2, 4: 2, 5: 2, 6: 4, 7: 5, 8: 8, 9: 9}
GAME_PALETTE = 2
OBJECTS, OBJECT_COUNT = 0x6FA54, 462         # {ranura.w, ancho.w | volteo, alto.w, x.w, y.w}; límite en 0x1BE2
EPOCH_SETS, EPOCH_COUNT = 0x2DF2, 11         # gráficos extra de cada época; el 10 es el de Megalomania (0x2DC2)
TEAM_LINES = 4                               # el juego dibuja cada equipo con una línea de la paleta 2
OBJECT_LINES = {                             # línea fija que pone el código al crear el objeto (0x105C-0x1164, 0x31D2, 0x32A6)
    "tileset6": {**dict.fromkeys(range(409, 448), 3), 440: 2},
    "tileset7": {440: 1, 458: 0, 459: 2}, "tileset8": {440: 1, 459: 2}}
CANVAS_SLOT = 22                             # hueco de VRAM que el juego dibuja en marcha (0x4EC6): sin imagen fija
NAME_FONT = 0x5FCB6, 59                      # letras y marco de la pantalla del nombre (0x4F46)
AZ, DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "0123456789"
FONTS = {  # carácter -> sprite, identificados a la vista en sprites_sheet.png
    "large": {**dict(zip(AZ, range(0, 26))), **dict(zip(DIGITS + "/", range(52, 63))), "Ä": 489, "Ö": 490, "Ü": 491},
    "small": {**dict(zip(AZ, range(26, 52))), **dict(zip(DIGITS, range(65, 75))), "Ä": 492, "Ö": 493, "Ü": 494},
    "digits_blue": dict(zip(DIGITS, range(333, 343))),
    "digits_white": dict(zip(DIGITS, range(343, 353))),
    "digits_orange": dict(zip(DIGITS, range(353, 363))),
    "digits_yellow": dict(zip(DIGITS, range(363, 373))),
    "digits_large_white": dict(zip(DIGITS, range(384, 394))),
}


def sprite(data, index):
    ptr, = u32(data, SPRITE_TABLE + 8 * index)
    w, h = u16(data, SPRITE_TABLE + 8 * index + 4, 2)
    # Tiles por columnas, como los sprites del VDP (bucles de 0x2C04).
    return ptr, tiles(data, ptr, w * h).reshape(w, h, 8, 8).transpose(1, 2, 0, 3).reshape(h * 8, w * 8)


def objects(data, blocks):
    """{id: (píxeles, x, y, deducido)} de los objetos cuya ranura carga esta lista de bloques (rutina 0x2088)."""
    slots, inferred, count = {}, set(), 0
    for (_, n, slot), previous in zip(blocks, [None] + [b[2] for b in blocks]):
        # Un bloque sin puntero reserva la ranura de los siguientes. Dos listas repiten ranura (696 y 738) donde
        # los objetos esperan las siguientes: parece una errata, y el juego nunca llega a cargar esos fotogramas.
        while slot and slot in slots and n:  # la 0 no la usa ningún objeto
            slot += 2
            inferred.add(slot)
        slots[slot] = count
        count += n
    vram, found = np.concatenate([tiles(data, p, n) for p, n, _ in blocks if n]), {}
    for i, ptr in enumerate(u32(data, OBJECTS, OBJECT_COUNT)):
        slot, w, h, x, y = struct.unpack_from(">3H2h", data, ptr)
        flip, w = w & 0x800, w & 0x7FF
        tile = slots.get(slot, count)
        if slot == CANVAS_SLOT or tile + w * h > count:    # si no cabe, lo carga otra lista
            continue
        page = np.zeros((h * 8, w * 8), np.uint8)
        for top in range(0, h, 4):           # el VDP admite sprites de 4x4 tiles como mucho
            for left in range(0, w, 4):
                ph, pw = min(4, h - top), min(4, w - left)
                page[top * 8:(top + ph) * 8, left * 8:(left + pw) * 8] = (
                    vram[tile:tile + pw * ph].reshape(pw, ph, 8, 8).transpose(1, 2, 0, 3).reshape(ph * 8, pw * 8))
                tile += pw * ph
        found[i] = page[:, ::-1] if flip else page, x, y, slot in inferred
    return found


def contact(images, columns=16, cell=64):
    """Cuadrícula por id; los que no caben en su celda van aparte, en una última fila y por orden de id."""
    rows = -(-len(images) // columns)
    large = [im for im in images if max(im.shape) > cell]
    page = np.zeros((rows * cell + max((im.shape[0] for im in large), default=0), columns * cell), np.uint8)
    spots = [(i // columns * cell, i % columns * cell, im) for i, im in enumerate(images) if max(im.shape) <= cell]
    x = 0
    for im in large:
        spots.append((rows * cell, x, im))
        x += im.shape[1]
    for y, x, im in spots:
        page[y:y + im.shape[0], x:x + im.shape[1]] = im
    return page


def in_line(pixels, line):
    return np.where(pixels > 0, pixels + 16 * line, 0).astype(np.uint8)


def main():
    data, out = load(), OUT / "gfx"
    game = cram(data, GAME_PALETTE)

    start, end = TILE_AREA
    save(sheet(tiles(data, start, (end - start) // 32)), game, out / "all_tiles.png")
    sets = []
    for i in range(TILESET_COUNT):
        save(sheet(tileset_tiles(data, i)), cram(data, TILESET_PALETTE[i]), out / f"tileset{i}.png")
        sets.append([{"offset": hex(p), "tiles": n, "slot": s} for p, n, s in tileset(data, i)])

    sprites, index = [], []
    for i in range(SPRITE_COUNT):
        ptr, pixels = sprite(data, i)
        assert start <= ptr and ptr + pixels.size // 2 <= end, f"sprite {i} fuera de la zona de gráficos"
        save(pixels, game, out / "sprites" / f"{i:03d}.png", transparent=True)
        sprites.append(pixels)
        index.append({"id": i, "offset": hex(ptr), "width": pixels.shape[1], "height": pixels.shape[0]})
    for line in range(TEAM_LINES):
        save(in_line(contact(sprites), line), game, out / f"sprites_sheet{f'_line{line}' if line else ''}.png")

    seen, object_index = {}, {}
    sources = [(f"tileset{i}", tileset(data, i), TILESET_PALETTE[i]) for i in range(TILESET_COUNT)]
    sources += [(f"epoch{i + 1:02d}", tileset(data, i, EPOCH_SETS), GAME_PALETTE) for i in range(EPOCH_COUNT)]
    for source, blocks, palette in sources:
        found = objects(data, blocks)
        lines = OBJECT_LINES.get(source, {})
        found = {i: (in_line(f[0], lines.get(i, 0)), *f[1:]) for i, f in found.items()}
        for i, (pixels, x, y, inferred) in found.items():
            key = i, palette, pixels.tobytes()
            if key not in seen:
                seen[key] = f"{i:03d}_{source}"
                save(pixels, cram(data, palette), out / "objects" / f"{seen[key]}.png", transparent=True)
                object_index[seen[key]] = {"id": i, "x": x, "y": y, "width": pixels.shape[1],
                                           "height": pixels.shape[0], "sets": [],
                                           "palette_set": palette, "palette_line": lines.get(i, "equipo" if palette == GAME_PALETTE else None),
                                           **({"inferred": True} if inferred else {})}
            object_index[seen[key]]["sets"].append(source)
        if found:
            for line in range(TEAM_LINES if palette == GAME_PALETTE else 1):
                save(in_line(contact([f[0] for f in found.values()]), line), cram(data, palette),
                     out / f"objects_{source}{f'_line{line}' if line else ''}.png")
    exported = {k[0] for k in seen}
    missing = {i: "lienzo que el juego dibuja en marcha" if u16(data, p)[0] == CANVAS_SLOT else "ninguna lista carga sus gráficos"
               for i, p in enumerate(u32(data, OBJECTS, OBJECT_COUNT)) if i not in exported}

    save(sheet(tiles(data, *NAME_FONT)), game, OUT / "fonts" / "name_entry_tiles.png")
    for name, chars in FONTS.items():
        glyphs = [sprites[i] for i in chars.values()]
        h, w = (max(g.shape[axis] for g in glyphs) for axis in (0, 1))
        strip = np.zeros((h, w * len(glyphs)), np.uint8)
        for n, g in enumerate(glyphs):
            strip[:g.shape[0], n * w:n * w + g.shape[1]] = g
        save(strip, game, OUT / "fonts" / f"{name}.png", transparent=True)
    (OUT / "fonts" / "fonts.json").write_text(json.dumps(
        {name: {"cell": [max(sprites[i].shape[1] for i in c.values()), max(sprites[i].shape[0] for i in c.values())],
                "chars": "".join(c), "sprites": list(c.values())} for name, c in FONTS.items()},
        indent=1, ensure_ascii=False), encoding="utf-8")

    (out / "gfx.json").write_text(json.dumps({"tilesets": sets, "sprites": index, "objects": object_index, "objects_missing": missing}, indent=1), encoding="utf-8")
    print(f"gfx: {(end - start) // 32} tiles, {len(sets)} tilesets, {len(index)} sprites, "
          f"{len(exported)} objetos (sin imagen: {len(missing)}), {len(FONTS) + 1} fuentes")


if __name__ == "__main__":
    main()
