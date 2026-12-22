"""Extrae islas, recursos, terreno, diseños, combate y textos a out/islands/ y out/tables/, y qué sprite usa cada cosa del mapa a out/object_sprites.json.

Cada tabla indica la rutina que la usa: de ahí sale su significado, no de los datos.
"""
import json
import re

import numpy as np

from gfx import GAME_PALETTE, SPRITE_COUNT, sprite
from rom import JAPAN, OUT, cram, cstr, load, save, tiles, u16, u32
from tilemaps import render

ISLANDS = 28
BIOMES = ["mud", "snow", "grass", "desert", "dust", "volcanic", "forest"]  # nombres descriptivos, no de la ROM
BUILDINGS = ["tower", "mine", "laboratory", "factory"]
KINDS = ["surface", "pit", "mine"]
LAYOUTS, LANDSCAPE, TERRAIN = 0x15524, 0x156E4, 0x1FEC6
RESOURCES, RESOURCES_END = 0x20716, 0x20CEE
RECIPE_GROUPS, RECIPE_TABLES = 0xA634, 0xA6D4
# El juego guarda recursos y recetas en medias unidades (0xB27A, 0xB956); aquí todo va en unidades.
AMOUNT_STEP = 50 / 2
GROUND_TILES, GROUND_COUNT, GROUND_MAP = 0x62B56, 202, 0x6C3AE
RAM_TEXT_ROM, RAM_TEXT = 0xFB2DA, 0xFF00B4   # bloque que el arranque copia a RAM (0x33C)
TERRAIN_END, FEATURE_NAMES = 0x63, {0x15: "object_a", 0x16: "resource_object", 0x17: "object_c", 0x18: "object_d"}
# Sprites del mapa de sector: registros {sprite.l, ..., x.w en +0x12, y.w en +0x14}; los de edificio, solo sprite.l.
FIXED_SPRITES, BUILDING_SPRITES, LEVELS = 0x17FEC, 0x1CC7C, 10
SECOND_SPRITE = {0x1B960: 0x1B976, 0x1B98C: 0x1B9A2, 0x1B9B8: 0x1B9CE, 0x1B9E4: 0x1B9FA}  # segunda pieza (0x18522-0x185D0)
OBJECT_C_D, TREES, BIOME_TREES, TREELESS = 0x18030, 0x180A8, 0x180B4, BIOMES.index("dust")
PIT_SPRITE, PIT_DROP = 0x1C7DA, 0x14       # se ve en el solar de la mina mientras no la hay (0x183E2-0x18414)
SKIPPED_SPRITE = 0xF7                        # 0x292E sale sin dibujarlo
MAP_PALETTE_LINE = 3                         # la del suelo (0x181E4); 0x2AEE se la copia a cada sprite


def terrain(data, index):
    """Lista de dibujo del sector (intérprete en 0x18298)."""
    p, = u32(data, TERRAIN + 4 * index)
    fixed, buildings, objects, order = [], {}, [], []   # order: en qué orden se pinta cada cosa
    while (op := data[p]) != TERRAIN_END:
        p += 1
        if op <= 0x10:                       # rasgo con posición propia
            order.append(["fixed", len(fixed)])
            fixed.append(op)
        elif op <= 0x14:                     # solar de un edificio
            order.append(["buildings", BUILDINGS[op - 0x11]])
            buildings[BUILDINGS[op - 0x11]] = [data[p], data[p + 1]]
            p += 2
        elif op <= 0x1C:                     # 0x15-0x18: un objeto; 0x19-0x1C: varios hasta 0xFF
            many, kind = op >= 0x19, op - 4 if op >= 0x19 else op
            item = {"type": FEATURE_NAMES[kind]}
            if kind == 0x16:
                item["variant"] = data[p]
                p += 1
            while not (many and data[p] == 0xFF):
                order.append(["objects", len(objects)])
                objects.append({**item, "xy": [data[p], data[p + 1]]})
                p += 2
                if not many:
                    break
            p += many
        else:
            raise ValueError(f"código de terreno {op:#x} en {p - 1:#x}")
    return {"id": index, "fixed": fixed, "buildings": buildings, "objects": objects}, order


def trees(data, island, cell, objects):
    """Sprite de cada object_a y resource_object. Es azar, pero con semilla isla*16+casilla: siempre sale igual (0x18264)."""
    biome, seed = data[0x15508 + island], island * 16 + cell
    if biome == TREELESS:                    # sin lista de árboles no dibuja ninguno (0x1844A, 0x18490)
        return [None] * len(objects)

    def step(n):
        nonlocal seed
        seed = seed * 0x805 + 0x3619 & 0xFFFF
        return seed % n

    def random(n):                           # 0x5F2A: con n par tira n+1 y, si sale n, repite con n
        if n % 2:
            return step(n)
        value = step(n + 1)
        return value if value != n else step(n)

    run = random(5)                          # cuántos árboles más repiten el último elegido
    run, left, result = 1000 if run == 4 else run, 0, []
    for item in objects:
        if item["type"] not in ("object_a", "resource_object"):
            result.append(None)
            continue
        if left == 0:                        # 0x18622
            record, = u32(data, TREES + 4 * data[BIOME_TREES + 10 * biome + random(10)])
            left = run + 1
        left -= 1
        result.append(u32(data, record)[0])
    return result


def object_sprites(data, maps, terrains, orders, elements):
    """Qué sprite pinta el juego en el mapa de cada sector (0x18298) y con qué paleta."""
    def drawn(index):
        return index if index < SPRITE_COUNT and index != SKIPPED_SPRITE else None

    def record(p):
        return drawn(u32(data, p)[0] & 0x7FFF), list(u16(data, p + 0x12, 2))

    fixed = []
    for p in u32(data, FIXED_SPRITES, 17):
        parts = [record(q) for q in (p, SECOND_SPRITE.get(p)) if q]
        fixed.append([{"sprite": index, "xy": xy} for index, xy in parts if index is not None])
    others = {name: u32(data, p)[0] for name, p in zip(("object_c", "object_d"), u32(data, OBJECT_C_D, 2))}
    pit, = u32(data, PIT_SPRITE)
    pit_elements = {e["name"] for e in elements if e["kind"] == "pit"}
    sectors = []
    for m in maps:
        for s in m["sectors"]:
            objects = terrains[s["terrain"]]["objects"]
            found = trees(data, m["id"], s["cell"], objects)
            sectors.append({"island": m["id"], "cell": s["cell"],
                            "pit": any(r["element"] in pit_elements for r in s["resources"]),  # contador 0x6D2A
                            "objects": [others.get(o["type"], t) for o, t in zip(objects, found)]})
    return {
        "source": "0x18298 (lista de dibujo), 0x18622 (árboles), 0x1CC7C (edificios), 0x2AEE (paleta)",
        "rule": "Los números son ids de gfx/sprites; null es que el juego no dibuja nada. Todo va con la línea palette_line, "
                "fija: no cambia con el equipo. El sprite se pinta con su esquina en xy menos su anchor (0, 0 si no tiene). "
                "resource_object son los árboles que desaparecen al construir el edificio cleared_by[variant]. "
                "Con la torre construida, desde pit.min_level y si el sector tiene pit, el solar de pit.building sin edificio "
                "se pinta con pit.sprite y pierde también sus árboles.",
        "palette_set": GAME_PALETTE, "palette_line": MAP_PALETTE_LINE,
        "anchors": {index: xy for index, xy in sorted(record(p) for p in u32(data, TREES, 3))} | {pit: [0, -PIT_DROP]},
        "pit": {"building": "mine", "sprite": pit, "min_level": 2},
        "cleared_by": BUILDINGS,
        "buildings_by_level": {name: [drawn(u32(data, q)[0] & 0x7FFF) for q in u32(data, p, LEVELS)]
                               for name, p in zip(BUILDINGS, u32(data, BUILDING_SPRITES, 4))},
        "fixed": fixed, "draw_order_by_terrain": orders, "sectors": sectors}


def islands(data, elements):
    names = [cstr(data, p) for p in u32(data, 0x157FE, ISLANDS)]
    p, result = RESOURCES, []
    for i, name in enumerate(names):
        grid = data[LAYOUTS + 16 * i:LAYOUTS + 16 * i + 16]
        if i < ISLANDS - 1:                  # la última isla no tiene recursos (0x6CD6)
            assert u32(data, 0x1FCA6 + 4 * i)[0] == p, f"{name}: lista de recursos descuadrada"
        sectors = []
        for cell, tile in enumerate(grid):
            if not tile:
                continue
            found = []
            if i < ISLANDS - 1:
                found = [{"element": elements[data[q]]["name"], "amount": data[q + 1] * AMOUNT_STEP}
                         for q in range(p, p + 8, 2) if data[q] != 0xFF]
                p += 8
            sectors.append({"cell": cell, "tile": tile, "terrain": data[LANDSCAPE + tile - 1], "resources": found})
        result.append({"id": i, "name": name, "epoch": min(i // 3 + 1, 10), "biome": BIOMES[data[0x15508 + i]],
                       "players": data[0x15722 + i] + 1 if i < ISLANDS - 1 else None,
                       # En la última isla salen de los hombres guardados (0x17642).
                       "opponent_men": u16(data, 0x1546E + 2 * i)[0] if i < ISLANDS - 1 else None,
                       "grid": [list(grid[r:r + 4]) for r in range(0, 16, 4)], "sectors": sectors})
    assert p == RESOURCES_END
    return result


def island_image(data, grid):
    page = np.zeros((76, 76), np.uint8)
    for r, row in enumerate(grid):
        for c, tile in enumerate(row):
            if tile:
                pixels = sprite(data, u32(data, 0x1D9D6 + 18 * (tile - 1))[0])[1]
                area = page[r * 16:r * 16 + pixels.shape[0], c * 16:c * 16 + pixels.shape[1]]
                area[pixels > 0] = pixels[pixels > 0]
    return page


def ground(data, biome):
    """Suelo del sector, recoloreado como hace 0x2CB8: pares (color nuevo, color viejo)."""
    pixels = tiles(data, GROUND_TILES, GROUND_COUNT).copy()
    if BIOMES[biome] != "dust":
        pairs = data[0x2D5A + 8 * biome:0x2D62 + 8 * biome]
        for new, old in zip(pairs[::2], pairs[1::2]):
            if new & 0x80:
                break
            pixels[pixels == old] = new
    return render(pixels, [(GROUND_MAP, 0, 0, 0x6000, 0)], data)


def recipes(data, elements, names):
    groups = [[e["name"] for e in elements[lo:hi + 1]] for lo, hi in
              (u16(data, RECIPE_GROUPS + 4 * g, 2) for g in range(10))]
    result = []
    for kind, table in zip(("shield", "defence", "offence"), u32(data, RECIPE_TABLES, 3)):
        for level, p in enumerate(u32(data, table, 10)):
            count, = u16(data, p)
            words = u16(data, p + 2, 2 * count)
            result.append({"kind": kind, "level": level + 1, "name": names[kind][level],
                           "ingredients": [{"any_of": groups[g], "amount": n / 2}
                                           for g, n in zip(words[::2], words[1::2])]})
    return groups, result


def combat(data, names):
    army = names["offence"] + ["unarmed man"]
    column = {k: u16(data, o, 11) for k, o in
              (("hit_points", 0xBEDC), ("strength", 0xBEF2), ("men", 0xBF1E))}
    return {
        "army": {"source": "0xBEDC (0xC6AA), 0xBEF2 (0xD678), 0xBF1E (0x82B2)",
                 "units": [{"name": n, **{k: v[i] for k, v in column.items()}} for i, n in enumerate(army)]},
        "defence": {"source": "0xBEB4 (0xD95E), 0xBEC8 (0xD96A), 0xBF34 (0xD0F4)",
                    "units": [{"name": n, "hit_points": h, "strength": s, "men": m} for n, h, s, m in
                              zip(names["defence"], u16(data, 0xBEB4, 10), u16(data, 0xBEC8, 10), u16(data, 0xBF34, 10))]},
        "shield_repair_points": {"source": "0xBF08 (0xD8D2)", "by_level": u16(data, 0xBF08, 10)},
        "building_hit_points_by_level": {"source": "0xBF70 (0xD8EA)", **{
            b: u16(data, p, 10) for b, p in zip(BUILDINGS, u32(data, 0xBF70, 4))}},
        "building_defence_slots": {"source": "0xBEAC (0xD204)", **dict(zip(BUILDINGS, u16(data, 0xBEAC, 4)))},
        "research_effort_by_level_minus_sector_level": {
            "source": "0xA85E (0xBA58)", **dict(zip(range(-9, 7), u16(data, 0xA85E - 18, 16)))},
        "speed_percent_by_epoch": {"source": "0x1545A (0x17A7A)", "values": u16(data, 0x1545A, 10)},
    }


def help_texts(data):
    result = []
    for entry in range(0x1FDDE, 0x1FEA6, 4):  # desde 0x1FEA6 son huecos que se rellenan en RAM
        p, = u32(data, entry)
        p = p - RAM_TEXT + RAM_TEXT_ROM if p >= RAM_TEXT else p
        codes, lines = [], []
        while data[p] < 0x20:                 # códigos previos al texto, sin descifrar
            codes.append(data[p])
            p += 1
        while line := cstr(data, p):
            lines.append(line)
            p += len(line) + 1
        result.append({"prefix_codes": codes, "text": " ".join(lines)})
    return result


def main():
    data, japan = load(), load(JAPAN)
    label = [cstr(data, p).strip() for p in u32(data, 0x1FD12, 51)]
    names = {"shield": [f"shield {n}" for n in range(1, 11)], "defence": label[10:20], "offence": label[20:30]}
    elements = [{"id": i, "name": n, "kind": KINDS[data[0xA620 + i]]} for i, n in enumerate(label[31:51])]
    groups, designs = recipes(data, elements, names)
    maps = islands(data, elements)
    # Los datos de juego deben estar también, idénticos, en la ROM japonesa.
    shared = {n: hex(japan.find(data[a:b])) for n, a, b in (
        ("layouts", LAYOUTS, LANDSCAPE), ("landscape", LANDSCAPE, 0x15722), ("players", 0x15722, 0x1573D),
        ("biomes", 0x15508, LAYOUTS), ("resources", RESOURCES, RESOURCES_END), ("recipe_groups", RECIPE_GROUPS, 0xA65C),
        ("recipes", 0xA6E0, 0xA844), ("combat", 0xBEAC, 0xBF70))}

    def dump(folder, name, value):
        path = OUT / folder / f"{name}.json"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(value, indent=1, ensure_ascii=False), encoding="utf-8")

    dump("islands", "islands", maps)
    terrains, orders = zip(*(terrain(data, i) for i in range(16)))
    dump("islands", "terrain", terrains)
    dump("", "object_sprites", object_sprites(data, maps, terrains, orders, elements))
    dump("tables", "elements", elements)
    dump("tables", "recipes", {
        "source": "0xA6D4 (0xB8F4)",
        "rule": "Cada ingrediente es un recurso al azar de any_of con cantidad suficiente en el sector. Si falta uno, "
                "lo sustituye cualquier otro recurso y el esfuerzo de investigación se duplica; si faltan dos, no hay diseño.",
        "element_groups": groups, "designs": designs})
    dump("tables", "combat", combat(data, names))
    dump("tables", "help_texts", help_texts(data))
    dump("tables", "japan_offsets", shared)
    # shortcut: textos sueltos por expresión regular, puede colarse algún dato; decodificar cada menú si hace falta.
    found = [(m.start(), m.group().decode()) for a, b in ((0x2E98, 0x3040), (0x14800, 0x16900), (0x20CEE, 0x21430),
                                                          (RAM_TEXT_ROM, 0xFB4BA))
             for m in re.finditer(rb"[A-Za-z0-9 ,.'!?:()/\-]{4,}", data[:b]) if m.start() >= a]
    (OUT / "tables" / "strings.txt").write_text("".join(f"{o:06X} {s}\n" for o, s in found), encoding="utf-8")

    palette = cram(data, GAME_PALETTE)
    images = [island_image(data, m["grid"]) for m in maps]
    for m, image in zip(maps, images):
        save(image, palette, OUT / "islands" / f"{m['id'] + 1:02d}_{m['name'].lower()}.png", transparent=True)
    save(np.vstack([np.hstack(images[r:r + 7]) for r in range(0, ISLANDS, 7)]), palette, OUT / "islands" / "all.png")
    for i, biome in enumerate(BIOMES):
        save(ground(data, i), palette, OUT / "islands" / f"ground_{biome}.png")
    print(f"tables: {len(maps)} islas, {sum(len(m['sectors']) for m in maps)} sectores, {len(designs)} diseños; "
          f"en la ROM japonesa: {shared}")


if __name__ == "__main__":
    main()
