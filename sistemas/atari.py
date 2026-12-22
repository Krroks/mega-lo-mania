"""Extrae los recursos de la versión de Atari ST.

Uso: python sistemas/atari.py   ->   out_sistemas/atari-st/

La imagen es una copia "de un solo fichero": MEGALOMA.PRG lleva el programa empaquetado con POMPEY PACKER V2.6 y,
detrás, las pistas de los dos discos originales, cada una por su lado. Quien la hizo dejó fuera la introducción,
los créditos y los dos módulos de música: siguen en el directorio, pero sus pistas no están. Los efectos y dos
músicas para el chip YM2149 van dentro del programa, con su reproductor.
"""
import struct

import numpy as np

from chips import STOP, Machine, finish_sound, one_pass, register_writes, render, save_all
from comun import Inventory, fat12, ilbm, open_image

ARCHIVE, DISK = "Mega-Lo-Mania_Atari-ST_EN.zip", "4c3c910f90d9c1fcad4352313f188f2dbc738cf3"
TRACK = 5120  # 12 sectores de 424 bytes más el enlace {pista, sector}
TRACK_TABLE = 0x3E2  # en el programa desempaquetado: {pista * 10, disco, posición}
TRACKS_AT = 72192  # en MEGALOMA.PRG
VOICE_RATE = 2457600 // 64 // 4  # temporizador A del MFP: el índice 2 de la tabla 0x681E, que se fija en 0x6742

PROGRAM_AT = 0x4000 - 0xA76                                   # así están escritas las direcciones de abajo
START, TICK, PLAYER = 0x93A4, 0x93E8, 0x9AE6                  # d0 = pieza, d1 = voz; 50 veces por segundo
PIECES, EFFECTS = 0x2300E, range(0x67, 0x9D)                  # el resto de la tabla son trozos de las músicas
MUSIC = {"musica_1": (0x9D, 0x9E, 0x9F), "musica_2": (2, 0x2C, 9)}   # 0xB546 y 0xB5C2
YM_RATE = 48000


class Backwards:
    """Lector de atrás adelante: los bits salen por abajo y un 1 marca el final de cada byte."""

    def __init__(self, data, end):
        self.data, self.at, self.hold = data, end, 0
        while not self.hold:
            self.hold = self.byte()

    def byte(self):
        self.at -= 1
        return self.data[self.at]

    def bit(self):
        out, self.hold = self.hold & 1, self.hold >> 1
        if not self.hold:
            value = self.byte()
            out, self.hold = value & 1, value >> 1 | 0x80
        return out

    def bits(self, count):
        value = 0
        for _ in range(count):
            value = value * 2 | self.bit()
        return value


def unpack(block):
    """Bloque terminado en {largo, tamaño, "POPI" o "popi"}; sin esa marca, va sin comprimir."""
    if block[-4:] not in (b"POPI", b"popi"):
        return block
    packed, size = struct.unpack_from(">II", block, len(block) - 12)
    widths = [packed >> 28, packed >> 24 & 15, size >> 28, size >> 24 & 15]
    packed, at = packed & 0xFFFFFF, size & 0xFFFFFF
    out, read = bytearray(at + 1), Backwards(block, len(block) - 12)
    step = plain if block[-4:] == b"POPI" else deltas
    while at > 0:
        count, offset, value = step(read, widths, out[at])
        if not count:
            at -= 1
            out[at] = value & 255
        for _ in range(count):
            at -= 1
            out[at] = out[at + 1 + offset]
    assert at == 0 and read.at == len(block) - packed, "el bloque no acaba donde debe"
    return bytes(out[:-1])


def plain(read, _, last):
    """Un paso de POPI (0x210 del programa): (copias, distancia, valor si no hay copias)."""
    def offset(escape=False):
        count = (read.bits(2) + 1) * 4
        return None if escape and count == 16 else read.bits(count)

    if not read.bit():
        return 0, 0, read.byte()
    if not read.bit():
        if read.bit():
            return 2, read.byte(), 0
        k = read.bits(2)
        return (read.bits(k * 2 + 2) + 1, offset(), 0) if k else (offset() + 1, 0, 0)
    if not read.bit():
        far = offset(True)
        return (0, 0, 0) if far is None else (3, far, 0)
    if not read.bit():
        return 0, 0, 1 << read.bits(3)
    if read.bit():
        return 5, offset(), 0
    far = offset(True)
    return (0, 0, last) if far is None else (4, far, 0)


def deltas(read, widths, last):
    """Un paso de popi (0x312), pensado para sonido: además guarda diferencias con el byte siguiente."""
    def offset():
        return read.bits(widths[read.bits(2)] + 1)

    if not read.bit():
        if not read.bit():
            return 0, 0, read.byte()
        if not read.bit():
            return 0, 0, last + read.bits(5)
        for count in (3, 4, 5):
            if not read.bit():
                return count, offset(), 0
        return offset() + 1, 0, 0
    if not read.bit():
        return 0, 0, last - read.bits(6)
    if not read.bit():
        return 2, read.byte(), 0
    k = read.bits(2)
    return (read.bits(k * 2 + 2) + 1, offset(), 0) if k else (0, 0, 0)


def tracks(prg):
    """{disco: {pista: 5120 bytes}} a partir de la tabla del programa."""
    text, = struct.unpack_from(">I", prg, 2)
    program = unpack(prg[0x1C8:0x1C + text])
    table, at = [], TRACK_TABLE
    while program[at:at + 4] != b"end!":
        table.append(struct.unpack_from(">HHI", program, at))
        at += 8
    disks = {1: {}, 2: {}}
    for (sector, disk, start), end in zip(table, [t[2] for t in table[1:]] + [len(prg) - TRACKS_AT]):
        data = unpack(prg[TRACKS_AT + start:TRACKS_AT + end])
        assert len(data) == TRACK
        disks[disk][sector // 10] = data
    return disks


def ym2149(program):
    """{nombre: (muestras, bucle en segundos)} de los efectos y las músicas que toca el programa."""
    def play(pieces):
        m = Machine("m68", 1 << 24, (0xFF8800, 0xFF8804), nanos=1500)
        m.load(PROGRAM_AT, program)
        m.load(0x3F00, struct.pack(">I", STOP))

        def call(address, piece=0, voice=0):
            m.s.r[0], m.s.r[1], m.s.r[15], m.s.ip = piece, voice, 0x3F00, address
            m.finish()

        def tick(n):
            m.s.time = n * 20000
            call(TICK)

        def voices():
            now = m.memory[PLAYER:PLAYER + 3 * 0x36].reshape(3, -1).copy()
            now[~now[:, 4:8].any(1), 8:10] = 0        # voz acabada: su contador sigue bajando para nada
            return [voice.tobytes() for voice in now]

        for voice in range(3):
            call(START, pieces[voice] if voice < len(pieces) else 0, voice)
        ticks, first, period = one_pass(tick, voices, 50 * 600, 50)
        sound = render("ym2149", register_writes(m.log, 0xFF8800, 0xFF8802), ticks / 50, YM_RATE)
        return finish_sound(sound, YM_RATE, (first / 50, (first + period) / 50))

    pointer = {i: struct.unpack_from(">I", program, PIECES + 4 * i - PROGRAM_AT)[0] for i in EFFECTS}
    return {**{f"efectos/{i:02x}": play([i]) for i in EFFECTS if pointer[i]},
            **{f"musica/{name}": play(pieces) for name, pieces in MUSIC.items()}}


def files(disk):
    """(nombre, tamaño, contenido o None si falta alguna de sus pistas) según el directorio de la pista 1."""
    assert disk[1].startswith(b"Sensi disk")
    count = disk[1][0x1B]
    assert not any(disk[1][32 * (count + 1):][:32]), "hay más ficheros de los que anuncia el directorio"
    for at in range(32, 32 * (count + 1), 32):
        entry = disk[1][at:at + 32]
        if entry[:4] == b"MLM\0":  # el programa: va aparte y es el que MEGALOMA.PRG lleva empaquetado
            continue
        size, = struct.unpack_from(">I", entry, 14)
        assert entry[14:18] == entry[28:]
        name, data, track, sector = entry[:14].split(b"\0")[0].decode("ascii"), b"", entry[26], entry[27]
        while len(data) < size and track in disk:
            block = disk[track][sector * 426:][:426]
            data, track, sector = data + block[:424], block[424], block[425]
        if len(data) >= size:
            assert not track | sector, f"{name}: la cadena no acaba donde dice el directorio"
        yield name, size, data[:size] if len(data) >= size else None


def main():
    image = fat12(open_image(ARCHIVE, DISK))
    inventory, names = Inventory("atari-st"), list(image)
    prg = image["MEGALOMA.PRG"]
    sounds = ym2149(unpack(prg[0x1C8:0x1C + struct.unpack_from(">I", prg, 2)[0]]))
    outputs, notes = save_all(inventory.root, sounds, YM_RATE)
    inventory.add("MEGALOMA.PRG", prg, "sonido", outputs, **notes,
                  note="programa y pistas de los dos discos; de él salen los efectos y dos músicas del chip YM2149, emulados")
    inventory.add("READ_ME.PRG", image["READ_ME.PRG"], "no es un recurso", note="instrucciones de quien hizo la copia")
    for number, disk in tracks(image["MEGALOMA.PRG"]).items():
        for name, size, data in files(disk):
            path, stem = f"disco{number}/{name}", name.partition(".")[0].lower()
            names.append(path)
            if data is None:
                inventory.add(path, b"", "ausente en esta copia", original_bytes=size)
            elif data[8:12] == b"ILBM":
                assert struct.unpack_from(">I", data, 4)[0] + 8 == len(data)
                pixels, palette = ilbm(data)
                if name == "FEATURES.MLM":  # hay una en cada disco y no son iguales
                    stem += f"_disco{number}"
                inventory.image(path, data, pixels, palette, "CMAP del fichero", f"imagenes/{stem}.png")
            else:
                assert name.endswith(".SPL")
                samples = (np.frombuffer(data, np.uint8) ^ 0x80).view(np.int8)
                inventory.sound(path, data, samples, VOICE_RATE, f"voces/{stem}.wav")
    inventory.close(names)


if __name__ == "__main__":
    main()
