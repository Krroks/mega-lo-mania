"""Lo que comparten los extractores de cada sistema: abrir las imágenes de disco, descomprimir y guardar PNG/WAV."""
import hashlib
import io
import json
import struct
import wave
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent.parent
OUT = HERE / "out_sistemas"


def sha1(data):
    return hashlib.sha1(data).hexdigest()


def open_image(archive, sha):
    """Fichero de disco con ese SHA1 dentro de un zip (o de un zip dentro del zip)."""
    with zipfile.ZipFile(HERE / archive) as z:
        for name in z.namelist():
            data = z.read(name)
            if name.lower().endswith(".zip"):
                with zipfile.ZipFile(io.BytesIO(data)) as nested:
                    data = nested.read(nested.namelist()[0])
            if sha1(data) == sha:
                return data
    raise SystemExit(f"{archive}: no contiene la imagen con SHA1 {sha}; los extractores solo valen para esa")


def fat12(disk, big_endian=False):
    """{ruta: contenido} de un disquete FAT12. El X68000 guarda el BPB en big-endian y en otro orden."""
    if big_endian:
        size, per, fats, reserved, root, _, _, fat_size = struct.unpack_from(">HBBHHHBB", disk, 0x12)
    else:
        size, per, reserved, fats, root, _, _, fat_size = struct.unpack_from("<HBHBHHBH", disk, 11)
    fat = disk[reserved * size:(reserved + fat_size) * size]
    root_at = (reserved + fats * fat_size) * size
    data_at, cluster_size = root_at + root * 32, per * size

    def chain(cluster):
        parts, seen = [], set()
        while 2 <= cluster < 0xFF0:
            assert cluster not in seen, "cadena FAT en bucle"
            seen.add(cluster)
            parts.append(disk[data_at + (cluster - 2) * cluster_size:data_at + (cluster - 1) * cluster_size])
            pair = fat[cluster * 3 // 2] | fat[cluster * 3 // 2 + 1] << 8
            cluster = pair >> 4 if cluster & 1 else pair & 0xFFF
        return b"".join(parts)

    def walk(directory, prefix):
        for at in range(0, len(directory), 32):
            entry = directory[at:at + 32]
            if entry[0] == 0:
                return
            if entry[0] in (0xE5, 0x2E) or entry[11] & 8:
                continue
            name = (entry[:8].rstrip(b" ") + b"." + entry[8:11].rstrip(b" ")).decode("latin-1").rstrip(".")
            cluster, length = struct.unpack_from("<HI", entry, 26)
            content = chain(cluster)
            if entry[11] & 16:
                yield from walk(content, prefix + name + "/")
            else:
                assert len(content) >= length, f"{name}: cadena FAT cortada"
                yield prefix + name, content[:length]
    return dict(walk(disk[root_at:data_at], ""))


def iso9660(raw):
    """{ruta: contenido} de una pista MODE1/2352."""
    data = b"".join(raw[i + 16:i + 16 + 2048] for i in range(0, len(raw), 2352))

    def walk(sector, length, prefix):
        at, end = sector * 2048, sector * 2048 + length
        while at < end:
            if not data[at]:
                at = (at // 2048 + 1) * 2048
                continue
            entry = data[at:at + data[at]]
            at += data[at]
            name = entry[33:33 + entry[32]]
            if name in (b"\0", b"\1"):
                continue
            start, = struct.unpack_from("<I", entry, 2)
            size, = struct.unpack_from("<I", entry, 10)
            name = name.decode("latin-1").split(";")[0].rstrip(".")
            if entry[25] & 2:
                yield from walk(start, size, prefix + name + "/")
            else:
                assert start * 2048 + size <= len(data), f"{name}: fuera de la pista"
                yield prefix + name, data[start * 2048:start * 2048 + size]
    root = 16 * 2048 + 156
    return dict(walk(*struct.unpack_from("<I", data, root + 2), *struct.unpack_from("<I", data, root + 10), ""))


def lzhuf(data, size):
    """LZHUF de Yoshizaki: ventana de 4096, coincidencias de 3 a 60 y Huffman adaptativo."""
    n, longest, threshold = 4096, 60, 2
    n_char = 256 - threshold + longest
    table = n_char * 2 - 1
    root = table - 1
    freq = [1] * n_char + [0] * (table - n_char) + [0xFFFF]
    son = [i + table for i in range(n_char)] + [0] * (table - n_char)
    parent = [0] * (table + n_char)
    for i in range(n_char):
        parent[i + table] = i
    i = 0
    for j in range(n_char, table):
        freq[j], son[j] = freq[i] + freq[i + 1], i
        parent[i] = parent[i + 1] = j
        i += 2

    def rebuild():
        leaves = [((freq[k] + 1) // 2, son[k]) for k in range(table) if son[k] >= table]
        for k, (f, s) in enumerate(leaves):
            freq[k], son[k] = f, s
        i = 0
        for j in range(n_char, table):
            f = freq[i] + freq[i + 1]
            k = j - 1
            while f < freq[k]:
                k -= 1
            k += 1
            freq[k + 1:j + 1] = freq[k:j]
            freq[k] = f
            son[k + 1:j + 1] = son[k:j]
            son[k] = i
            i += 2
        for k in range(table):
            parent[son[k]] = k
            if son[k] < table:
                parent[son[k] + 1] = k

    def update(c):
        if freq[root] == 0x8000:
            rebuild()
        c = parent[c + table]
        while True:
            freq[c] += 1
            k = freq[c]
            other = c + 1
            if k > freq[other]:
                while k > freq[other + 1]:
                    other += 1
                freq[c], freq[other] = freq[other], k
                a, b = son[c], son[other]
                parent[a] = other
                if a < table:
                    parent[a + 1] = other
                parent[b] = c
                if b < table:
                    parent[b + 1] = c
                son[other], son[c] = a, b
                c = other
            c = parent[c]
            if c == 0:
                return

    # Los 6 bits altos de la distancia: códigos de 3 a 8 bits, en orden canónico.
    high = []
    for bits, count in ((3, 1), (4, 3), (5, 8), (6, 12), (7, 24), (8, 16)):
        for _ in range(count):
            high += [(len({h for h, _ in high}), bits)] * (1 << (8 - bits))
    total, pos = (len(data) + 8) * 8, 0

    def take(count):
        nonlocal pos
        pos += count
        assert pos <= total, "LZHUF: datos agotados"
        byte = (pos - count) >> 3
        return int.from_bytes(padded[byte:byte + 4], "big") >> (32 - count - (pos - count & 7)) & ((1 << count) - 1)

    padded = data + b"\0" * 8
    out = bytearray(b" " * n)
    while len(out) - n < size:
        c = son[root]
        while c < table:
            c = son[c + take(1)]
        c -= table
        update(c)
        if c < 256:
            out.append(c)
        else:
            value, bits = high[take(8)]
            pos -= 8 - bits
            start = len(out) - (value << 6 | take(6)) - 1
            # La ventana arranca en N-F, así que lo anterior al principio son espacios.
            for k in range(c - 255 + threshold):
                out.append(out[start + k] if start + k >= 0 else 32)
    assert len(out) - n == size, "LZHUF: tamaño inesperado"
    assert len(data) - (pos + 7) // 8 in (0, 1, 2, 3), f"LZHUF: sobran {len(data) - (pos + 7) // 8} bytes"
    return bytes(out[n:])


def crc16(data):
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = crc >> 1 ^ (0xA001 if crc & 1 else 0)
    return crc


def rnc1(data):
    """RNC ProPack, método 1. La cabecera trae el CRC de lo comprimido y de lo descomprimido."""
    assert data[:4] == b"RNC\1"
    size, packed, crc_out, crc_in = struct.unpack_from(">IIHH", data, 4)
    chunks, body = data[17], data[18:18 + packed]
    assert crc16(body) == crc_in, "RNC: CRC de entrada"
    body += b"\0" * 8
    at, buffer, count, out = 2, body[0] | body[1] << 8, 16, bytearray()

    def bits(n):
        nonlocal at, buffer, count
        value = buffer & ((1 << n) - 1)
        buffer >>= n
        count -= n
        if count < 16:
            buffer |= (body[at] | body[at + 1] << 8) << count
            at += 2
            count += 16
        return value

    def table():
        lengths = [bits(4) for _ in range(bits(5))]
        codes, code = {}, 0
        for length in range(1, 17):
            for symbol, l in enumerate(lengths):
                if l == length:
                    codes[length, int(f"{code:0{length}b}"[::-1], 2)] = symbol
                    code += 1
            code <<= 1
        return codes

    def symbol(codes):
        value = 0
        for length in range(1, 17):
            value |= bits(1) << length - 1
            if (length, value) in codes:
                s = codes[length, value]
                return s if s < 2 else 1 << s - 1 | bits(s - 1)
        raise ValueError("RNC: código inválido")

    buffer |= (body[2] | body[3] << 8) << 16
    at, count = 4, 32
    bits(2)
    for _ in range(chunks):
        raw, distance, length = table(), table(), table()
        for left in range(bits(16) - 1, -1, -1):
            n = symbol(raw)
            if n:
                # Los literales van intercalados: se devuelven los bytes leídos por adelantado.
                whole = count // 16
                at -= whole * 2
                count -= whole * 16
                buffer &= (1 << count) - 1
                out += body[at:at + n]
                at += n
                for _ in range(2 if count < 1 else 1):
                    buffer |= (body[at] | body[at + 1] << 8) << count
                    at += 2
                    count += 16
            if left:
                back = symbol(distance) + 1
                for _ in range(symbol(length) + 2):
                    out.append(out[-back])
    assert len(out) == size and crc16(out) == crc_out, "RNC: CRC de salida"
    return bytes(out)


def ilbm(data):
    """Píxeles (alto, ancho) y paleta RGB (o None) de un IFF ILBM (por planos) o PBM (un byte por píxel)."""
    assert data[:4] == b"FORM" and data[8:12] in (b"ILBM", b"PBM ")
    at, chunks = 12, {}
    while at + 8 <= len(data):
        size, = struct.unpack_from(">I", data, at + 4)
        chunks.setdefault(data[at:at + 4], data[at + 8:at + 8 + size])
        at += 8 + size + (size & 1)
    width, height, _, _, planes, mask, packed = struct.unpack_from(">HHhhBBB", chunks[b"BMHD"])
    body, line = chunks[b"BODY"], (width + 15) // 16 * 2
    cmap = chunks.get(b"CMAP")
    palette = [tuple(cmap[i:i + 3]) for i in range(0, len(cmap) - 2, 3)] if cmap else None
    if data[8:12] == b"PBM ":
        assert planes == 8 and packed and not width & 1
        return np.frombuffer(packbits(body, width * height), np.uint8).reshape(height, width), palette
    if packed:
        body = packbits(body, line * (planes + (mask == 1)) * height)
    raw = np.frombuffer(body, np.uint8, line * (planes + (mask == 1)) * height).reshape(height, -1, line)
    bit = np.unpackbits(raw[:, :planes], axis=2)[:, :, :width]
    return sum(bit[:, p] << p for p in range(planes)).astype(np.uint8), palette


def planar_words(data, width):
    """Cuatro planos de 1 bit entrelazados por palabras de 16 (el formato de pantalla del Atari ST)."""
    raw = np.frombuffer(data, np.uint8).reshape(-1, width // 16, 4, 2)
    bit = np.unpackbits(raw, axis=3)
    return sum(bit[:, :, p] << p for p in range(4)).reshape(-1, width).astype(np.uint8)


def nibbles(data, width):
    """Dos píxeles por byte, el alto primero."""
    raw = np.frombuffer(data, np.uint8)
    return np.stack((raw >> 4, raw & 15), -1).reshape(-1, width)


def packbits(data, size):
    out, at = bytearray(), 0
    while len(out) < size:
        n = data[at]
        at += 1
        if n < 128:
            out += data[at:at + n + 1]
            at += n + 1
        elif n > 128:
            out += data[at:at + 1] * (257 - n)
            at += 1
    assert len(out) == size, "ByteRun1: tamaño inesperado"
    return bytes(out)


def save_png(pixels, palette, path, transparent=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    image = Image.fromarray(np.ascontiguousarray(pixels, np.uint8), "P")
    image.putpalette([c for color in palette for c in color])
    image.save(path, **({"transparency": 0} if transparent else {}))


def save_wav(samples, rate, path):
    """WAV; `samples` en int8, int16 o decimales entre -1 y 1. Con dos dimensiones, una columna por canal."""
    path.parent.mkdir(parents=True, exist_ok=True)
    samples = np.asarray(samples)
    if samples.dtype.kind == "f":
        assert np.abs(samples).max(initial=0) <= 1, f"{path.name}: satura"
        samples = np.round(samples * 32767).astype(np.int16)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1 if samples.ndim == 1 else samples.shape[1])
        w.setsampwidth(samples.dtype.itemsize)
        w.setframerate(rate)
        w.writeframes((samples.astype(np.int16) + 128).astype(np.uint8).tobytes() if samples.dtype == np.int8
                      else samples.astype("<i2").tobytes())


def save_json(value, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=1, ensure_ascii=False), encoding="utf-8")


def svx(data):
    """Muestras int8, frecuencia y (inicio, largo) del bucle de un IFF 8SVX sin comprimir."""
    assert data[:4] == b"FORM" and data[8:12] == b"8SVX"
    header = data.index(b"VHDR") + 8
    once, repeat, _, rate, octaves, packed = struct.unpack_from(">IIIHBB", data, header)
    body = data.index(b"BODY")
    size, = struct.unpack_from(">I", data, body + 4)
    assert octaves == 1 and not packed and len(data) >= body + 8 + size, "8SVX fuera de lo esperado"
    return np.frombuffer(data, np.int8, size, body + 8), rate, (once, repeat)


def voc(data):
    """Muestras int8, frecuencia y bytes sobrantes tras el último bloque válido de un VOC de Creative."""
    assert data[:20] == b"Creative Voice File\x1a"
    at, = struct.unpack_from("<H", data, 20)
    parts, rates = [], set()
    while at < len(data) and data[at] in range(1, 8):
        kind, size = data[at], int.from_bytes(data[at + 1:at + 4], "little")
        body = data[at + 4:at + 4 + size]
        assert len(body) == size, "VOC: bloque cortado"
        if kind == 1:
            assert body[1] == 0, "VOC: códec comprimido"
            rates.add(round(1e6 / (256 - body[0])))
            parts.append(body[2:])
        elif kind == 2:
            parts.append(body)
        elif kind == 3:
            parts.append(b"\x80" * (int.from_bytes(body[:2], "little") + 1))
        at += 4 + size
    assert len(rates) == 1, f"VOC: frecuencias {rates}"
    return (np.frombuffer(b"".join(parts), np.uint8) ^ 0x80).view(np.int8), rates.pop(), len(data) - at if at < len(data) and data[at] else 0


class Inventory:
    """Qué se ha sacado de cada fichero original; ninguno puede quedar sin apuntar."""

    def __init__(self, system):
        self.root, self.system, self.files = OUT / system, system, {}

    def add(self, name, data, kind, outputs=(), **notes):
        assert name not in self.files, f"{name} apuntado dos veces"
        self.files[name] = {"bytes": len(data), "sha1": sha1(data), "kind": kind,
                            "outputs": [p.relative_to(self.root).as_posix() for p in outputs], **notes}

    def image(self, name, data, pixels, palette, palette_from, path, **notes):
        save_png(pixels, palette, self.root / path)
        self.add(name, data, "imagen", [self.root / path], width=pixels.shape[1], height=pixels.shape[0],
                 palette=palette_from, **notes)

    def sound(self, name, data, samples, rate, path, **notes):
        save_wav(samples, rate, self.root / path)
        self.add(name, data, "sonido", [self.root / path], rate=rate, samples=len(samples), **notes)

    def close(self, names):
        missing = set(names) - set(self.files)
        assert not missing, f"{self.system}: sin apuntar {sorted(missing)}"
        save_json(self.files, self.root / "inventario.json")
        count = {}
        for f in self.files.values():
            count[f["kind"]] = count.get(f["kind"], 0) + 1
        print(f"{self.system}: {len(self.files)} ficheros (" + ", ".join(f"{n} {k}" for k, n in sorted(count.items())) + ")")
