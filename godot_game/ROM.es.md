# Qué hace la ROM y cómo está aquí

[English](ROM.md) · **Español**

Sacado de `Tyrants - Fight through Time (USA).bin` leyendo el desensamblado y ejecutándola en un emulador.
Las direcciones `0x…` son de la ROM y `0xFF…` de la RAM. Las reglas están en `sim.gd`; pantallas y paneles, en `main.gd`.

## Tiempo

- Un tic cada 6 fotogramas (`0x5CB0`): 10 por segundo. Solo corre en la partida, y se para en la pausa.
- Cada 4 fotogramas se atiende **uno** de los 16 sectores (`0xAAA8`), con los tics que hayan pasado desde su último turno.
- Una tarea avanza `tics × ritmo`, con `ritmo = n − n²/1996` para n hombres, hasta `constante × 6 × esfuerzo` (`0xABEE`).

| Tarea | Umbral | Dirección |
|---|---|---|
| Capturar un sector | 48000 | `0xAC88` |
| Construir | 24000 | `0xAC6E` |
| Nacer una persona | 6000, con los libres + 1 | `0xAFA8` |
| Extraer media unidad | 3000 | `0xB214` |
| Diseñar | 1500 × esfuerzo | `0xB2DA` |
| Fabricar | 9000 × max(1, nivel − nivel del sector + 1) | `0xAD0C` |

## Economía

- Cada sector tiene su gente, su material, sus diseños y su nivel. Máximo 998 personas; con 500 ociosas no nace nadie.
- Lo de la superficie se recoge solo; los pozos piden nivel 1 o más, y lo demás una mina (`0xA620`).
- Mina desde el nivel 3, fábrica desde el 4 y laboratorio desde el 5, contando desde 0.
- Se diseñan los cuatro niveles de la época. Desde el nivel 6 hace falta laboratorio.
- Por debajo del nivel 4 las armas se hacen a mano al usarlas; desde el 4, en la fábrica.
- Tres puntos de diseño suben de nivel (`0xA898`), y la vida de los edificios sube en proporción.

## Combate y sectores

- El daño de un equipo es su fuerza × tics / 100, redondeado hacia arriba (`0xC3D0`): entre 25 y 99 % a las tropas, igual del
  resto a las defensas, y lo que sobre a los edificios. Los hombres sin armas no dañan edificios, salvo en Megalomania.
- Al caer la torre se pierden la gente libre, los diseños y las existencias, y el sector queda sin dueño (`0xCAD6`).
- Un sector vacío lo captura el único equipo que tenga tropas en él, si no tiene aliados (`0xB086`).
- Por tierra se llega a lo contiguo a una cadena propia o aliada; desde el biplano, a cualquier sitio (`0x6EAA`, `0xD428`).
- Irse de un sector con enemigos cuesta entre 10 y 50 % de la tropa al jugador, y entre 5 y 10 % a los rivales (`0xC0FE`).
- La bomba tarda una cuenta atrás y arrasa el sector; la defensa nuclear la para y puede devolverla (`0xC1C2`).
- **Escudos de la esquina** (`0x6698`): hay un hueco por jugador vivo y un escudo por alianza. Si alguno de la alianza tiene soldados en
  el sector, sus cifras sustituyen al escudo. El hueco que deja una alianza lleva un escudo negro, que sirve para romper la propia.
- Alianzas: tienen que quedar al menos dos bandos. Si solo quedan aliados, la alianza se rompe (`0x884E`, `0x6634`).
- Los rivales siguen la IA de `0x80E8`, con las cuatro personalidades de la ROM y su generador de azar (`0x5ED0`).

## Campaña

- Tres islas por época, en cualquier orden. Se empieza con 100 hombres; los enviados a una isla ganada se gastan, y perder o
  abandonar los devuelve. Cada época da 100 más.
- Al repartir se guarda siempre un hombre por cada isla que falte en la época (`0x12426`): de 100 se pueden mandar 98.
- En la novena época se clausuran sectores para guardar gente (`0xCE3E`). Una décima parte juega Megalomania; si no hay nadie
  guardado, se repite la época.

## Pantalla

- Un icono de panel en (x, y) se ve centrado en (x + 10, y + 92), y su número empieza en y + 88. El sector se dibuja en (96, 24).
  Medido comparando capturas: el mapa y el panel de Aloha caen en el mismo píxel.
- El descriptor de cada icono lleva en su segunda palabra el id de `gfx/sprites`.
- Paneles (`0xFF1560`): 0 principal, 1 obras, 2 existencias, 3 diseño, 4 fábrica, 5 escudos, 6 defensas, 7 ejército, 8 planos,
  9 un plano, 15 pausa. Los textos de ayuda son los de la ROM.
- B suma o elige (botón izquierdo), C resta (derecho), START es la pausa (espacio).
- A (también en el teclado) lleva el cursor del mapa al menú, de ahí al sector actual del minimapa, al corredor y otra vez al mapa (`0x136E4`).
- Las tropas se recogen pulsando en cualquier punto del mapa del sector o en su casilla del minimapa (`0x1423E`); el detalle de ejércitos sale
  solo mientras el cursor está sobre el mapa (`0x6842`).
- Con la cruceta el cursor salta al icono más cercano a menos de 32° de esa dirección o, si no hay, de 59° (`0x13D46`). En la
  partida valen también los ocho puntos a 40 píxeles. El salto frena igual que en la ROM.
- Con la mano vacía, pulsar un arma instalada en un edificio la devuelve a la torre, sea cual sea el panel abierto (`0xE8B0`).

| Mando de Xbox | Hace | Mega Drive |
|---|---|---|
| Cruceta | saltar de icono en icono | cruceta |
| Stick izquierdo | mover el cursor libremente | no existe |
| A | elegir o sumar; mantenido, sigue | B |
| B | restar; mantenido, sigue | C |
| X | saltar entre mapa, menú, minimapa y corredor | A |
| LB | volver al panel principal (Escape) | no existe |
| Menú (Start) | pausa; fuera de la partida, como A | START |
| Y | velocidad 1× o 2× | icono del corredor |
| Vista (Back) | poner o quitar la ayuda | menú de opciones |

## Sonido

Todo sale de `out/audio`. Las reglas están en `sound.gd`, y qué suena con cada suceso, en `_announce` de `main.gd`.

- **Música** (`0x81BC8`): `0x77` en la portada, la elección de jugador y el final; `0x8B` en el atardecer, las opciones y el reparto;
  `0x48` en la isla. Al abandonar, silencio. Cada cambio funde 16 fotogramas de salida y 16 de entrada (`0x82EA4`).
- **Efectos** (`0x81BEC`, `0x81C24`): uno a la vez, y el nuevo corta al anterior. Tablas: disparo `0x7DE0`, impacto `0x7EA4`, muerte
  `0x7D02`, derrumbe `0x7C12` y martillazos al capturar `0x7BEE`. Los menús no suenan al pulsar, tampoco en la ROM.
- **Voces** (`0x82F24`): comparten canal con la percusión, que se calla mientras hablan. Espera una sola, la más importante
  (`0x748C`, número más bajo). Cada voz tiene un nombre interno junto a la tabla `0x776C`.

| Suceso | Voz | Prioridad |
|---|---|---|
| Pausa | 30 | 0 |
| Isla ganada, isla perdida | 3A, 48 | 1 |
| Rival que propone, acepta o rechaza una alianza | 08 16 4F 0F, 09 17 50 10, 0A 18 51 11 | 2 |
| Torre por debajo del 20 %, sector perdido | 47, 3B | 3 |
| Sector tomado, bomba recibida, bomba lanzada, nivel nuevo | 39, 46, 40, 58 | 4 |
| Diseño exacto con y sin laboratorio, elemento agotado | 4D, 1D, 33 | 5 |
| Diseño corriente con y sin laboratorio | 4B, 1E | 6 |
| Producción acabada o parada; mina, laboratorio o fábrica perdidos | 06; 31, 4C, 04 | 7 |
| Abandono: se ríe un rival | 0C 1A 52 15 | 8 |

Comparado con el audio del emulador: las tres canciones y los efectos FM (de 0,67 a 1,06) salen a un volumen parecido al de sus WAV, la percusión a 0,78 y
las voces a 0,255. Los sonidos de disparo y muerte se han visto pedir en batallas de la ROM con cada arma.

- **Labios** (`0x7632`): las doce voces de alianza traen una lista de bocas (`0x7724`) y se pasa a la siguiente cada 6 fotogramas. Las
  bocas son los sprites 481 a 488, dos por rival, puestos sobre la cara según `0xE2EC`. Coinciden con
  capturas de la ROM; la 481 solo se ha visto allí pintada a medias.
- **Prueba de sonido** (`0x12990`): 43 efectos (`0x4C` a `0x76`), 3 músicas (0 es silencio) y 34 voces. Se oyen aunque estén apagados
  en las opciones. La cruceta a los lados cambia el número y A lo reproduce; con el ratón, el número se pulsa con los dos botones.

## Disparos

Cada figura o defensa dispara por su cuenta: recarga unos ciclos según el arma (`0x1988C`) y luego tira un dado en cada ciclo
(`0x198B6`). La tabla `SHOTS` de `main.gd` da los disparos por segundo de cada figura, medidos en el emulador durante entre 200 y 400 segundos.
Con 20 hombres por bando salen, en total por segundo:

| Arma | Disparos | Arma | Disparos |
|---|---|---|---|
| Piedras | 2,5 | Cañón | 1,7 |
| Catapulta | 2,1 | Sin armas | 1,3 |
| Pica | 1,9 | Biplano | 0,57 |
| Arco largo | 2,9 | Reactor | 0,22 |
| Catapulta gigante | 1,6 | Nave espacial | 0,78 |

En la ROM solo se ve un avión o dos a la vez, así que su ritmo no depende de cuántos haya. Sobre un sector propio o aliado no disparan
(`0x1AD04`). La defensa de nivel 3 tampoco lanza nada (`0x1B0B4`).

**Auto slow** (`0xD5BC`): cuando un enemigo entra en un sector propio donde no había otros, la velocidad vuelve a la más baja.

## Título

Con el reloj en zona horaria americana (UTC−2 o más al oeste) sale el de *Tyrants*; en el resto, el de *Mega lo Mania*. Es un añadido:
en la ROM cada región lleva el suyo. `title_mega.png` sale de `Mega lo Mania (Japan).bin`: tileset 8 de la tabla `0x24C20`, paleta 8 de
`0x2477C` y mapas `0x68434` (fila 1) y `0x646B4` (fila 17, desde el tile `0x4F`). Los logos de Virgin y Sensible son los objetos 459 y 440.

## Aproximado o distinto

- **Velocidad**: en la ROM el icono del corredor no cambia el reloj de la partida, solo las animaciones. Aquí es 1× y 2× de verdad.
- **Avisos**: además de la voz, sale un letrero con texto propio. «We are being attacked» y otros sin voz en la ROM son solo letrero.
- **Mezcla**: en la ROM un efecto le quita un canal a la música, y una voz, su percusión. Aquí suenan encima.
- **Opción de música**: en la ROM solo apaga la de las islas; aquí, toda.
- **Cadencia de las defensas**: medida solo en la torre de Aloha. En la ROM depende también de hacia dónde mire cada hueco.
- **Aviones**: vuelven a sonar cada 1,5 a 5 segundos. En la ROM, cada vez que uno cruza el mapa.
- **Caras**: no parpadean. En la ROM sí, al azar.
- **Megalomania con menos de 10 guardados**: la décima parte sería cero, así que aquí se repite la novena época.
- **Guardar**: la ROM da una clave; aquí se escribe un archivo.
- **New game**: en las opciones de la ROM no está; aquí va debajo de LOAD y SAVE.
- **Tiempo que falta** en obras y diseños: en segundos. La unidad que enseña la ROM no está comprobada.
- **Cruceta**: en la ROM los puntos libres compiten con los iconos. Aquí solo cuentan si no hay nada que pulsar en esa dirección, porque para moverse
  libremente está el stick. Tampoco para en los huecos de defensa vacíos.
- **Recoger tropas**: en la ROM la orden caduca al rato y los 20 píxeles de abajo del mapa no responden. Aquí no caduca y vale todo el mapa.
- **Tropas en el mapa**: hasta unas 16 figuras. Su paseo, los disparos y las explosiones son solo dibujo.
- **Sin captura con que compararlos**: el panel de obras, la cantidad en la fábrica, el icono de clausura, el sí/no de las
  alianzas, los sectores arrasados o clausurados en el minimapa y el final. Usan los sprites de la ROM, colocados a ojo.
- **Cotejado con la RAM**: ritmo de nacimientos y recogida en Aloha. Combate, bombas y alianzas salen de leer el código; no hay
  una partida de la ROM reproducida jugada a jugada.
