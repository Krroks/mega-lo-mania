"""Extrae los gráficos, voces, efectos y música de los dos discos de Amiga a out_sistemas/amiga/."""
import struct

from chips import ffmpeg, save_all
from comun import Inventory, ilbm, open_image, svx

ARCHIVE = "Mega-Lo-Mania_Amiga_EN.zip"
# Volcados [a]: los únicos sin sectores dañados (en los otros fallan mlm_load2 en el disco 1 y nelem en el 2).
DISKS = "5d0daeac5c47829f44349957cfa8f49db39670f3", "119eaec20d946d115c1728203a068976625b719e"
EFFECTS = {"machinegun", "cannon2", "harearg3b", "musk", "throw", "wwind2", "missile1d", "xplo", "spit2", "stick1",
           "harearg2B", "GRUNT1d", "laser2b"}
INSTRUMENTS = {"hist", "lomg1b", "orch", "stub2", "maj", "sn", "tymp"}


def files(disk):
    """{nombre: contenido}. Directorio en 0x400; cada sector son 510 bytes y {pista.b, sector.b} del siguiente."""
    assert disk[0x400:0x40A] == b"Sensi disk"
    found = {}
    for at in range(0x420, 0xC00, 32):
        entry = disk[at:at + 32]
        if not entry[0]:
            break
        name = entry[:16].split(b"\0")[0].decode("latin-1")
        size, = struct.unpack_from(">I", entry, 16)
        track, sector = entry[26], entry[27]
        if name == "mlm":  # el programa va aparte: sectores seguidos y enteros, con el tamaño al final
            start, (size,) = (entry[24] * 11 + entry[25]) * 512, struct.unpack_from(">I", entry, 28)
            found[name] = disk[start:start + size]
            continue
        data = b""
        while len(data) < size:
            block = disk[(track * 11 + sector) * 512:][:512]
            data += block[:510]
            track, sector = block[510:]
        assert not track | sector, f"{name}: la cadena no acaba donde dice el directorio"
        found[name] = data[:size]
    assert len(found) == disk[0x41B], "el directorio anuncia otro número de ficheros"
    return found


def main():
    first, second = (files(open_image(ARCHIVE, sha)) for sha in DISKS)
    assert first["mod.music"] == second.pop("mod.music")
    everything = {**first, **second}
    inventory = Inventory("amiga")
    for name, data in everything.items():
        if data[8:12] == b"ILBM":
            pixels, palette = ilbm(data)
            inventory.image(name, data, pixels, palette, "CMAP del fichero", f"imagenes/{name}.png")
        elif data[8:12] == b"8SVX":
            samples, rate, loop = svx(data)
            folder = "efectos" if name in EFFECTS else "instrumentos" if name in INSTRUMENTS else "voces"
            inventory.sound(name, data, samples, rate, f"{folder}/{name.strip('-')}.wav", loop=loop)
        elif name.startswith("mod."):
            assert data[1080:1084] == b"M.K."
            lengths = sum(struct.unpack_from(">H", data, 42 + 30 * i)[0] * 2 for i in range(31))
            assert len(data) == 1084 + 1024 * (max(data[952:1080]) + 1) + lengths, f"{name}: módulo incompleto"
            path = inventory.root / "musica" / f"{name[4:]}.mod"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            wav, notes = save_all(path.parent, {name[4:]: (ffmpeg(path, "-f", "libopenmpt", rate=48000), None)}, 48000)
            inventory.add(name, data, "música", [path, *wav], **notes)
        else:
            inventory.add(name, data, "no es un recurso", note={"mlm": "programa", "keydisk": "protección anticopia"}[name])
    inventory.close(everything)


if __name__ == "__main__":
    main()
