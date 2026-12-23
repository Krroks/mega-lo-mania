# What the ROM does and how it works here

**English** · [Español](ROM.es.md)

Taken from `Tyrants - Fight through Time (USA).bin` by reading the disassembly and running it in an emulator.
`0x…` addresses are in ROM and `0xFF…` ones in RAM. The rules are in `sim.gd`; screens and panels, in `main.gd`.

## Time

- One tick every 6 frames (`0x5CB0`): 10 per second. It only runs during play, and stops while paused.
- Every 4 frames **one** of the 16 sectors is processed (`0xAAA8`), with the ticks that have passed since its last turn.
- A task advances by `ticks × rate`, where `rate = n − n²/1996` for n men, up to `constant × 6 × effort` (`0xABEE`).

| Task | Threshold | Address |
|---|---|---|
| Capture a sector | 48000 | `0xAC88` |
| Build | 24000 | `0xAC6E` |
| Birth of one person | 6000, with n = idle people + 1 | `0xAFA8` |
| Extract half a unit | 3000 | `0xB214` |
| Design | 1500 × effort | `0xB2DA` |
| Manufacture | 9000 × max(1, level − sector level + 1) | `0xAD0C` |

## Economy

- Each sector has its own people, materials, designs and level. The maximum is 998 people; with 500 idle, nobody is born.
- Surface elements are gathered automatically; pits need level 1 or higher, and everything else needs a mine (`0xA620`).
- Mine from level 3, factory from level 4 and laboratory from level 5, counting from 0.
- The four levels of the epoch can be designed. From level 6 a laboratory is needed.
- Below level 4 weapons are made by hand as they are used; from level 4, in the factory.
- Three design points raise the level (`0xA898`), and the buildings' health rises in proportion.

## Combat and sectors

- A team's damage is its strength × ticks / 100, rounded up (`0xC3D0`): between 25 and 99 % goes to the troops, the same share of the
  rest to the defences, and whatever is left to the buildings. Unarmed men do not damage buildings, except in Megalomania.
- When the tower falls, the idle people, designs and stocks are lost, and the sector is left without an owner (`0xCAD6`).
- An empty sector is captured by the only team with troops in it, if it has no allies (`0xB086`).
- By land you can reach whatever borders a chain of your own or allied sectors; from the biplane on, anywhere (`0x6EAA`, `0xD428`).
- Leaving a sector with enemies in it costs the player between 10 and 50 % of the troops, and the rivals between 5 and 10 % (`0xC0FE`).
- The nuke takes a countdown and then devastates the sector; the nuke defence stops it and may send it back (`0xC1C2`).
- **Shields in the corner** (`0x6698`): one slot per living player and one shield per alliance. If anyone in the alliance has soldiers in
  the sector, their numbers replace the shield. The slot freed by an alliance holds a black shield, used to break your own.
- Alliances: at least two sides must remain. If only allies are left, the alliance breaks (`0x884E`, `0x6634`).
- The rivals follow the AI at `0x80E8`, with the ROM's four personalities and its random number generator (`0x5ED0`).

## Campaign

- Three islands per epoch, in any order. You start with 100 men; those sent to an island you win are spent, and losing or
  quitting gives them back. Each epoch adds 100 more.
- When allocating, one man is always kept back for each island still to be played in the epoch (`0x12426`): out of 100 you can send 98.
- In the ninth epoch sectors are shut down to store people (`0xCE3E`). One tenth of them play Megalomania; if nobody has been
  stored, the epoch is repeated.

## Screen

- A panel icon at (x, y) appears centred on (x + 10, y + 92), and its number starts at y + 88. The sector is drawn at (96, 24).
  Measured by comparing captures: Aloha's map and panel land on exactly the same pixel.
- The second word of each icon's descriptor holds its `gfx/sprites` id.
- Panels (`0xFF1560`): 0 main, 1 works, 2 stocks, 3 design, 4 factory, 5 shields, 6 defences, 7 army, 8 plans,
  9 a single plan, 15 pause. The help texts are the ROM's own.
- B adds or selects (left button), C subtracts (right), START is pause (space).
- A (also on the keyboard) takes the cursor from the map to the menu, then to the current sector on the minimap, the runner and back to the
  map (`0x136E4`).
- Troops are picked up by clicking anywhere on the sector map or on its minimap square (`0x1423E`); the army details show by themselves
  while the cursor is over the map (`0x6842`).
- With the d-pad the cursor jumps to the nearest icon within 32° of that direction or, if there is none, within 59° (`0x13D46`). During
  play the eight points 40 pixels away also count. The jump slows down just as in the ROM.
- With nothing in hand, clicking a weapon installed on a building returns it to the tower, whichever panel is open (`0xE8B0`).

| Xbox controller | Does | Mega Drive |
|---|---|---|
| D-pad | jump from icon to icon | d-pad |
| Left stick | move the cursor freely | does not exist |
| A | select or add; repeats while held | B |
| B | subtract; repeats while held | C |
| X | jump between map, menu, minimap and runner | A |
| LB | back to the main panel (Escape) | does not exist |
| Menu (Start) | pause; outside play, same as A | START |
| Y | 1× or 2× speed | runner icon |
| View (Back) | turn the help on or off | options menu |

## Sound

Everything comes from `out/audio`. The rules are in `sound.gd`, and what each event plays, in `_announce` in `main.gd`.

- **Music** (`0x81BC8`): `0x77` on the title screen, player select and the ending; `0x8B` at sunset, in the options and when allocating;
  `0x48` on the island. Silence after quitting. Each change fades out over 16 frames and in over 16 (`0x82EA4`).
- **Effects** (`0x81BEC`, `0x81C24`): one at a time, and a new one cuts off the previous one. Tables: shot `0x7DE0`, impact `0x7EA4`, death
  `0x7D02`, collapse `0x7C12` and hammering while capturing `0x7BEE`. Menus make no sound when pressed, in the ROM either.
- **Voices** (`0x82F24`): they share a channel with the percussion, which goes quiet while they speak. Only one waits, the most important
  (`0x748C`, lowest number). Each voice has an internal name next to the table at `0x776C`.

| Event | Voice | Priority |
|---|---|---|
| Pause | 30 | 0 |
| Island won, island lost | 3A, 48 | 1 |
| Rival proposing, accepting or refusing an alliance | 08 16 4F 0F, 09 17 50 10, 0A 18 51 11 | 2 |
| Tower below 20 %, sector lost | 47, 3B | 3 |
| Sector taken, nuke received, nuke launched, new level | 39, 46, 40, 58 | 4 |
| Exact design with and without a laboratory, element exhausted | 4D, 1D, 33 | 5 |
| Ordinary design with and without a laboratory | 4B, 1E | 6 |
| Production finished or stopped; mine, laboratory or factory lost | 06; 31, 4C, 04 | 7 |
| Quitting: a rival laughs | 0C 1A 52 15 | 8 |

Compared with the emulator's audio: the three songs and the FM effects (0.67 to 1.06) come out at a volume close to that of their WAVs, the percussion at 0.78 and
the voices at 0.255. The shot and death sounds have been seen being requested in ROM battles with every weapon.

- **Lips** (`0x7632`): the twelve alliance voices carry a list of mouths (`0x7724`), moving on to the next one every 6 frames. The
  mouths are sprites 481 to 488, two per rival, placed over the face according to `0xE2EC`. They match
  captures of the ROM; 481 has only been seen half drawn there.
- **Sound test** (`0x12990`): 43 effects (`0x4C` to `0x76`), 3 songs (0 is silence) and 34 voices. They play even when turned off
  in the options. D-pad left and right change the number and A plays it; with the mouse, click the number with either button.

## Shots

Each figure or defence fires on its own: it reloads for a number of cycles that depends on the weapon (`0x1988C`) and then rolls a die every cycle
(`0x198B6`). The `SHOTS` table in `main.gd` gives the shots per second of each figure, measured in the emulator over 200 to 400 seconds.
With 20 men per side, the totals per second are:

| Weapon | Shots | Weapon | Shots |
|---|---|---|---|
| Rocks | 2.5 | Cannon | 1.7 |
| Catapult | 2.1 | Unarmed | 1.3 |
| Pike | 1.9 | Biplane | 0.57 |
| Longbow | 2.9 | Jet | 0.22 |
| Giant catapult | 1.6 | Spaceship | 0.78 |

The ROM only shows one or two aircraft at a time, so their rate does not depend on how many there are. They do not fire over their own or an allied sector
(`0x1AD04`). The level 3 defence does not launch anything either (`0x1B0B4`).

**Auto slow** (`0xD5BC`): when an enemy enters one of your sectors where there were no others, the speed goes back to the lowest.

## Title

With the clock in an American time zone (UTC−2 or further west) the *Tyrants* title appears; elsewhere, the *Mega lo Mania* one. This is an addition:
in the ROMs each region has its own. `title_mega.png` comes from `Mega lo Mania (Japan).bin`: tileset 8 of the table at `0x24C20`, palette 8 of
`0x2477C` and maps `0x68434` (row 1) and `0x646B4` (row 17, from tile `0x4F`). The Virgin and Sensible logos are objects 459 and 440.

## Approximate or different

- **Speed**: in the ROM the runner icon does not change the game clock, only the animations. Here it really is 1× and 2×.
- **Notices**: besides the voice, a sign appears with text of our own. "We are being attacked" and others that have no voice in the ROM are only a sign.
- **Mixing**: in the ROM an effect takes a channel away from the music, and a voice takes its percussion. Here they play on top.
- **Music option**: in the ROM it only turns off the island music; here, all of it.
- **Defence fire rate**: measured only on Aloha's tower. In the ROM it also depends on which way each port faces.
- **Aircraft**: they sound again every 1.5 to 5 seconds. In the ROM, every time one crosses the map.
- **Faces**: they do not blink. In the ROM they do, at random.
- **Megalomania with fewer than 10 stored**: one tenth would be zero, so here the ninth epoch is repeated.
- **Saving**: the ROM gives a password; here a file is written.
- **New game**: it is not in the ROM's options; here it sits below LOAD and SAVE.
- **Time left** on works and designs: in seconds. The unit the ROM shows has not been verified.
- **D-pad**: in the ROM the free points compete with the icons. Here they only count when there is nothing to click in that direction, because
  the stick is there for moving freely. It does not stop at empty defence ports either.
- **Picking up troops**: in the ROM the order expires after a while and the bottom 20 pixels of the map do not respond. Here it does not expire and the whole map works.
- **Troops on the map**: up to about 16 figures. Their walking, the shots and the explosions are only visual.
- **No capture to compare them with**: the works panel, the factory quantity, the shutdown icon, the yes/no of the
  alliances, devastated or shut-down sectors on the minimap, and the ending. They use the ROM's sprites, placed by eye.
- **Checked against RAM**: birth and gathering rates on Aloha. Combat, nukes and alliances come from reading the code; no
  ROM game has been reproduced move by move.
