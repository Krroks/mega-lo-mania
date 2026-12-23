"""Prepara en out_sistemas/juego/ lo que godot_game usa en vez de lo de Mega Drive, con las mismas rutas que en out/.

Uso: python sistemas/juego.py   (después de extraer Mega Drive, Amiga, DOS y FM Towns)
Los dibujos VGA de DOS se recortan con el tamaño y el sitio del de Mega Drive al que sustituyen. indice.json lista las imágenes
y dónde va cada borde del sector. Los soldados y los iconos no se tocan: son el mismo dibujo en los dos sistemas.
"""
import json
import shutil
import struct
import wave

import numpy as np
from PIL import Image, ImageFilter

from comun import HERE, OUT, save_json, save_wav

MEGA, VGA, ENGLISH, ROOT = HERE / "out", OUT / "dos/comun/imagenes", OUT / "dos/ingles/imagenes", OUT / "juego"
BIOMES = ["mud", "snow", "grass", "desert", "dust", "volcanic", "forest"]   # el orden de las paletas de terreno (0x1D81)
LINES = 1, 3, 2, 0                      # línea de paleta de Mega Drive de los equipos 1 a 4 de DOS: rojo, verde, amarillo y azul
GAME_COLORS = 11, 12, 13                # las tres entradas que cambian con el equipo
BUILDINGS = {"tower": 0, "mine": 64, "laboratory": 128, "factory": 192}     # columna en MUILDS; cada nivel es una fila de 60
SCENERY = {222: (256, 118, 47, 24), 223: (96, 119, 22, 20), 224: (128, 114, 17, 24), 225: (160, 114, 22, 26),
           226: (192, 116, 22, 26), 248: (304, 14, 8, 6), 249: (304, 1, 15, 13)}   # M.EXE, tabla de 0x1AFA
# Bordes del sector (M.EXE, tabla de 0x1AD8): recorte en MEATURES y sitio, en el orden de "fixed" de object_sprites.json.
EDGES = [(96, 96, 124, 18, 49, 13), (80, 11, 159, 36, 37, 156), (0, 0, 31, 101, 192, 59), (32, 0, 42, 94, 1, 66),
         (272, 43, 40, 43, 173, 16), (80, 47, 48, 49, 1, 17), (288, 86, 28, 32, 196, 160), (224, 79, 37, 32, 0, 160),
         (48, 101, 40, 43, 173, 16), (240, 11, 28, 32, 196, 160), (128, 47, 48, 49, 1, 17), (224, 111, 17, 32, 0, 160),
         (176, 47, 48, 49, 1, 17), (0, 101, 40, 43, 173, 16), (224, 47, 37, 32, 0, 160), (272, 11, 28, 32, 196, 160)]
FACES = {1: (1, 0, 315), 3: (2, 64, 315), 2: (3, 112, 316), 4: (4, 159, 315)}   # objeto -> equipo de DOS y sitio en MCONS
MOUTHS = {481: (1, 240, 314), 482: (1, 256, 315), 485: (2, 240, 326), 486: (2, 256, 326),   # lo mismo por sprite
          483: (3, 240, 341), 484: (3, 256, 341), 487: (4, 238, 354), 488: (4, 254, 354)}
FLYERS = [*range(292, 296), *range(305, 309), *range(317, 322)]   # aviones y misiles; lo demás de MRMIES es igual que en ARMIES
# Grabación de cada efecto de Mega Drive, según las tablas de FM Towns (MLM.EXP: disparo 0x8DCF4, impacto 0x8DE54,
# muerte 0x8DBA4, y las funciones sfx_*). Suena la de Amiga, que es la misma con su velocidad original.
SAMPLES = {"GRUNT1d": [0x61, 0x62], "throw": [0x6B, 0x4D, 0x4C], "cannon2": [0x54, 0x55, 0x56, 0x57, 0x53, 0x4F, 0x50, 0x51],
           "wwind2": [0x65], "laser2b": [0x5E, 0x5F, 0x60], "musk": [0x58], "machinegun": [0x4E], "missile1d": [0x66],
           "harearg2B": [0x63, 0x67], "harearg3b": [0x64, 0x68], "xplo": [0x5B, 0x5C, 0x5D], "stick1": [0x52, 0x6C, 0x6D],
           "spit2": [0x5A, 0x59], "beamin": [0x69], "beamout": [0x6A]}
JET, JET_PITCH = 0x59, 2 ** (10 / 12)   # el reactor es el motor del biplano diez semitonos más agudo (sfx_planetl8)
SONGS = {0x77: "warintro", 0x8B: "music"}   # portada y atardecer; la de la partida solo está en Mega Drive


def rgba(path):
    """RGBA de una hoja; el color 0 de cada paleta de 16 es el transparente."""
    image = Image.open(path)
    pixels = np.array(image.convert("RGBA"))
    if image.mode == "P":
        pixels[np.array(image) % 16 == 0] = 0
    return pixels


def shape(pixels):
    return pixels[..., 3] > 0


def crop(sheet, x, y, width, height):
    """Recorte que puede salirse de la hoja: lo de fuera es transparente."""
    page = np.zeros((height, width, 4), np.uint8)
    top, left = max(-y, 0), max(-x, 0)
    piece = sheet[y + top:y + height, x + left:x + width]
    page[top:top + piece.shape[0], left:left + piece.shape[1]] = piece
    return page


def place(mask, sheet, x, y, reach=12, least=0.8):
    """Sitio de la hoja, cerca de (x, y), donde mejor encaja una silueta."""
    def fit(at):
        other = shape(crop(sheet, *at, mask.shape[1], mask.shape[0]))
        return (mask & other).sum() / (mask | other).sum()
    best = max(((x + dx, y + dy) for dy in range(-reach, reach + 1) for dx in range(-reach, reach + 1)), key=fit)
    assert fit(best) >= least, f"{best}: solo encaja un {fit(best):.0%}"
    return best


class Images:
    def __init__(self):
        self.names = []

    def save(self, pixels, name):
        path = ROOT / name
        path.parent.mkdir(parents=True, exist_ok=True)
        Image.fromarray(pixels).save(path)
        self.names.append(name)


def buildings(images, levels):
    """La casilla entera de DOS, con su sombra, apoyada donde se apoya el de Mega Drive (o arriba del todo, si es más alto)."""
    vga = rgba(VGA / "MUILDS.png")
    for building, column in BUILDINGS.items():
        for level, sprite in enumerate(levels[building]):
            if sprite is None:
                continue
            cell = vga[60 * level:60 * level + 60, column:column + 64]
            (left, bottom), (x, y) = (walls(pixels) for pixels in (rgba(MEGA / f"gfx/sprites/{sprite:03d}.png"), cell))
            images.save(np.pad(cell, ((max(bottom - y, 0), 0), (max(left - x, 0), 0), (0, 0))), f"gfx/sprites/{sprite:03d}.png")


def walls(pixels):
    """Borde izquierdo y base de un edificio, sin contar la sombra, que es negra."""
    lit = shape(pixels) & (pixels[..., :3].max(2) > 0)
    return np.flatnonzero(lit.any(0))[0], np.flatnonzero(lit.any(1))[-1]


def scenery(images, fixed):
    """Árboles, rocas y cráter en el sitio de los de Mega Drive; los bordes, enteros y en el sitio de DOS."""
    sheet, edges = rgba(VGA / "MEATURES.png"), rgba(VGA / "MEATURES_bordes.png")
    for sprite, (x, y, width, height) in SCENERY.items():
        old = shape(rgba(MEGA / f"gfx/sprites/{sprite:03d}.png"))
        alone = np.zeros_like(sheet)
        alone[y:y + height, x:x + width] = sheet[y:y + height, x:x + width]
        left, top = place(old, alone, x, y, 8, 0.7)
        left, top = min(left, x), min(top, y)       # entero, aunque sobresalga del de Mega Drive
        images.save(crop(alone, left, top, x + width - left, y + height - top), f"gfx/sprites/{sprite:03d}.png")
    places = {}
    for parts, (x, y, width, height, *at) in zip(fixed, EDGES):
        for i, part in enumerate(parts):    # Mega Drive parte algunos en dos: el segundo se queda vacío
            images.save(crop(edges, x, y, width, height) if i == 0 else np.zeros((1, 1, 4), np.uint8), f"gfx/sprites/{part['sprite']:03d}.png")
            places[f"{part['sprite']}"] = at
    return places


def faces(images, names):
    for folder, table in (("objects", FACES), ("sprites", MOUTHS)):
        for number, (team, x, y) in table.items():
            name = f"gfx/{folder}/{names[number] if folder == 'objects' else f'{number:03d}'}.png"
            old = rgba(MEGA / name)
            new = crop(rgba(VGA / f"MCONS_cara{team}.png"), x, y, old.shape[1], old.shape[0])
            if folder == "sprites":         # alrededor de cada boca asoman las vecinas
                new[~shape(old)] = 0
                new[:, :-x % 16] = 0
                assert shape(new).sum() > 90, f"{name}: boca vacía"
            images.save(new, name)


def flyers(images, names):
    plain = rgba(VGA / "ARMIES.png")
    for number in FLYERS:
        name = names[number]
        old = rgba(MEGA / f"gfx/objects/{name}.png")
        row = 192 if number < 300 else 224 if number < 310 else 256
        columns = 0, 32, 64, 96, 128, 160, 192, 208
        best = max((score(old, plain, x, y) for x in columns for y in range(row, row + 16, 1)), key=lambda s: s[0])
        assert best[0] > 0.8, f"{name}: solo coincide un {best[0]:.0%}"
        for team, line in enumerate(LINES, 1):
            new = crop(rgba(VGA / f"MRMIES_equipo{team}.png"), *best[1], old.shape[1], old.shape[0])
            images.save(new, f"gfx/objects/{name}_line{line}.png")


def score(old, sheet, x, y):
    other = shape(crop(sheet, x, y, old.shape[1], old.shape[0]) * (crop(sheet, x, y, old.shape[1], old.shape[0])[..., :3].max(2) > 0)[..., None])
    mask = shape(old) & (old[..., :3].max(2) > 0)
    return (mask & other).sum() / max((mask | other).sum(), 1), (x, y)


def islands(images):
    """Suelo de cada bioma y mapas de las islas, montados casilla a casilla como en tables.py."""
    old = [rgba(MEGA / f"gfx/sprites/{87 + tile:03d}.png") for tile in range(1, 62)]
    sheets = [rgba(VGA / f"MMALLMAP_terreno{i}.png") for i in range(7)]
    for i, biome in enumerate(BIOMES):
        images.save(rgba(VGA / f"MTSLABS_terreno{i}.png"), f"islands/ground_{biome}.png")
    for island in json.loads((MEGA / "islands/islands.json").read_text(encoding="utf-8")):
        page = np.zeros((76, 76, 4), np.uint8)
        for r, row in enumerate(island["grid"]):
            for c, tile in enumerate(row):
                if tile:
                    height, width = old[tile - 1].shape[:2]
                    piece = crop(sheets[BIOMES.index(island["biome"])], (tile - 1) % 10 * 32, (tile - 1) // 10 * 22, width, min(height, 22))
                    area = page[r * 16:r * 16 + piece.shape[0], c * 16:c * 16 + width]
                    area[shape(piece)] = piece[shape(piece)]
        images.save(page, f"islands/{island['id'] + 1:02d}_{island['name'].lower()}.png")


def screens(images):
    """De 200 líneas a 224: cada una se coloca donde el juego espera el horizonte, el suelo o los textos."""
    def page(source, top):
        pixels = np.array(Image.open(source).convert("RGBA"))[:200]
        return np.pad(pixels, ((top, 24 - top), (0, 0), (0, 0))) | np.array([0, 0, 0, 255], np.uint8)
    # Los bordes del sector llevan pintado su trozo de cielo: solo casa con 20 líneas por encima. En ellas la nebulosa se apaga
    # y las estrellas son las de las primeras líneas, giradas para que no se vean repetidas.
    sky = page(VGA / "MTARFLD.png", 20)
    first = sky[20:40, :, :3]
    calm = np.array(Image.fromarray(first).filter(ImageFilter.MedianFilter(13)))
    stars = first.max(2) > calm.max(2) + 40
    sky[:20, :, :3] = calm[::-1] * np.linspace(0, 1, 20)[:, None, None]
    sky[:20, :, :3][stars[::-1, ::-1]] = first[::-1, ::-1][stars[::-1, ::-1]]
    sky[220:] = sky[219:215:-1]
    images.save(sky, "screens/map_background.png")
    images.save(page(VGA / "MUNRISE.png", 24), "screens/sunset.png")
    images.save(page(VGA / "MONSCR.png", 12), "screens/ending.png")
    source, select = page(ENGLISH / "MELECT.png", 0), np.zeros((224, 320, 4), np.uint8)
    select[..., 3] = 255
    select[:23] = source[:23]
    for i in range(4):
        select[37 + 48 * i:78 + 48 * i] = source[27 + 44 * i:68 + 44 * i]
    images.save(select, "screens/player_select.png")
    images.save(crop(rgba(ENGLISH / "M19E.png"), 96, 192, 128, 40), "gfx/objects/440_tileset8.png")   # Sensible Software
    if (HERE / "godot_game/title_mega.png").exists():       # portada: solo cambia el logo
        title, logo = rgba(HERE / "godot_game/title_mega.png"), crop(rgba(VGA / "MH.png"), 0, 0, 320, 40)
        title[130:180] = 0, 0, 0, 255
        title[137:177][shape(logo)] = logo[shape(logo)]
        images.save(title, "screens/title_mega.png")


def samples(path):
    """Muestras de un WAV entre -1 y 1, una columna por canal, y su frecuencia."""
    with wave.open(str(path)) as w:
        raw, rate = w.readframes(w.getnframes()), w.getframerate()
        data = np.frombuffer(raw, np.uint8) / 128.0 - 1 if w.getsampwidth() == 1 else np.frombuffer(raw, "<i2") / 32768
        return data.reshape(-1, w.getnchannels()), rate


def loudness(data, rate):
    """Valor eficaz de la décima de segundo más fuerte; sin la componente continua, que no se oye."""
    power = np.pad(((data - data.mean(0)) ** 2).mean(1), (0, rate // 10))
    return np.sqrt(np.convolve(power, np.ones(rate // 10) / (rate // 10), "valid").max())


def sounds():
    """Cada sonido suena tan fuerte como el que sustituye, o lo que quepa sin saturar."""
    table = json.loads((MEGA / "audio/audio.json").read_text(encoding="utf-8"))
    songs = {e["order"]: e["file"] for e in table["songs"]}     # las voces ("effects") repiten números de los efectos
    files = {e["id"]: e["file"] for kind in ("fm_effects", "drum_sequences") for e in table[kind]}
    chosen = [(songs[song], OUT / f"amiga/musica/{name}.wav", 1) for song, name in SONGS.items()]
    chosen += [(e["file"], OUT / f"fm-towns/voces/seq{e['id']:02d}.wav", 1) for e in table["effects"]]
    for name, numbers in SAMPLES.items():
        source = OUT / (f"fm-towns/efectos/{name}.wav" if name.startswith("beam") else f"amiga/efectos/{name}.wav")
        chosen += [(files[n], source, JET_PITCH if n == JET else 1) for n in numbers]
    assert len({name for name, *_ in chosen}) == len(chosen), "un sonido con dos sustitutos"
    for name, source, pitch in chosen:
        (old, old_rate), (new, rate) = samples(MEGA / f"audio/{name}.wav"), samples(source)
        song = name.startswith("music/")
        gain = np.sqrt((old ** 2).mean() / (new ** 2).mean()) if song else loudness(old, old_rate) / loudness(new, rate)
        new = new * min(gain, 0.99 / np.abs(new).max())
        path = ROOT / f"audio/{name}.wav"
        save_wav(np.pad(new, ((0, len(new) % 2), (0, 0))), round(rate * pitch), path)
        if song:                            # se repite entera: Godot lo lee del trozo "smpl"
            data = path.read_bytes() + b"smpl" + struct.pack("<16I", 60, 0, 0, 0, 60, 0, 0, 0, 1, 0, 0, 0, 0, len(new) - 1, 0, 0)
            path.write_bytes(data[:4] + struct.pack("<I", len(data) - 8) + data[8:])
    return len(chosen)


def main():
    table = json.loads((MEGA / "object_sprites.json").read_text(encoding="utf-8"))
    names = {}
    for name, entry in json.loads((MEGA / "gfx/gfx.json").read_text(encoding="utf-8"))["objects"].items():
        names.setdefault(entry["id"], name)
    shutil.rmtree(ROOT, ignore_errors=True)     # el juego usa cualquier sonido que encuentre aquí
    images = Images()
    buildings(images, table["buildings_by_level"])
    places = scenery(images, table["fixed"])
    faces(images, names)
    flyers(images, names)
    islands(images)
    screens(images)
    count = sounds()
    assert len(images.names) == len(set(images.names))
    save_json({"images": images.names, "places": places}, ROOT / "indice.json")
    print(f"juego: {len(images.names)} imágenes y {count} sonidos")


if __name__ == "__main__":
    main()
