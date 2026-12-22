"""Extrae las paletas CRAM a out/palettes/ (JSON + muestras PNG)."""
import json

import numpy as np

from rom import OUT, PALETTE_COUNT, PALETTE_TABLE, cram, load, rgb, save, u16, u32

# Pantallas que cargan cada juego, según las llamadas a 0x16AC / 0x16E6.
USED_BY = {0: "introducción", 2: "juego, atardecer y elección de jugador", 3: "rutina 0x21FFA", 4: "final", 5: "rutina 0xBC0",
           7: "logo de Virgin (sin llamadas directas en USA)", 8: "título", 9: "bloqueo regional"}
CYCLE = 0x24316, 0x24392  # degradado que recorre la rutina 0x1096, 12 colores cada vez


def main():
    data, out = load(), OUT / "palettes"
    sets = []
    for i in range(PALETTE_COUNT):
        words = cram(data, i)
        assert not any(w & 0xF111 for w in words), f"paleta {i}: no es CRAM válida"
        save(np.kron(np.arange(64, dtype=np.uint8).reshape(4, 16), np.ones((16, 16), np.uint8)),
             words, out / f"set{i}.png")
        sets.append({"set": i, "offset": hex(u32(data, PALETTE_TABLE + 4 * i)[0]), "used_by": USED_BY.get(i),
                     "lines": [[{"cram": f"{w:04X}", "rgb": "#%02X%02X%02X" % rgb(w)} for w in words[n:n + 16]]
                               for n in range(0, 64, 16)]})
    cycle = u16(data, CYCLE[0], (CYCLE[1] - CYCLE[0]) // 2)
    (out / "palettes.json").write_text(json.dumps(
        {"sets": sets, "cycle": {"offset": hex(CYCLE[0]), "cram": [f"{w:04X}" for w in cycle]}},
        indent=1, ensure_ascii=False), encoding="utf-8")
    print(f"palettes: {len(sets)} juegos de 64 colores")


if __name__ == "__main__":
    main()
