# Mega lo Mania en Godot

[English](README.md) · **Español**

Recreación jugable de **Mega lo Mania** / **Tyrants: Fight through Time** (Sensible Software, Mega Drive, 1992) en Godot 4.
Las reglas, los menús, los gráficos y el sonido siguen a la ROM original, que se leyó desensamblada y ejecutándola en un emulador.

| | |
|---|---|
| ![Portada de Mega lo Mania](docs/titulo_mega.png) | ![Portada de Tyrants](docs/titulo_tyrants.png) |
| ![Elección de jugador](docs/jugador.png) | ![Elección de isla al atardecer](docs/islas.png) |
| ![Batalla en un sector](docs/batalla.png) | ![Scarlet propone una alianza](docs/alianza.png) |

> **Este repositorio no incluye las ROM ni nada extraído de ellas.** Para jugar necesitas las tuyas.

## Qué tiene

- La campaña entera: 28 islas en nueve épocas y la batalla final de Megalomania, contra uno a tres rivales.
- Tiempo real a 320×224, con pausa y velocidad 1× o 2×.
- Diseño y fabricación de armas, minas, laboratorios, alianzas y clausura de sectores.
- La música, los efectos y las voces, con los rivales moviendo los labios al hablar, y prueba de sonido.
- Ratón, teclado y mando de Xbox (este último, sin probar aún con un mando físico).
- La portada cambia con la zona horaria del reloj: *Tyrants* en América y *Mega lo Mania* en el resto.

## Cómo jugar

Hace falta [Godot 4.6](https://godotengine.org/download), Python 3 con `numpy` y `pillow`, y [ffmpeg](https://ffmpeg.org) con `libgme` en el PATH
(sin él no se generan la música ni parte de los efectos).

1. Copia estas dos ROM en la carpeta del repositorio, con estos nombres:

   | Archivo | SHA-1 |
   |---|---|
   | `Tyrants - Fight through Time (USA).bin` | `99ae974fccebfbf6f5a4738e953ad55181144a99` |
   | `Mega lo Mania (Japan).bin` | `66e391c69dfbe7329654550ebf4464b4f426c5a0` |

2. Extrae los datos. Se guardan en `out/`, unos 100 MB:

   ```
   pip install numpy pillow
   python palettes.py
   python gfx.py
   python tilemaps.py
   python tables.py
   python audio.py
   python godot_game/title_mega.py
   ```

3. Arranca el juego:

   ```
   godot --path godot_game
   ```

### Opcional: los mejores gráficos y sonidos de cada versión

El juego puede cambiar lo de Mega Drive por algo mejor: los gráficos de 256 colores de DOS, las voces de FM Towns y los efectos grabados y la música de Amiga.
Deja `Mega-Lo-Mania_Amiga_EN.zip`, `Mega-Lo-Mania_DOS_EN-FR-DE.zip` y `Mega-Lo-Mania_FM-Towns_JA.zip` en la carpeta del repositorio, instala [Rust](https://rustup.rs) (`rustc` compila los emuladores de los chips de sonido) y ejecuta:

   ```
   python sistemas/amiga.py
   python sistemas/dos.py
   python sistemas/towns.py
   python sistemas/juego.py
   ```

El resultado queda en `out_sistemas/juego/` y el juego lo usa solo. Si borras esa carpeta, vuelve la versión de Mega Drive.
Siempre son de Mega Drive los soldados, las esferas de la última época, los misiles que defienden un edificio, los iconos, el logo de *Tyrants*, la música de las islas y los pocos efectos sin equivalente conocido.

## Controles

| Acción | Ratón y teclado | Mando |
|---|---|---|
| Mover el cursor | Ratón | Stick izquierdo; la cruceta salta de icono en icono |
| Elegir o sumar | Botón izquierdo | A |
| Restar | Botón derecho | B |
| Saltar entre mapa, menú, minimapa e icono de velocidad | A | X |
| Volver al panel principal | Esc | LB |
| Pausa | Espacio | Start |
| Velocidad 1× / 2× | V | Y |
| Ayuda de los iconos | H | Back |

## Qué hay en cada carpeta

- [`godot_game/`](godot_game): el juego. `sim.gd` lleva las reglas; `main.gd`, las pantallas; `sound.gd`, el sonido.
- [`godot_game/ROM.es.md`](godot_game/ROM.es.md): qué hace la ROM, con sus direcciones, y en qué se aparta el juego de ella.
- [`godot_viewer/`](godot_viewer): visor de los datos extraídos. El juego usa su código para leerlos.
- `*.py`: los extractores de la ROM.
- [`sistemas/`](sistemas): los extractores de las versiones de Amiga, Atari ST, DOS, FM Towns y X68000.

Pruebas automáticas, con los datos ya extraídos:

```
godot --headless --path godot_game --script selftest.gd
```

## Aviso

Proyecto de aficionado, sin relación con los titulares. *Mega lo Mania*, *Tyrants* y sus gráficos, música y voces pertenecen a sus dueños;
las capturas se muestran solo para enseñar el proyecto.
