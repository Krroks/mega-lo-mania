"""Sprites sueltos de las versiones japonesas (FM Towns y Sharp X68000), que comparten dibujos y orden.

Los ficheros .IMG/.TBL solo dicen dónde empieza cada sprite. Su ancho se dedujo una vez buscando cada uno dentro
de las hojas de Amiga y exigiendo además que cuadre con el relleno a 8 píxeles de X68000. Unos pocos
(5 edificios, 3 islas, 2 iconos) no están en Amiga o son ambiguos: llevan el ancho de sus vecinos.
La sombra 16 de FEATUR sale de su descriptor en MLM.EXP (`botc`, 448x10 a 640). La fuente es de 16x12 a 640 puntos de ancho; el resto, a 320.
"""
import numpy as np

from comun import save_png

SPRITES = {  # hoja: anchos de sus sprites, "ancho*veces"
    "ICOND1": "12*4 11 15*3 32*8 19*10 16*97 13*11 16*40 6*4 16*12 32*3 6*20",
    "ICOND2": "6*30 5*3 12*2 10*3 7*2 19*4 17*2 9 6*8 5*40 11*15 40 30 20 10 38 28 18 8 36 26 16 6 34 24 14 4 "
        "32 22 12 2 15*3 14*2 9 15 16 14 7*2 9 32 48 35 38*2 24 23 22 23 22 13*2 11*4 12*2 4*4 20 15 "
        "22*10 12*3 6*88",
    "ICOND3": "10*32 8 16*30 5*2 6 7*2 4*24 8",
    "ARMY1": "16*32 5*24",
    "ARMY2": "16*24 9 8*2 16*2 6*6 5*6 6*12",
    "ARMY3": "16*24 8*2 16*2 7*2 16*2 8*3 7*3 6*9 2*3 7*3",
    "ARMY4": "16*24 6*2 16*5 8*3 9*9 8*3 9*3 10*3 9*3 4*3 10*3 4*6",
    "ARMY5": "16*24 14 6*2 16*2 14*3 4*3 5*6 4*3 13*3 14*3 4*12 5*3 4*3",
    "ARMY6": "16*24 10 8 13*3 9*3 8*3 5*3 9*3 8*3 5*6 13*3 6*3 13*3 4*3 13*3 6*3 5*3 4*3",
    "ARMY7": "32*4 16*8 4 2*8 11*8 8 9 8*9 7*3 6*3 8*6",
    "ARMY8": "31*4 16*8 13 8*6 16*12 8*3 5*3 8*3 9*3 8*3 10*3",
    "ARMY9": "16*4 22*4 16*12 14*4",
    "ARMY10": "31*4 16*20 11*3 16 15 14 16*6 11*3",
    "ARMY11A": "16*33 9*2 16*2",
    "ARMY11B": "16*38",
    "BUILD1": "60*4",
    "BUILD2": "60*4",
    "BUILD3": "60*4",
    "BUILD4": "60*4",
    "BUILD5": "60*4",
    "BUILD6": "60*4",
    "BUILD7": "60*4",
    "BUILD8": "60*4",
    "BUILD9": "60*4",
    "BUILD10": "60*4",
    "FEATUR": "124 159 31 42 40 48 28 37 40 28 48 17 48 40 37 28 224 22*2 17 22 8 15 47",
    "SMALLMAP": "22*61",
    "ISLAND": "48*28",
    "PFONT": "16*193",
}


def widths(sheet):
    return [int(w) for run in SPRITES[sheet].split() for w, _, n in [run.partition("*")] for _ in range(int(n or 1))]


def save_sprites(inventory, sheet, sprites, palette):
    """Un PNG por sprite, con el color 0 transparente, y todos juntos en `<hoja>.png`."""
    folder, paths = inventory.root / "sprites" / sheet.lower(), []
    x = y = tall = 0
    places = []
    for i, sprite in enumerate(sprites):
        paths.append(folder / f"{i:03}.png")
        save_png(sprite, palette, paths[-1], transparent=True)
        h, w = sprite.shape
        if x + w > 512:
            x, y, tall = 0, y + tall + 1, 0
        places.append((y, x))
        x, tall = x + w + 1, max(tall, h)
    together = np.zeros((y + tall, 512), np.uint8)
    for (y, x), sprite in zip(places, sprites):
        together[y:y + sprite.shape[0], x:x + sprite.shape[1]] = sprite
    paths.append(folder.with_suffix(".png"))
    save_png(together, palette, paths[-1], transparent=True)
    return paths
