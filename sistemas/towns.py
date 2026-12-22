"""Extrae los recursos de la versión japonesa de FM Towns.

Uso: python sistemas/towns.py   ->   out_sistemas/fm-towns/

Las direcciones son de MLM.EXP (imagen a partir de 0x200), que conserva sus símbolos de depuración.
"""
import struct
import sys
from concurrent.futures import ProcessPoolExecutor
from types import SimpleNamespace

import numpy as np

from chips import DONE, STOP, TRAP, Machine, ffmpeg, render, save_all
from comun import HERE, Inventory, iso9660, open_image, save_png, save_wav
from sprites import SPRITES, save_sprites, widths

sys.path.append(str(HERE))
from audio import vgm  # noqa: E402

ARCHIVE, DISC = "Mega-Lo-Mania_FM-Towns_JA.zip", "23de0ec5214cf25acd53a5a467c5e98c9e0e5dac"
COLOR_TBL, NOW_PALETTE1, NOW_PALETTE2 = 0x2C8, 0x91644, 0x913D8  # juego, introducción y final: RGB de 4 bits
SYSTEM = {"AUTOEXEC.BAT", "CONFIG.SYS", "CONTROL.EXE", "CO_RIGHT", "DRIVE_R.IMG", "IO.SYS", "RUN386.EXE", "TBIOS.BIN",
          "TBIOS.SYS", "TOWNS.SYS"}

SONGS = {"MOP": ("OPENING1", "MLM_3", 0), "MPM": ("MUSIC", "MLM_4", 2), "MPS": ("MUSIC", "MLM_4", 2)}   # timbres PCM y voces reservadas
BIOS, WAVES, STACK, BUFFER, WORK = 0x400000, 0x500000, 0x610000, 0x620000, 0x6A0000   # sitio que les damos aquí
SCORE, SCORE_SIZE, TEMPO = 0x7CF4E, 0x55F0, 0x33                                 # play_music (0xA88EC)
SND = {"init": 0xADB4C, "eup_init": 0xAEED4, "eup_int_set": 0xAEFD4, "pcm_mode_set": 0xADD80, "elevol_mute": 0xADAE8,
       "elevol_all_mute": 0xADAF8, "inst_write": 0xADE10, "pcm_sound_set": 0xADE40, "volume_change": 0xADD6C,
       "eup_loop_set": 0xAEFE8, "eup_play_start": 0xAEEE4, "eup_timer": 0xAED08, "eup_play_check": 0xAF964}
CLOCK = 8_000_000                                                                # el YM2612 y el RF5C68
ENVELOPES, ENVELOPE_TIME = 0x153F4, (256 - 0xDD) * 2304 / CLOCK                  # TBIOS.BIN, temporizador B


def palette(program, address, index=0):
    raw = program[0x200 + address + index * 48:][:48]
    assert max(raw) < 16
    return [tuple(c * 17 for c in raw[i:i + 3]) for i in range(0, 48, 3)]


def slz(data):
    """LZSS de 4096 bytes de ventana, como DecodeVram (0xB640F)."""
    assert data[:11] == b"SLZ Ver0.1 "
    size, = struct.unpack_from("<I", data, 12)
    out, i, flags = bytearray(4096), 16, 0  # la ventana empieza a ceros y se escribe desde 0xFEE
    while i < len(data):
        flags >>= 1
        if not flags & 0x100:
            flags, i = data[i] | 0xFF00, i + 1
            if i == len(data):
                break
        if flags & 1:
            out.append(data[i])
            i += 1
        else:
            source, count = data[i] | (data[i + 1] & 0xF0) << 4, (data[i + 1] & 15) + 3
            i += 2
            back = (0xFEE + len(out) - source) % 4096 or 4096
            piece = out[-back:][:count]
            out += (piece * (count // len(piece) + 1))[:count]
    assert len(out) == 4096 + size, "SLZ: no da el tamaño anunciado"
    return bytes(out[4096:])


def halves(data):
    """Dos píxeles por byte, el de la izquierda en el nibble bajo."""
    raw = np.frombuffer(data, np.uint8)
    return np.stack([raw & 15, raw >> 4], 1).ravel()


def sheet(images, table, sizes, wide):
    """Sprites de un .IMG: un byte por píxel con el color repetido; en la fuente (`wide`), dos píxeles por byte."""
    pixels, starts = np.frombuffer(images, np.uint8), np.frombuffer(table, "<u4").tolist()
    assert (wide or (pixels >> 4 == pixels & 15).all()) and len(starts) == len(sizes)
    parts = [images[a:b] for a, b in zip(starts, starts[1:] + [len(images)])]
    return [(halves(p) if wide else np.frombuffer(p, np.uint8) & 15).reshape(-1, w) for p, w in zip(parts, sizes)]


def snd(data):
    """(nombre, muestras int8, frecuencia, bucle, largo total) de un .SND: PCM de 8 bits en signo y magnitud."""
    name = data[:8].split(b"\0")[0].decode("ascii")
    size, start, length, rate = struct.unpack_from("<IIIH", data, 12)
    raw = np.frombuffer(data[32:32 + size], np.uint8).astype(np.int16)
    assert len(raw) == size
    return name, np.where(raw & 128, raw & 127, -(raw & 127)).astype(np.int8), round(rate * 1000 / 98), (start, length), 32 + size


def euphony(files, name):
    """(muestras, segundos) de una canción: la tocan la librería Euphony de MLM.EXP y la BIOS de sonido."""
    folder, waves, voices = SONGS[name]
    bases = np.zeros(8192, np.uint32)
    bases[0x110 >> 3] = bases[0x118 >> 3] = BIOS
    bases[0x140 >> 3] = WAVES                                                    # memoria del RF5C68
    m = Machine("x86", 1 << 23, (WAVES, WAVES + 0x1000), nanos=300, bases=bases)
    m.load(0, files["MLM.EXP"][0x200:])
    m.load(BIOS, files["TBIOS.BIN"])
    assert m.memory[0xAE38E:0xAE390].tobytes() == b"\x0f\x84"
    m.load(0xAE38E, b"\x90\xe9")                                                 # sin MIDI externo, que se quedaría esperando
    m.ports[0x5ED] = 0x80                                                        # modelo que no necesita esperas

    def call(address, *args, bios=False):
        m.load(STACK, struct.pack(f"<{len(args) + 1}I", STOP, *(a & 0xFFFFFFFF for a in args)))
        m.s.seg[:] = (0x14, 0x110 if bios else 0xC, 0x14, 0x14, 0x118 if bios else 0x14, 0x14)
        m.s.r[4], m.s.r[7], m.s.ip = STACK, WORK, address
        while (why := m.run()) == TRAP and m.s.arg == 0x21:                      # DOS: solo instala interrupciones
            m.s.fl &= ~1
        assert why == DONE, f"{name}: parada en {m.s.ip:#x}"
        return m.s.r[0] & 0xFF

    def snd_call(what, *args):
        assert call(SND[what], *args) == 0 or what not in ("inst_write", "pcm_sound_set"), what

    def number(address):
        return struct.unpack("<I", m.memory[address:address + 4])[0]

    snd_call("init", WORK)
    snd_call("eup_init")
    snd_call("eup_int_set", 0)
    snd_call("pcm_mode_set", voices)
    snd_call("elevol_mute", 3)
    fm, pcm = files[f"{folder}/MLM_1.FMB"], files[f"{folder}/{waves}.PMB"]
    for bank, data, size, count in ((0, fm, 48, 128), (0x40, pcm, 128, 32)):
        for i in range(count):
            m.load(BUFFER, data[8 + size * i:][:size])
            snd_call("inst_write", bank, i, BUFFER)
    at = 8 + 128 * 32
    while at < len(pcm):
        size = 32 + struct.unpack_from("<I", pcm, at + 12)[0]
        m.load(BUFFER, pcm[at:at + size])
        snd_call("pcm_sound_set", BUFFER)
        at += size
    snd_call("eup_loop_set", 1)
    for channel in range(6):
        snd_call("volume_change", channel, 0x7F)
        snd_call("volume_change", 0x40 + channel, 0x7F)
    snd_call("elevol_all_mute", -1)
    m.load(SCORE - 0x806, files[f"{folder}/{name}.EUP"])
    snd_call("eup_play_start", SCORE, SCORE_SIZE, TEMPO)

    now, envelope, before = 0.0, ENVELOPE_TIME, 0
    while (position := number(0x91CB4)) >= before:                               # al acabar vuelve al principio
        before = position
        while envelope <= now:
            m.s.time = round(envelope * 1e6)
            call(ENVELOPES, bios=True)
            envelope += ENVELOPE_TIME
        m.s.time = round(now * 1e6)
        call(SND["eup_timer"])
        call(SND["eup_play_check"])
        assert number(0x91CF0) == 16 and now < 600                               # 16 = un paso por interrupción
        now += number(0x91CF8) * 2e-6

    log = m.log
    log[:, 0] = np.maximum.accumulate(log[:, 0])
    port = np.where(log[:, 1] >> 31, log[:, 1] & 0xFFFF, 0)
    fm = log[np.isin(port, (0x4D8, 0x4DA, 0x4DC, 0x4DE))]
    select, data = fm[::2], fm[1::2]
    assert (data[:, 1] == select[:, 1] + 2).all() and np.isin(select[:, 1] & 0xFFFF, (0x4D8, 0x4DC)).all()
    notes = [(t * 0.0441, int(p & 4 > 0), r, v) for t, p, r, v in
             zip(*(c.tolist() for c in (data[:, 0], select[:, 1] & 0xF ^ 8, select[:, 2], data[:, 2])))]
    song = bytearray(vgm(SimpleNamespace(now=now * 44100, log=notes), None))
    struct.pack_into("<I", song, 0x2C, CLOCK)
    count = round(now * 44100)
    waves = (port >= 0x4F0) & (port <= 0x4F8) | (port == 0)
    register = np.where(port, port - 0x4F0, log[:, 1] - WAVES + 0x1000)
    pcm = render("rf5c68", np.stack([log[:, 0], register, log[:, 2]], 1)[waves], now, CLOCK / 384, 2)
    pcm = ffmpeg(pcm.tobytes(), "-f", "f32le", "-ar", str(round(CLOCK / 384)), "-ac", "2")
    # shortcut: los dos chips se suman a su nivel digital; la mezcla analógica del aparato no la sabemos
    mix = np.zeros((count, 2), np.float32)
    for part in (ffmpeg(song, "-f", "libgme"), pcm):
        mix[:len(part)] += part[:count]
    return mix, now


def screen_palettes(program, folder, name):
    """Paletas de una pantalla .SLZ según MLM_OP_PART_A/B, MLM_IMG_LOGO y MLM_ED: {sufijo: (colores, origen)}."""
    if name.startswith("LOAD") and name[4] < "5":
        table, numbers = NOW_PALETTE1, {"": int(name[4])}
    elif name.startswith("LOAD"):
        table, numbers = NOW_PALETTE2, {"": 5}
    elif name.startswith("MLMEND"):
        table, numbers = NOW_PALETTE2, {"": int(name[6]) + 6}
    elif name == "WONSCN":  # la misma pantalla se tiñe del color del bando que gana
        table, numbers = NOW_PALETTE2, {f"_bando{i}": i for i in range(1, 5)}
    else:  # textos: la 5 de la tabla de cada parte
        table, numbers = NOW_PALETTE2 if folder == "ENDING" else NOW_PALETTE1, {"": 5}
    label = "now_palette1" if table == NOW_PALETTE1 else "now_palette2"
    return {suffix: (palette(program, table, n), f"MLM.EXP {label}[{n}]") for suffix, n in numbers.items()}


def main():
    files = iso9660(open_image(ARCHIVE, DISC))
    program, inventory, seen = files["MLM.EXP"], Inventory("fm-towns"), {}
    game = palette(program, COLOR_TBL)
    needed = {path: data for path, data in files.items() if path.endswith((".EUP", ".FMB", ".PMB", "MLM.EXP", "TBIOS.BIN"))}
    with ProcessPoolExecutor() as pool:
        songs = dict(zip(SONGS, pool.map(euphony, [needed] * len(SONGS), SONGS)))
    for path, data in files.items():
        folder, _, file = path.rpartition("/")
        stem, _, extension = file.partition(".")
        if data in seen and extension in ("SLZ", "EUP", "FMB", "PMB"):
            inventory.add(path, data, "repetido", note=f"idéntico a {seen[data]}")
            continue
        seen[data] = path
        if extension == "BMP":
            pixels = np.frombuffer(data, np.uint8).reshape(200, 320)
            split = int((pixels >> 4 != pixels & 15).sum())  # puntos sueltos que solo se ven a 640 de ancho
            assert split < 200
            inventory.image(path, data, pixels & 15, game, "MLM.EXP color_tbl", f"imagenes/{stem.lower()}.png",
                            split_pixels=split)
        elif extension == "SLZ":
            pixels = halves(slz(data)).reshape(-1, 640)
            outputs = []
            for suffix, (colors, source) in screen_palettes(program, folder, stem).items():
                outputs.append(inventory.root / folder.lower() / f"{stem.lower()}{suffix}.png")
                save_png(pixels, colors, outputs[-1])
            inventory.add(path, data, "imagen", outputs, width=640, height=len(pixels), palette=source)
        elif folder.startswith("IMG") and extension == "IMG":
            sprites = sheet(data, files[f"{folder}/{stem}.TBL"], widths(stem), stem == "PFONT")
            inventory.add(path, data, "imagen", save_sprites(inventory, stem, sprites, game), sprites=len(sprites),
                          palette="MLM.EXP color_tbl")
        elif extension == "SND":
            name, samples, rate, _, total = snd(data)
            assert total == len(data)
            inventory.sound(path, data, samples, rate, f"{'voces' if folder == 'SPEECH' else 'efectos'}/{stem.lower()}.wav",
                            title=name)
        elif extension == "EUP":
            samples, seconds = songs[stem]
            outputs, notes = save_all(inventory.root, {f"musica/{stem.lower()}": (samples, (0, round(seconds, 3)))}, 44100)
            outputs.append(inventory.root / "musica" / file)
            outputs[-1].write_bytes(data)
            inventory.add(path, data, "sonido", outputs, **notes,
                          note="YM2612 y RF5C68 emulados, tocados por Euphony; la proporción entre los dos es aproximada")
        elif extension in ("FMB", "PMB"):  # Euphony: timbres FM y timbres PCM
            source = inventory.root / "instrumentos" / file
            source.parent.mkdir(parents=True, exist_ok=True)
            source.write_bytes(data)
            outputs, at = [source], 8 + 32 * 128
            while extension == "PMB" and at < len(data):
                name, samples, rate, loop, total = snd(data[at:])
                outputs.append(inventory.root / "instrumentos" / f"{stem.lower()}_{name}.wav")
                save_wav(samples, rate, outputs[-1])
                at += total
            assert extension != "PMB" or at == len(data)
            inventory.add(path, data, "instrumentos", outputs)
        elif extension in ("TBL", "FNT") and folder.startswith("IMG"):
            assert stem in SPRITES
            inventory.add(path, data, "no es un recurso", note="índice de la hoja del mismo nombre")
        else:
            assert file in SYSTEM or folder in ("HCOPY", "SYS", "SYSINIT", "T_TOOL") or file == "MLM.EXP", path
            inventory.add(path, data, "no es un recurso", note="programa" if file == "MLM.EXP" else "sistema operativo")
    inventory.close(files)


if __name__ == "__main__":
    main()
