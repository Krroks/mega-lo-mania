"""Extrae el audio a out/audio/: efectos PCM y percusión (WAV), y música y efectos FM (VGM + WAV).

La música se reproduce simulando el driver (68000 en 0x81C6E, Z80 en 0x8260C) y anotando lo que escribe
en el YM2612. Los WAV de esa parte los genera ffmpeg con libgme; sin ffmpeg quedan solo los VGM.
"""
import json
import shutil
import struct
import subprocess
import wave
from concurrent.futures import ThreadPoolExecutor

from rom import OUT, load, u16, u32

SFX_IDS, SFX_NONE, SFX_TABLE, SFX_BASE = 0x7239A, 0xDD, 0x723FE, 0x88000   # 0x82F2C
DRUMS, DRUM_BASE = 0x80000, 0x78000
DRUM_STEPS = {0: (192, 208, 255), 1: (160, 192, 208), 2: (160, 192, 208), 3: (154,), 4: (154,)}   # los que usan los patrones
PATTERNS, ORDERS, FIRST_PATTERN = 0x80022, 0x802FE, 0x80658
INSTRUMENTS, DRIVER = 0x8133A, 0x8260C
REGISTERS, NOTES = DRIVER + 0xD2B - 0xC00, DRIVER + 0x13BE - 0xC00
SONGS = {"song_48": 0x48, "song_77": 0x77, "song_8b": 0x8B}                # los que pide el juego (0x81BC8)
# El driver se salta 1 de cada 6 cuadros en consolas NTSC (0x81CA2) para sonar como en PAL.
TICK = 44100 / 59.9227 * 6 / 5
SFX_STEP = 0xD1


def pcm_rate(step):
    """Muestras por segundo: el bucle del Z80 (0x0F35 y 0x1354) avanza step/256 muestras por vuelta.

    shortcut: cuenta de ciclos con espera media de bus (3,3) y sin las pausas de cada tick; medir en consola si importa.
    """
    return 3579545 / (287.3 + 7 * step / 256) * step / 256


def pattern_rows(data, p):
    """{fila: (byte0, byte1)}; un byte1 0xFF deja pasar byte0 filas más."""
    rows, row = {}, 0
    while row < 64:
        a, b = data[p], data[p + 1]
        p += 2
        if b == 0xFF:
            row += a
        else:
            rows[row] = (a, b)
            if b >> 1 >= 0x7E:               # salto o fin de patrón
                break
        row += 1
    return rows


class Player:
    def __init__(self, data):
        self.data, self.log, self.now = data, [], 0.0
        self.bank, self.drum_end = 0, 0.0
        self.channels = [{"freq": 0, "slide": 0, "instrument": None} for _ in range(6)]
        self.write(0, 0x22, 0x0C)
        self.write(0, 0x27, 0)

    def write(self, port, reg, value, at=None):
        self.log.append((self.now if at is None else at, port, reg, value))

    def load_instrument(self, c, number):
        if self.channels[c]["instrument"] == number:
            return
        self.channels[c]["instrument"] = number
        for i in range(26):
            port, reg = self.data[REGISTERS + 64 * c + 2 * i:][:2]
            self.write(port // 2, reg, self.data[INSTRUMENTS + 32 * number + i])

    def set_frequency(self, c):
        freq = self.channels[c]["freq"]
        self.write(c // 3, 0xA4 + c % 3, freq >> 8 & 0x3F)
        self.write(c // 3, 0xA0 + c % 3, freq & 0xFF)
        self.write(0, 0x28, c + c // 3 | (0xF0 if freq & 0x4000 else 0))

    def stop_drum(self):
        if self.drum_end > self.now:
            self.log = [e for e in self.log if e[0] <= self.now]
        if self.drum_end:
            self.end_drum(self.now)

    def end_drum(self, at):
        number = self.channels[5]["instrument"]
        self.write(1, 0xB6, 0xC0 if number is None else self.data[INSTRUMENTS + 32 * number + 25], at)
        self.write(0, 0x2B, 0, at)

    def drum(self, index, step):
        self.stop_drum()
        start, length = u16(self.data, DRUMS + 4 * index, 2)
        self.write(0, 0x2B, 0x80)
        self.write(1, 0xB6, 0xC0)
        period = 44100 / pcm_rate(step)
        for i, v in enumerate(self.data[DRUM_BASE + start:DRUM_BASE + start + length]):
            self.write(0, 0x2A, v ^ 0x80, self.now + i * period)
        self.drum_end = self.now + length * period
        self.end_drum(self.drum_end)

    def event(self, c, a, b):                # 0x10E7 del Z80
        note = b >> 1
        if note >= 0x75:
            if note == 0x7D:
                self.bank = 32 if a & 0x80 else 0
        elif note >= 0x6D:
            if c == 5:
                self.drum(note - 0x6D, a)
        elif a or b:
            channel = self.channels[c]
            if number := (b & 1) << 4 | a >> 4:
                self.load_instrument(c, number - 1 + self.bank)
            if note:
                channel["freq"], channel["slide"] = struct.unpack_from("<H", self.data, NOTES + 2 * note)[0], 0
                if c == 5 and self.drum_end > self.now:
                    self.stop_drum()
                    self.drum_end = 0.0
            if a & 0x0F:
                channel["slide"] = (a & 7) * (-4 if a & 8 else 4)
            if not channel["freq"] & 0x4000:
                self.set_frequency(c)
                channel["freq"] |= 0x4000
                self.set_frequency(c)

    def tick(self):
        for c, channel in enumerate(self.channels):
            if channel["slide"]:
                channel["freq"] = (channel["freq"] + channel["slide"]) & 0xFFFF | 0x4000
                self.set_frequency(c)
        self.now += TICK

    def play(self, order, speed, columns=range(6)):
        """Toca desde order hasta volver a una orden ya tocada o a la 0 (silencio); devuelve el inicio del bucle."""
        effect = len(columns) == 1           # en los efectos, la fila que cambia el tempo dura un solo tick (0x8210C, 0x82302)
        seen = {}
        while order and order not in seen:
            seen[order] = self.now
            tracks = {c: pattern_rows(self.data, u32(self.data, PATTERNS + 4 * self.data[ORDERS + 6 * order + c])[0])
                      for c in columns}
            order += 1
            for row in range(64):
                stop, ticks = False, None
                for c, rows in tracks.items():
                    a, b = rows.get(row, (0, 0))
                    self.event(c, a, b)
                    if b >> 1 == 0x7D:
                        speed, ticks = a & 0x7F, 1 if effect else None
                    elif b >> 1 == 0x7E:
                        order, stop = a, True
                    elif b >> 1 == 0x7F:
                        stop = True
                for _ in range(ticks or speed + 1):
                    self.tick()
                if stop:
                    break
        return seen.get(order)


def vgm(player, loop):
    body, clock, loop_at = bytearray(), 0, 0
    end = round(player.now)
    for at, port, reg, value in sorted(player.log, key=lambda e: e[0]) + [(end, None, 0, 0)]:
        if at > end:
            continue
        for target in ([round(loop)] if loop is not None and not loop_at and at >= loop else []) + [round(at)]:
            while clock < target:
                wait = min(target - clock, 0xFFFF)
                body += struct.pack("<BH", 0x61, wait)
                clock += wait
            loop_at = loop_at or (0x40 + len(body) if loop is not None and target == round(loop) else 0)
        if port is not None:
            body += bytes((0x52 + port, reg, value))
    body.append(0x66)
    header = bytearray(0x40)
    header[:4] = b"Vgm "
    struct.pack_into("<II", header, 4, 0x40 + len(body) - 4, 0x150)
    struct.pack_into("<I", header, 0x18, end)
    if loop is not None:
        struct.pack_into("<II", header, 0x1C, loop_at - 0x1C, end - round(loop))
    struct.pack_into("<I", header, 0x2C, 7670454)
    struct.pack_into("<I", header, 0x34, 0x0C)
    return bytes(header + body)


def save_wav(path, samples, rate):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as f:
        f.setparams((1, 1, round(rate), 0, "NONE", None))
        f.writeframes(bytes(v ^ 0x80 for v in samples))       # con signo en la ROM, sin signo en WAV


def save_sequence(name, player, loop=None):
    path = OUT / "audio" / f"{name}.vgm"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(vgm(player, loop))
    if FFMPEG:
        JOBS.append([FFMPEG, "-v", "error", "-y", "-f", "libgme", "-i", str(path),
                     "-t", f"{player.now / 44100:.3f}", str(path.with_suffix(".wav"))])
    return {"file": name, "seconds": round(player.now / 44100, 2),
            **({"loop_seconds": round(loop / 44100, 2)} if loop is not None else {})}


FFMPEG, JOBS = shutil.which("ffmpeg"), []


def main():
    data = load()
    index = {"pcm_rate": round(pcm_rate(SFX_STEP)), "effects": [], "drums": [], "songs": [], "fm_effects": [], "drum_sequences": []}
    ids = data[SFX_IDS:SFX_TABLE]
    for i in range(max(v for v in ids if v != SFX_NONE) + 1):
        start, length = u32(data, SFX_TABLE + 8 * i, 2)
        start += SFX_BASE
        assert start // 0x8000 == (start + length - 1) // 0x8000, f"el efecto {i} cruza un banco del Z80"
        name = f"effects/{i:02d}_id{ids.index(i):02x}"
        save_wav(OUT / "audio" / f"{name}.wav", data[start:start + length], pcm_rate(SFX_STEP))
        index["effects"].append({"file": name, "id": ids.index(i), "offset": hex(start), "bytes": length})
    for i in range(8):
        start, length = u16(data, DRUMS + 4 * i, 2)
        if length:
            for step in DRUM_STEPS[i]:
                name = f"drums/{i}_step{step}"
                save_wav(OUT / "audio" / f"{name}.wav", data[DRUM_BASE + start:DRUM_BASE + start + length], pcm_rate(step))
                index["drums"].append({"file": name, "offset": hex(DRUM_BASE + start), "bytes": length,
                                       "step": step, "rate": round(pcm_rate(step))})

    count = (FIRST_PATTERN - ORDERS) // 6
    for name, order in SONGS.items():
        player = Player(data)
        loop = player.play(order, 6)
        assert loop is not None, f"{name} no llega a su bucle"
        index["songs"].append({"order": order, **save_sequence(f"music/{name}", player, loop)})
    for order in range(1, count):            # efectos: solo usan la columna 4 (FM) o la 5 (percusión)
        used = [c for c in range(6) if data[ORDERS + 6 * order + c]]
        if used not in ([4], [5]):
            continue
        player = Player(data)
        player.play(order, 0 if used == [4] else 1, used)
        player.now = max(player.now, player.drum_end) + 44100
        kind, folder = ("fm_effects", "fm") if used == [4] else ("drum_sequences", "drum_sequences")
        index[kind].append({"id": order, **save_sequence(f"{folder}/{order:02x}", player)})
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(lambda job: subprocess.run(job, check=True), JOBS))
    (OUT / "audio" / "audio.json").write_text(json.dumps(index, indent=1), encoding="utf-8")
    print("audio:", ", ".join(f"{len(v)} {k}" for k, v in index.items() if isinstance(v, list)),
          "" if FFMPEG else "(sin ffmpeg: música y FM solo en VGM)")


if __name__ == "__main__":
    main()
