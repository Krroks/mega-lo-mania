"""Extrae los gráficos, la música, los efectos y las voces de DOS (inglés, francés y alemán) a out_sistemas/dos/."""
import re
import struct
import zipfile
from concurrent.futures import ProcessPoolExecutor

import numpy as np

from chips import Machine, finish_sound, one_pass, register_writes, render, save_all, square
from comun import HERE, Inventory, ilbm, lzhuf, nibbles, planar_words, rnc1, save_png, save_wav, sha1, voc

ARCHIVE = "Mega-Lo-Mania_DOS_EN-FR-DE.zip"
LANGUAGES = {"ENGLISH": "ingles", "FRANCAIS": "frances", "DEUTSCH": "aleman"}
# Cada hoja está dos veces: con 16 colores (por planos) y, con la primera letra cambiada por M, para la VGA de 256.
SHEETS = {"SELECT": 320, "STARFLD": 320, "SUNRISE": 320, "ICONS": 320, "BORDER": 320, "FEATURES": 320,
          "SMALLMAP": 320, "STSLABS": 224}
VGA_SHEETS = {"M" + name[1:]: width for name, width in SHEETS.items()}
# Paletas de 16 colores del programa inglés, ya descomprimido; la rutina que las copia al banco de la VGA va al lado.
GAME, SELECT_VGA = 0x293C2, 0x293F2                 # bancos 0 y 1 al arrancar
SUNRISE_VGA, STARFIELD_VGA, FEATURES_VGA = 0x241B, 0x244B, 0xB06   # 0xE89, 0x181C, 0x3D1
FACES_VGA, TERRAIN_VGA, SLABS_VGA = 0x29602, 0x12687, 0x12537      # tabla 0x172BA, 0xDF3B, 0xDF15
BUILDINGS_VGA, TEAMS_VGA = 0x127D7, 0x129B7                        # 0xDFD6 (una por época), 0xDF61 y 0x5220
# hoja -> [(sufijo, paleta)]
VGA_PALETTES = {
    "MELECT": [("", SELECT_VGA)], "MTARFLD": [("", STARFIELD_VGA)], "MUNRISE": [("", SUNRISE_VGA)],
    "MCONS": [("", GAME)] + [(f"_cara{i + 1}", FACES_VGA + 48 * i) for i in range(4)],
    "MORDER": [("", GAME)], "MEATURES": [("", FEATURES_VGA), ("_bordes", STARFIELD_VGA)],   # bordes del sector: 0x111DE
    "MMALLMAP": [(f"_terreno{i}", TERRAIN_VGA + 48 * i) for i in range(7)],
    "MTSLABS": [(f"_terreno{i}", SLABS_VGA + 48 * i) for i in range(7)],
    "MRMIES": [("", GAME)] + [(f"_equipo{i + 1}", TEAMS_VGA + 48 * i) for i in range(4)],
}
BUILDING_ROW, EPOCHS = 60, 10
SPEECH_DRIVERS = {"MSA", "MSB", "MS1", "MS2", "MSP", "MSS"}   # hacen sonar los .VOC en cada tarjeta
PIT = 1_193_182
TICK = 23863 / PIT                                             # divisor del temporizador: programa 0x320
MUSIC = {"TUNEI", "TUNES", "TUNEG", "BUNEI", "BUNES", "BUNEG"}
EFFECTS, EFFECT_COUNT = {"MLMA": (0xAB8, 4), "MLMB": (0x865, 3)}, 43   # voces de 0x1C bytes
OPL_RATE = 49716
PROGRAM_SHA1 = "0a311f508c10cf075dd09c9ce4ef1a3b21f19051"


def unpack(data):
    return lzhuf(data[4:], struct.unpack_from("<I", data)[0])


def play(driver, stem, effect=None):
    """(muestras, bucle) de lo que toca un controlador: `int 60h` con AH = 0 empezar, 1 tic, 40h efecto."""
    m = Machine("x86", 1 << 20, nanos=600)
    m.load(0x10000, driver)
    m.s.stop = 0xFFF0
    beeper = stem in ("BUNEI", "BUNES", "BUNEG", "MLMB")

    def call(function):
        m.load(0x28FF0, struct.pack("<3H", m.s.stop, 0x1000, 2))   # lo que apila `int`
        m.s.r[0], m.s.r[3], m.s.r[4], m.s.ip = function, 15, 0x8FF0, 0
        m.s.seg[0], m.s.seg[1], m.s.seg[2], m.s.seg[3] = 0x1000, 0x1000, 0x2000, 0x1000
        m.finish()

    def tick(n):
        m.s.time = round(n * TICK * 1e6)
        call(0x100)

    call(0x4100 if stem == "MLMB" else 0)
    if effect is None:
        song = driver.index(b"MThd")
        setup = re.search(rb"\xbf(..)\xbe" + re.escape(struct.pack("<H", song)), driver, re.S)   # mov di, pistas; mov si, song
        table, count = 0x10000 + struct.unpack("<H", setup[1])[0], struct.unpack_from(">H", driver, song + 10)[0]
        tracks = m.memory[table + 8:table + 8 * count].view("<u2").reshape(-1, 4)   # sonando, espera (32 bits), posición
        ticks, ended, before = 0, False, tracks[:, 3].copy()
        # la espera queda en negativo en una pista de BUNEG: error del original, que ya no vuelve a empezar
        while not ended and (tracks[:, 3] >= before).all():
            before = tracks[:, 3].copy()
            tick(ticks)
            ticks += 1
            ended = not ((tracks[:, 0] > 0) & (tracks[:, 2] < 0x8000)).any()
            assert ticks < 60000
    else:
        call(0x4000 | effect)
        table, count = EFFECTS[stem]
        voices = m.memory[0x10000 + table:][:0x1C * count].reshape(count, -1)
        ticks, _, period = one_pass(tick, lambda: [voice.tobytes() for voice in voices], 1000)
        ended = period == 1
        assert ended
    seconds, log = ticks * TICK, m.log
    if beeper:
        times, port, value = log[:, 0], log[:, 1] & 0xFFFF, log[:, 2]
        low, high = np.flatnonzero(port == 0x42).reshape(-1, 2).T
        divisor = value[low] | value[high] << 8
        # 0x20 y 0x40 dan más de 18 kHz: es como el reproductor calla el altavoz
        pitch = np.where(divisor > 0x40, PIT / np.maximum(divisor, 1), 0)
        sound = square(np.stack([np.maximum.accumulate(times[high]) / 1e6, pitch], 1), seconds, OPL_RATE)
    else:
        seconds += 1.5 if ended else 0                      # lo último que sonó aún se apaga
        sound = render("opl2", register_writes(log, 0x80000388, 0x80000389), seconds, OPL_RATE)
    return finish_sound(sound, OPL_RATE, (seconds if ended else 0, seconds))


def driver_sounds(driver, stem):
    if stem in MUSIC:
        return {f"musica/{stem}": play(driver, stem)}
    return {f"efectos/{stem}_{i:02}": play(driver, stem, i) for i in range(EFFECT_COUNT)}


def main():
    with zipfile.ZipFile(HERE / ARCHIVE) as z:
        files = {i.filename.split("/", 1)[1]: z.read(i) for i in z.infolist() if not i.is_dir()}
    program = rnc1(files["ENGLISH/M.EXE"][0x20:])
    assert sha1(program) == PROGRAM_SHA1, "M.EXE distinto; las direcciones de las paletas no valen"

    def palette(at):
        raw = program[at:at + 48]
        assert max(raw) < 64, f"{at:#x}: no es una paleta VGA"
        return [tuple(c * 255 // 63 for c in raw[i:i + 3]) for i in range(0, 48, 3)]

    packed = {sha1(d): d for n, d in files.items() if n.endswith(".DAT")}
    with ProcessPoolExecutor() as pool:
        plain = dict(zip(packed, pool.map(unpack, packed.values(), chunksize=4)))

    inventory, done = Inventory("dos"), {}
    for path, data in files.items():
        folder, _, name = path.rpartition("/")
        stem, key = name.split(".")[0], sha1(data)
        if folder not in LANGUAGES or name.endswith((".EXE", ".COM")) or stem in ("DISK1", "DISK2", "M_EXE"):
            inventory.add(path, data, "no es un recurso", note="programa, manual o marca de disco")
            continue
        if (stem, key) in done:
            inventory.add(path, data, done[stem, key][0], done[stem, key][1], note="igual en otro idioma")
            continue
        shared = all(files.get(f"{other}/{name}") == data for other in LANGUAGES)
        root = inventory.root / ("comun" if shared else LANGUAGES[folder])
        body, outputs, notes = plain.get(key, data), [], {}

        def image(pixels, colors, suffix=""):
            outputs.append(root / "imagenes" / f"{stem}{suffix}.png")
            save_png(pixels, colors, outputs[-1])

        if body[:4] == b"FORM":
            kind = "imagen"
            pixels, colors = ilbm(body)
            if stem == "MUILDS":   # su CMAP no se usa: cada fila es una época con su paleta
                rows = np.arange(len(pixels))[:, None] // BUILDING_ROW
                assert rows.max() == EPOCHS - 1
                image(pixels + 16 * rows, [c for i in range(EPOCHS) for c in palette(BUILDINGS_VGA + 48 * i)])
                notes["palette"] = f"programa {BUILDINGS_VGA:#x}, una por fila"
            elif stem in VGA_PALETTES:
                for suffix, at in VGA_PALETTES[stem]:
                    image(pixels, palette(at), suffix)
                notes["palette"] = "programa " + ", ".join(hex(at) for _, at in VGA_PALETTES[stem])
            else:
                image(pixels, colors)
                notes["palette"] = "CMAP del fichero"
        elif stem in SHEETS:
            kind = "imagen"
            image(planar_words(body, SHEETS[stem]), palette(GAME))
            notes["palette"] = f"programa {GAME:#x}"
        elif stem in VGA_SHEETS:
            kind = "imagen"
            for suffix, at in VGA_PALETTES[stem]:
                image(nibbles(body, VGA_SHEETS[stem]), palette(at), suffix)
            notes["palette"] = "programa " + ", ".join(hex(at) for _, at in VGA_PALETTES[stem])
        elif body[:19] == b"Creative Voice File":
            kind = "sonido"
            samples, notes["rate"], rest = voc(body)
            if rest:
                assert path == "ENGLISH/NOWAY"
                notes["note"] = f"el original trae {rest} bytes sueltos tras el sonido, sin cabecera de bloque"
            outputs.append(root / "voces" / f"{stem}.wav")
            save_wav(samples, notes["rate"], outputs[-1])
        elif stem in SPEECH_DRIVERS:
            kind, notes["note"] = "no es un recurso", "programa que hace sonar las voces en cada tarjeta de sonido"
        else:
            assert stem in MUSIC or stem in EFFECTS, f"{path}: sin identificar"
            kind = "sonido"
            outputs, notes = save_all(root, driver_sounds(body, stem), OPL_RATE)
            notes["note"] = ("altavoz del PC" if stem[0] == "B" or stem == "MLMB" else "AdLib (OPL2)") + " emulado, tocado por su controlador"
            if stem in MUSIC:                                      # la partitura es un MIDI normal
                midi = body[body.index(b"MThd"):]
                at = 14
                for _ in range(struct.unpack_from(">H", midi, 10)[0]):
                    assert midi[at:at + 4] == b"MTrk"
                    at += 8 + struct.unpack_from(">I", midi, at + 4)[0]
                outputs.append(root / "musica" / f"{stem}.mid")
                outputs[-1].write_bytes(midi[:at])
        inventory.add(path, data, kind, outputs, **notes)
        done[stem, key] = kind, outputs
    inventory.close(files)


if __name__ == "__main__":
    main()
