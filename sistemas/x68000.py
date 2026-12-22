"""Extrae los recursos de la versión de Sharp X68000 (dos disquetes .DIM).

Uso: python sistemas/x68000.py   ->   out_sistemas/x68000/
"""
import re
import struct

import numpy as np

from chips import STOP, Machine, finish_sound, one_pass, register_writes, render, save_all
from comun import Inventory, fat12, open_image, save_png
from sprites import SPRITES, save_sprites, widths

ARCHIVE = "Mega-Lo-Mania_Sharp-X68000_EN.zip"
DISKS = "6a7699f954d42f2cc4bfee419802a4d881b56aca", "8207b0cd6fd43159a55d35daad45300c8958fd93"
SHEETS = {"X" + name.replace("SMALLMAP", "SMALLMP"): name for name in SPRITES}
ADPCM_RATE = 15625
OPM_CLOCK, OPM_RATE = 4_000_000, 62500
DRIVER = {"canción": 0x6E, "tic": 0x4EA, "efecto": 0x1EE, "tic de efecto": 0x342}   # MUSDRV4.X
VOICES, TEMPO, EFFECT_TICK = 0xC0E, 0xC03, 64 * (1024 - 0x264) / OPM_CLOCK   # temporizadores B y A del YM2151
WHITE, BLACK, BLUE = (255, 255, 255), (0, 0, 0), (0, 0, 255)
LOGOS = {  # colores que OPED.X cambia después de cargarlos (0x28F8 y 0x2AE6)
    "IMGLOGO2": {12: BLACK, 14: WHITE},
    "IMG_LOGO": {0: WHITE, 12: WHITE, 13: BLUE, 14: BLACK},
}
STEPS = [16 * 11 ** i // 10 ** i for i in range(49)]
STEP_CHANGE = [-1, -1, -1, -1, 2, 4, 6, 8]


def gcv(data):
    """Pantalla GCV: paleta RGB de 4 bits y, por columnas de 8 píxeles y planos, tiradas RLE (OPED.X 0x35EE)."""
    assert data[:12] == b"GCV1.00\1\x10\0\0\0" and struct.unpack_from("<I", data, 12)[0] == len(data) - 24
    columns, height = data[20], data[21] | data[22] << 8
    pixels, at, overrun = np.zeros((height, columns * 8), np.uint8), 0x48, 0
    for x in range(columns):
        for plane in range(4):
            column = b""
            while len(column) < height:
                n, at = data[at], at + 1
                if n < 128:
                    assert n
                    column, at = column + data[at:at + n], at + n
                else:
                    column, at = column + data[at:at + 1] * (n - 127), at + 1
            overrun = max(overrun, len(column) - height)  # MEND02 se pasa una fila en algunas; el original también
            bits = np.unpackbits(np.frombuffer(column[:height], np.uint8)[:, None], axis=1)
            pixels[:, x * 8:x * 8 + 8] |= bits << plane
    assert at == len(data) and overrun <= 1
    return pixels, [tuple(c * 17 for c in data[i:i + 3]) for i in range(0x18, 0x48, 3)]


def sheet(images, table, sizes, wide):
    """Sprites de un .IMG: 4 planos en palabras de 16 bits, con los píxeles doblados a lo ancho salvo en la fuente."""
    starts, sprites = np.frombuffer(table, ">u4").tolist(), []
    assert len(starts) == len(sizes)
    for a, b, width in zip(starts, starts[1:] + [len(images)], sizes):
        words = -(-width // (16 if wide else 8))
        planes = np.frombuffer(images[a:b], ">u2").reshape(-1, words, 4)
        bits = planes[..., None] >> np.arange(15, -1, -1, dtype=np.uint16) & 1
        pixels = sum(bits[:, :, p] << p for p in range(4)).reshape(len(planes), -1).astype(np.uint8)
        if not wide:
            assert (pixels[:, ::2] == pixels[:, 1::2]).all()
            pixels = pixels[:, ::2]
        sprites.append(pixels[:, :width])
    return sprites


def adpcm(data):
    """ADPCM de 4 bits del MSM6258: int16."""
    signal, step, out = 0, 0, np.empty(len(data) * 2, np.int16)
    for i, byte in enumerate(data):
        for k, code in enumerate((byte & 15, byte >> 4)):
            size = STEPS[step]
            change = size // 8 + (size if code & 4 else 0) + (size // 2 if code & 2 else 0) + (size // 4 if code & 1 else 0)
            signal = max(-2048, min(2047, signal - change if code & 8 else signal + change))
            step = max(0, min(48, step + STEP_CHANGE[code & 7]))
            out[i * 2 + k] = signal * 16
    return out


def team_palettes(program, palette):
    """OPED.X tiñe MEND02 con cuatro colores (1, 2, 10 y 11) según el bando: `moveq #índice; move.l #GRBI`."""
    writes = [(m[1][0], struct.unpack(">I", m[2])[0]) for m in re.finditer(rb"\x70(.)\x22\x3c(....)", program, re.S)]
    writes = [(i, c) for i, c in writes if i in (1, 2, 10, 11) and c < 0x10000]
    assert [i for i, _ in writes] == [1, 2, 10, 11] * 4, writes
    for team in range(4):
        colors = list(palette)
        for index, grb in writes[team * 4:team * 4 + 4]:
            colors[index] = tuple((grb >> shift & 31) * 255 // 31 for shift in (6, 11, 1))
        yield colors


def ym2151(files, song=None, effect=None):
    """(muestras, bucle) de una canción o un efecto, tocados por MUSDRV4.X."""
    header = struct.unpack_from(">5I", files["MUSDRV4.X"], 12)
    m = Machine("m68", 1 << 24, (0xE90000, 0xE90004), nanos=1200)
    m.load(0, files["MUSDRV4.X"][64:64 + header[0] + header[1]])
    m.load(0x7F00, struct.pack(">I", STOP))
    m.load(0xBFA, struct.pack(">II", 0x10000, 0x20000))         # dónde están los efectos y la canción
    m.load(0x10000, files["SOUND.DAT"])
    times = [0.0]

    def call(what, d1=0):
        m.s.r[1], m.s.r[15], m.s.ip = d1, 0x7F00, DRIVER[what]
        m.finish()

    def tick(n):
        m.s.time = round(times[-1] * 1e6)
        call("tic" if song else "tic de efecto")
        times.append(times[-1] + (1024 * (256 - int(m.memory[TEMPO])) / OPM_CLOCK if song else EFFECT_TICK))

    if song:
        m.load(0x20000, song)
        call("canción")
        starts = [x for x in struct.unpack_from(">8H", song) if x]
        used, parts = range(len(starts)), [slice(0x20000 + a, 0x20000 + b) for a, b in zip(starts, starts[1:] + [len(song)])]
    else:
        call("efecto", effect)
        tick(0)                                                 # aquí es donde el programa atiende la petición
        used, parts = (6, 7), [slice(0, 0)] * 2

    def voices():
        """Duración, posición y marcas de cada voz, más su partitura: ahí lleva la cuenta de las repeticiones."""
        for voice, part in zip(used, parts):
            v = m.memory[VOICES + 32 * voice:][:32]
            yield v[:1].tobytes() + v[2:6].tobytes() + (b"" if song else v[31:].tobytes()) + m.memory[part].tobytes()

    ticks, first, period = one_pass(tick, lambda: list(voices()), 60000, 1 if song else round(1 / EFFECT_TICK))
    seconds = times[-1] + (1.5 if period == 1 else 0)           # lo que se paró del todo aún se apaga
    sound = render("opm", register_writes(m.log, 0xE90001, 0xE90003), seconds, OPM_RATE, 2)
    return finish_sound(sound, OPM_RATE, (seconds, seconds) if period == 1 else (times[first], times[first + period]))


def main():
    disks = [fat12(open_image(ARCHIVE, sha)[256:], big_endian=True) for sha in DISKS]
    assert not disks[0].keys() & disks[1].keys()
    files = {**disks[0], **disks[1]}
    inventory = Inventory("x68000")
    _, game = gcv(files["DATA/XSELECT.GCV"])
    for path, data in files.items():
        stem, _, extension = path.rpartition("/")[2].partition(".")
        if extension == "GCV":
            pixels, palette = gcv(data)
            where = f"pantallas/{stem.lower()}.png"
            if stem == "MEND02":
                outputs = []
                for team, colors in enumerate(team_palettes(files["OPED.X"], palette), 1):
                    outputs.append(inventory.root / f"pantallas/mend02_bando{team}.png")
                    save_png(pixels, colors, outputs[-1])
                inventory.add(path, data, "imagen", outputs, width=pixels.shape[1], height=pixels.shape[0],
                              palette="cabecera del fichero y OPED.X")
            else:
                for index, color in LOGOS.get(stem, {}).items():
                    palette[index] = color
                source = "cabecera del fichero" + (" y OPED.X" if stem in LOGOS else "")
                inventory.image(path, data, pixels, palette, source, where)
        elif extension == "IMG":
            name = SHEETS[stem]
            sprites = sheet(data, files[f"DATA/{stem}.TBL"], widths(name), name == "PFONT")
            inventory.add(path, data, "imagen", save_sprites(inventory, name, sprites, game), sprites=len(sprites),
                          palette="la de XSELECT.GCV")
        elif extension == "PCM":
            inventory.sound(path, data, adpcm(data), ADPCM_RATE, f"voces/{stem.lower()}.wav")
        elif extension == "DAT":  # música y efectos FM para MUSDRV4.X
            if stem == "SOUND":
                count = next(i for i in range(128) if not any(data[4 * i:4 * i + 4]))
                sounds = {f"efectos/fm_{i:02}": ym2151(files, effect=i) for i in range(count)}
            else:
                sounds = {f"musica/{stem.lower()}": ym2151(files, song=data)}
            outputs, notes = save_all(inventory.root, sounds, OPM_RATE)
            inventory.add(path, data, "sonido", outputs, note="YM2151 emulado, tocado por MUSDRV4.X", **notes)
        elif extension in ("TBL", "FNT"):
            assert stem in SHEETS
            inventory.add(path, data, "no es un recurso", note="índice de la hoja del mismo nombre")
        else:
            assert extension.upper() in ("X", "SYS", "BAT"), path
            inventory.add(path, data, "no es un recurso", note="programa o sistema operativo")
    inventory.close(files)


if __name__ == "__main__":
    main()
