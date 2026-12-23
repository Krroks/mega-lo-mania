# Mega lo Mania in Godot

**English** · [Español](README.es.md)

A playable remake of **Mega lo Mania** / **Tyrants: Fight through Time** (Sensible Software, Mega Drive / Genesis, 1992) in Godot 4.
The rules, menus, graphics and sound follow the original ROM, which was studied by disassembling it and running it in an emulator.

| | |
|---|---|
| ![Mega lo Mania title screen](docs/titulo_mega.png) | ![Tyrants title screen](docs/titulo_tyrants.png) |
| ![Player select](docs/jugador.png) | ![Choosing an island at sunset](docs/islas.png) |
| ![Battle in a sector](docs/batalla.png) | ![Scarlet proposes an alliance](docs/alianza.png) |

> **This repository does not include the ROMs or anything extracted from them.** You need your own to play.

## Features

- The full campaign: 28 islands, made up of nine epochs and the final Megalomania battle, against one to three rivals.
- Real time at 320×224, with pause and 1× or 2× speed.
- Weapon design and manufacture, mines, laboratories, alliances and sector closing.
- The original music, effects and voices, with rivals moving their lips as they speak, plus a sound test.
- Mouse, keyboard and Xbox controller (the controller has not been tried with real hardware yet).
- The title screen depends on the clock's time zone: *Tyrants* in the Americas and *Mega lo Mania* everywhere else.

The in-game text is in English. The code comments are in Spanish.

## How to play

You need [Godot 4.6](https://godotengine.org/download), Python 3 with `numpy` and `pillow`, and [ffmpeg](https://ffmpeg.org) with `libgme` on your PATH
(without it, the music and some of the effects are not generated).

1. Copy these two ROMs into the repository folder, with these names:

   | File | SHA-1 |
   |---|---|
   | `Tyrants - Fight through Time (USA).bin` | `99ae974fccebfbf6f5a4738e953ad55181144a99` |
   | `Mega lo Mania (Japan).bin` | `66e391c69dfbe7329654550ebf4464b4f426c5a0` |

2. Extract the data. It goes into `out/` and takes about 100 MB:

   ```
   pip install numpy pillow
   python palettes.py
   python gfx.py
   python tilemaps.py
   python tables.py
   python audio.py
   python godot_game/title_mega.py
   ```

3. Start the game:

   ```
   godot --path godot_game
   ```

### Optional: the best graphics and sound of each version

The game can replace the Mega Drive assets with better ones: the 256-colour DOS graphics, the FM Towns voices and the Amiga recorded effects and music.
Put `Mega-Lo-Mania_Amiga_EN.zip`, `Mega-Lo-Mania_DOS_EN-FR-DE.zip` and `Mega-Lo-Mania_FM-Towns_JA.zip` in the repository folder, install [Rust](https://rustup.rs) (`rustc` compiles the sound chip emulators) and run:

   ```
   python sistemas/amiga.py
   python sistemas/dos.py
   python sistemas/towns.py
   python sistemas/juego.py
   ```

The result goes into `out_sistemas/juego/` and the game picks it up on its own. Delete that folder to go back to the Mega Drive version.
These are always the Mega Drive ones: the soldiers, the spheres of the last epoch, the missiles guarding a building, the icons, the *Tyrants* logo, the island music and the few effects with no known counterpart.

## Controls

| Action | Mouse and keyboard | Controller |
|---|---|---|
| Move the cursor | Mouse | Left stick; the d-pad jumps from icon to icon |
| Select or add | Left button | A |
| Subtract | Right button | B |
| Jump between map, menu, minimap and speed icon | A | X |
| Back to the main panel | Esc | LB |
| Pause | Space | Start |
| 1× / 2× speed | V | Y |
| Icon help | H | Back |

## What is in each folder

- [`godot_game/`](godot_game): the game. `sim.gd` holds the rules, `main.gd` the screens and `sound.gd` the sound.
- [`godot_game/ROM.md`](godot_game/ROM.md): what the ROM does, with addresses, and where the game differs from it.
- [`godot_viewer/`](godot_viewer): a viewer for the extracted data. The game uses its code to read that data.
- `*.py`: the ROM extractors.
- [`sistemas/`](sistemas): the extractors for the Amiga, Atari ST, DOS, FM Towns and X68000 versions.

Automated tests, once the data has been extracted:

```
godot --headless --path godot_game --script selftest.gd
```

## Disclaimer

This is a fan project, not affiliated with the rights holders. *Mega lo Mania*, *Tyrants* and their graphics, music and voices belong to their owners;
the screenshots are only here to show the project.
