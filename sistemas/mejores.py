"""Junta en out_sistemas/mejores/ la mejor versión de cada gráfico y sonido, copiada de lo que sacan los demás programas.

Uso: python sistemas/mejores.py   (después de extraer los seis sistemas)
El porqué de cada elección queda en out_sistemas/mejores/LEEME.md y, fichero a fichero, en origen.json.
"""
import json
import shutil

from comun import HERE, OUT

DOS, DOS_EN, TOWNS, X68 = "dos/comun/imagenes", "dos/ingles/imagenes", "fm-towns", "x68000"
MEGA = "../out"
# (carpeta, título, motivo, {nombre nuevo: origen}); si el origen lleva *, se copian todos con su nombre detrás del nuevo
CHOICE = [
    ("graficos/juego", "Gráficos de la partida: DOS con VGA",
     "Es la única versión con dibujos nuevos para 256 colores: edificios con una paleta por época, terreno con 16 tonos en vez "
     "de 4, paisaje, caras, aviones, misiles y cráteres. Los soldados y los iconos son los mismos de 16 colores que en Amiga. "
     "Mega Drive usa los dibujos de Amiga con las paletas de su consola; la sombra de los edificios de VGA es negra, como el fondo de la hoja. "
     "Cada hoja lleva varias paletas: `iconos_y_caras_mcons` y `soldados_mrmies` para iconos y soldados, `_cara1` a `_cara4` para "
     "cada retrato, `_equipo1` a `_equipo4` para los aviones y misiles de cada bando y `accidentes_meatures_bordes` para los bordes "
     "del sector.", {
         "edificios": f"{DOS}/MUILDS.png", "soldados": f"{DOS}/MRMIES*.png", "iconos_y_caras": f"{DOS}/MCONS*.png",
         "islas": f"{DOS}/MSLANDS.png", "accidentes": f"{DOS}/MEATURES*.png", "mapas": f"{DOS}/MMALLMAP*.png",
         "terreno": f"{DOS}/MTSLABS*.png", "marcos": f"{DOS}/MORDER.png"}),
    ("graficos/pantallas", "Pantallas, introducción y créditos: DOS con VGA",
     "Hasta 227 colores a 320 puntos de ancho, frente a los 32 de Amiga. Textos en inglés; en dos/ están en francés y alemán.", {
         "estrellas": f"{DOS}/MTARFLD.png", "amanecer": f"{DOS}/MUNRISE.png", "logo": f"{DOS}/MH.png",
         "victoria": f"{DOS}/MONSCR.png", "elegir_dios": f"{DOS_EN}/MELECT.png", "intro_y_creditos": f"{DOS_EN}/M?E.png",
         "intro_y_creditos_": f"{DOS_EN}/M1?E.png"}),
    ("graficos/alta_resolucion", "Introducción y finales a 640x400: FM Towns",
     "Menos colores (16) que DOS, pero el doble de resolución. Los finales con el retrato de cada dios solo están en las "
     "versiones japonesas.", {"intro": f"{TOWNS}/opening1/load*.png", "final": f"{TOWNS}/ending/*.png"}),
    ("graficos/exclusivos", "Lo que solo tiene un sistema", "Logotipos y la letra de los menús japoneses.", {
        "x68000_imagineer": f"{X68}/pantallas/img*logo*.png", "x68000_final": f"{X68}/pantallas/endgrp.png",
        "fm-towns_letra": f"{TOWNS}/sprites/pfont.png", "megadrive_tyrants": f"{MEGA}/screens/title.png",
        "megadrive_virgin": f"{MEGA}/screens/virgin_logo_unused.png"}),
    ("musica", "Música",
     "Las dos melodías que comparten varios sistemas van en la versión de Amiga: es la original, con instrumentos grabados. "
     "En el resto no hay coincidencia clara entre sistemas, así que van todas; `megadrive_8b` "
     "puede ser una versión corta de `music_amiga`.", {
         "intro_amiga": "amiga/musica/warintro.wav", "music_amiga": "amiga/musica/music.wav",
         "megadrive_48": f"{MEGA}/audio/music/song_48.wav", "megadrive_8b": f"{MEGA}/audio/music/song_8b.wav", "dos_adlib_tunes": "dos/comun/musica/TUNES.wav",
         "dos_adlib_tuneg": "dos/comun/musica/TUNEG.wav", "fm-towns_mop": f"{TOWNS}/musica/mop.wav",
         "fm-towns_mpm": f"{TOWNS}/musica/mpm.wav", "x68000_xop": f"{X68}/musica/xop.wav",
         "x68000_xpm": f"{X68}/musica/xpm.wav", "atari-st_2": "atari-st/musica/musica_2.wav"}),
    ("efectos/grabados", "Efectos grabados: Amiga",
     "FM Towns lleva las mismas grabaciones; Amiga guarda la velocidad original. El rayo de llegada y el de salida solo están "
     "en FM Towns.", {"amiga": "amiga/efectos/*.wav", "fm-towns_llegada": f"{TOWNS}/efectos/beamin.wav",
                      "fm-towns_salida": f"{TOWNS}/efectos/beamout.wav"}),
    ("efectos/sintetizados", "Efectos de chip: a elegir de oído",
     "Van los tres juegos en síntesis FM: AdLib de DOS, Mega Drive y X68000. No hay medida que diga cuál suena mejor. Quedan "
     "fuera los de Atari ST y el altavoz del PC, de ondas más simples.",
     {"dos_adlib": "dos/comun/efectos/MLMA_*.wav", "megadrive": f"{MEGA}/audio/fm/*.wav", "x68000": f"{X68}/efectos/fm_*.wav"}),
]
# Voces de FM Towns: el número es el que usa también la Mega Drive; el nombre, el de esa grabación en Amiga.
VOICES = ("04 fdest 06 prodrun 08 djoin 09 dwhy 10 no 12 dpath 15 myside 16 yougotit 17 noway 21 laff 22 awanna 23 asisi "
          "24 anowork 26 alaff 29 ergo 30 desready 48 hold 49 ndest 51 nelem 57 arconq 58 arwon 59 arsect 64 arnuke "
          "70 da-nuked 71 da-tower 72 da-over 75 labdesign 76 labdest 77 labpuk 79 pmyteam 80 pverywell 81 pno 82 pmmm "
          "88 teklev").split()
CHOICE.append(("voces", "Voces: FM Towns",
               "La grabación es la misma en Amiga, DOS, Atari ST y FM Towns. Amiga parte algunas frases en trozos para ahorrar "
               "memoria, DOS las acelera todas a 16 kHz y Atari ST las baja a 9,6 kHz; FM Towns las tiene enteras y a su velocidad. "
               "Mega Drive las lleva a 10 kHz y X68000 comprimidas en ADPCM, con menos agudos.",
               {f"{n}_{name}": f"{TOWNS}/voces/seq{n}.wav" for n, name in zip(VOICES[::2], VOICES[1::2])}))


def main():
    root, origin, text = OUT / "mejores", {}, ["# Mejor versión de cada gráfico y sonido\n"]
    for folder, title, reason, files in CHOICE:
        count = len(origin)
        for name, pattern in files.items():
            found = sorted(OUT.glob(pattern)) if ".." not in pattern else sorted((HERE / "out").glob(pattern[len(MEGA) + 1:]))
            assert found, f"falta {pattern}: hay que extraer antes ese sistema"
            for source in found:
                suffix = f"_{source.stem.lower()}" if "*" in pattern or "?" in pattern else ""
                target = root / folder / f"{name.rstrip('_')}{suffix}{source.suffix}"
                key = target.relative_to(root).as_posix()
                assert key not in origin, key
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source, target)
                origin[key] = source.relative_to(HERE).as_posix()
        text.append(f"## {title}\n\n`{folder}/`, {len(origin) - count} ficheros. {reason}\n")
    voices = {p.stem for p in (OUT / TOWNS / "voces").glob("*.wav")}
    assert voices == {f"seq{n}" for n in VOICES[::2]}, voices ^ {f"seq{n}" for n in VOICES[::2]}
    root.joinpath("origen.json").write_text(json.dumps(origin, ensure_ascii=False, indent=1), encoding="utf-8")
    root.joinpath("LEEME.md").write_text("\n".join(text), encoding="utf-8")
    print(f"mejores: {len(origin)} ficheros")


if __name__ == "__main__":
    main()
