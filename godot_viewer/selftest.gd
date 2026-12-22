extends SceneTree
## Autocomprobación: godot --headless --path godot_viewer --script selftest.gd [-- otra/carpeta/out]
## Sale con 0 solo si todo out/ carga, todas las referencias existen y los 203 sectores se abren en el visor.

const Data := preload("res://data.gd")
const TILES_START := 0x25696    # primer tile de all_tiles.png (gfx.py, TILE_AREA)
const EXPECTED := {"islas": 28, "sectores": 203, "terrenos": 16, "objetos de terreno": 728, "solares": 64,
	"elementos": 20, "diseños": 30, "paletas": 10, "tilesets": 10, "sprites": 501, "imágenes de objeto": 458,
	"fuentes": 7, "pantallas": 11, "tilemaps": 14, "ids de objeto": 462, "objetos inferred": 5,
	"objetos sin imagen": 7, "WAV": 94, "VGM": 49, "avisos": 3, "sectores con sprites": 203,
	"objetos con sprite": 8195, "sprites de edificio": 25, "sectores con pit": 99}


## Un error de GDScript no cambia el código de salida: se cuentan aquí para que la prueba falle.
class ErrorCounter extends Logger:
	var count := 0
	func _log_error(_function, _file, _line, _code, _rationale, _editor, type, _traces) -> void:
		if type != ERROR_TYPE_WARNING:
			count += 1


var data: Data
var failures: Array[String] = []
var counts := {}
var palettes := {}              # juego -> 4 líneas de {color: true}


func _process(_delta: float) -> bool:
	quit(1)                     # si algo aborta a medias, el resultado ya es fallo
	var logger := ErrorCounter.new()
	OS.add_logger(logger)
	var args := OS.get_cmdline_user_args()
	data = Data.new(args[0]) if args else Data.new()
	failures.append_array(data.errors)
	if failures.is_empty():
		_check_palettes()
		_check_graphics()
		_check_screens()
		_check_tables()
		_check_sectors()
		_check_teams()
		_check_audio()
		_check_map_sprites()
		if failures.is_empty():   # el visor da por buenos los datos
			_check_viewer()
		for name in EXPECTED:
			_expect(counts.get(name) == EXPECTED[name], "%s: %s, se esperaban %d" % [name, counts.get(name), EXPECTED[name]])
	_expect(logger.count == 0, "%d errores del motor o de script" % logger.count)
	OS.remove_logger(logger)
	for failure in failures:
		print("FALLO ", failure)
	print("%s: %s, %d fallos en %s" % ["ERROR" if failures else "OK", counts, failures.size(), data.root])
	if failures.is_empty():
		quit(0)
	return true


func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


func _check_palettes() -> void:
	counts["paletas"] = data.json["palettes/palettes"].sets.size()
	for palette in data.json["palettes/palettes"].sets:
		var lines: Array[Dictionary] = []
		var sample: Image = data.images["palettes/set%d.png" % palette.set]
		_expect(palette.lines.size() == 4, "paleta %d: no tiene 4 líneas" % palette.set)
		for y in palette.lines.size():
			var line := {}
			_expect(palette.lines[y].size() == 16, "paleta %d línea %d: no tiene 16 colores" % [palette.set, y])
			for x in palette.lines[y].size():
				var color := Color(palette.lines[y][x].rgb)
				line[color.to_abgr32()] = true
				_expect(sample.get_pixel(x * 16, y * 16) == color, "paleta %d (%d, %d): el PNG no coincide" % [palette.set, y, x])
			lines.append(line)
		palettes[int(palette.set)] = lines


## Todos los píxeles opacos deben salir de la paleta declarada (de una sola línea si se indica).
func _check_colors(path: String, palette: int, line := -1) -> void:
	if not palettes.has(palette):
		failures.append("%s: la paleta %d no existe" % [path, palette])
		return
	var allowed := {}
	for i in 4:
		if line < 0 or line == i:
			allowed.merge(palettes[palette][i])
	for pixel in data.images[path].get_data().to_int32_array():
		pixel &= 0xFFFFFFFF
		if pixel >> 24 and not allowed.has(pixel):
			failures.append("%s: color %08X fuera de la paleta %d" % [path, pixel, palette])
			return


func _check_size(path: String, entry: Dictionary) -> void:
	_expect(data.images[path].get_size() == Vector2i(int(entry.width), int(entry.height)), path + ": tamaño distinto del de gfx.json")


func _check_graphics() -> void:
	var gfx: Dictionary = data.json["gfx/gfx"]
	counts["tilesets"] = gfx.tilesets.size()
	counts["sprites"] = gfx.sprites.size()
	counts["imágenes de objeto"] = gfx.objects.size()
	counts["fuentes"] = data.json["fonts/fonts"].size()
	var ids := {}
	counts["objetos inferred"] = 0
	for object in gfx.objects.values():
		ids[int(object.id)] = true
		counts["objetos inferred"] += int(object.get("inferred", false))
	counts["objetos sin imagen"] = gfx.objects_missing.size()
	for id in gfx.objects_missing:
		_expect(not ids.has(int(id)), "objeto %s: figura sin imagen y la tiene" % id)
		ids[int(id)] = true
	counts["ids de objeto"] = ids.size()
	for i in gfx.tilesets.size():
		_expect(data.images["gfx/tileset%d.png" % i].get_size() == Vector2i(256, ceili(_tile_count(i) / 32.0) * 8), "tileset %d: tamaño distinto del de gfx.json" % i)
	for sprite in gfx.sprites:
		_check_size(Data.sprite_path(sprite.id), sprite)
		_check_colors(Data.sprite_path(sprite.id), Data.GAME_PALETTE, 0)
	for name in gfx.objects:
		var object: Dictionary = gfx.objects[name]
		var path := "gfx/objects/%s.png" % name
		_check_size(path, object)
		# "equipo" o null: el PNG está guardado con la línea 0.
		_check_colors(path, int(object.palette_set), int(object.palette_line) if object.palette_line is float else 0)
	for font in data.json["fonts/fonts"]:
		for id in data.json["fonts/fonts"][font].sprites:
			_expect(id >= 0 and id < gfx.sprites.size(), "fuente %s: el sprite %d no existe" % [font, id])


## El recoloreado debe dar lo mismo que las hojas sprites_sheet_lineN.png, que el extractor hizo con la paleta real.
func _check_teams() -> void:
	for team in range(1, 4):
		var path := "gfx/sprites_sheet_line%d.png" % team
		var sheet := Image.load_from_file(data.root.path_join(path)) if data._exists(path) else null
		if sheet == null:
			failures.append(path + ": no se puede leer")
			continue
		sheet.convert(Image.FORMAT_RGBA8)
		for sprite in data.json["gfx/gfx"].sprites:
			var size := Vector2i(int(sprite.width), int(sprite.height))
			if size.x > 64 or size.y > 64:   # fuera de la cuadrícula de 16 columnas de 64x64
				continue
			var drawn := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
			drawn.fill(Color.BLACK)
			drawn.blend_rect(data.recolored(Data.sprite_path(sprite.id), team), Rect2i(Vector2i.ZERO, size), Vector2i.ZERO)
			var cell := Vector2i(int(sprite.id) % 16, int(sprite.id) / 16) * 64
			_expect(drawn.get_data() == sheet.get_region(Rect2i(cell, size)).get_data(), "sprite %d: mal recoloreado para el equipo %d" % [sprite.id, team])


func _check_audio() -> void:   # que existan ya lo exige data.gd
	counts["WAV"] = data.audio.filter(func(path): return path.ends_with(".wav")).size()
	counts["VGM"] = data.audio.filter(func(path): return path.ends_with(".vgm")).size()


func _tile_count(tileset: int) -> int:
	return data.json["gfx/gfx"].tilesets[tileset].reduce(func(total, block): return total + int(block.tiles), 0)


func _check_screens() -> void:
	var screens: Dictionary = data.json["screens/screens"]
	counts["pantallas"] = screens.size()
	counts["tilemaps"] = data.tilemaps.size()
	for name in screens:
		var screen: Dictionary = screens[name]
		_check_colors("screens/%s.png" % name, int(screen.palette_set))
		var available := 0
		if screen.tileset is String:  # bloque suelto: su dirección, no un índice de tileset
			available = data.images["gfx/all_tiles.png"].get_height() / 8 * 32 - (screen.tileset.hex_to_int() - TILES_START) / 32
		else:
			available = _tile_count(int(screen.tileset))
		for offset in screen.tilemaps:
			var rows: Array = data.tilemaps[offset]
			_expect(not rows.is_empty(), "tilemap %s: vacío" % offset)
			for row in rows:
				_expect(row.size() == rows[0].size(), "tilemap %s: filas desiguales" % offset)
				for cell in row:
					# out/ no exporta el primer tile de cada capa, así que esto es el mínimo exigible.
					_expect(cell & 0x7FF < available, "tilemap %s: tile %d fuera del tileset" % [offset, cell & 0x7FF])


func _check_tables() -> void:
	var names: Array = data.json["tables/elements"].map(func(element): return element.name)
	var recipes: Dictionary = data.json["tables/recipes"]
	var combat: Dictionary = data.json["tables/combat"]
	var units: Array = (combat.army.units + combat.defence.units).map(func(unit): return unit.name)
	counts["elementos"] = names.size()
	counts["diseños"] = recipes.designs.size()
	for design in recipes.designs:
		_expect(design.kind == "shield" or design.name in units, "diseño %s: sin datos de combate" % design.name)
		for ingredient in design.ingredients:
			for element in ingredient.any_of:
				_expect(element in names, "diseño %s: el elemento %s no existe" % [design.name, element])


func _check_sectors() -> void:
	var names: Array = data.json["tables/elements"].map(func(element): return element.name)
	var terrains: Array = data.json["islands/terrain"]
	counts["islas"] = data.json["islands/islands"].size()
	counts["terrenos"] = terrains.size()
	counts["sectores"] = 0
	counts["solares"] = 0
	counts["objetos de terreno"] = 0
	for i in terrains.size():
		_expect(int(terrains[i].id) == i, "terreno %d: id descolocado" % i)
		counts["solares"] += terrains[i].buildings.size()
		counts["objetos de terreno"] += terrains[i].objects.size()
	for island in data.json["islands/islands"]:
		_check_colors(Data.island_path(island), Data.GAME_PALETTE, 0)
		_check_colors(Data.ground_path(island), Data.GAME_PALETTE)
		var filled := 0
		for row in island.grid:
			filled += row.size() - row.count(0.0)
		_expect(filled == island.sectors.size(), "%s: casillas y sectores no cuadran" % island.name)
		for sector in island.sectors:
			var where := "%s casilla %d" % [island.name, sector.cell]
			counts["sectores"] += 1
			_expect(island.grid[int(sector.cell) / 4][int(sector.cell) % 4] == sector.tile, where + ": tile distinto del de grid")
			_expect(sector.terrain >= 0 and sector.terrain < terrains.size(), where + ": el terreno no existe")
			for resource in sector.resources:
				_expect(resource.element in names, "%s: el elemento %s no existe" % [where, resource.element])


func _check_map_sprites() -> void:
	var map: Dictionary = data.json["object_sprites"]
	var terrains: Array = data.json["islands/terrain"]
	var ids := {}      # sprites usados en el mapa
	var expected: Array[Vector2i] = []
	var listed: Array[Vector2i] = []
	var sectors := {}
	for island in data.json["islands/islands"]:
		for sector in island.sectors:
			var key := Vector2i(int(island.id), int(sector.cell))
			expected.append(key)
			sectors[key] = [terrains[int(sector.terrain)], island]
	counts["objetos con sprite"] = 0
	for entry in map.sectors:
		var key := Vector2i(int(entry.island), int(entry.cell))
		listed.append(key)
		if not sectors.has(key):
			continue
		var objects: Array = sectors[key][0].objects
		_expect(entry.objects.size() == objects.size(), "object_sprites %s: %d sprites para %d objetos" % [key, entry.objects.size(), objects.size()])
		for i in mini(entry.objects.size(), objects.size()):
			# Solo falta sprite donde el juego no dibuja árboles: el bioma dust.
			var drawn: bool = sectors[key][1].biome != "dust" or objects[i].type in ["object_c", "object_d"]
			_expect((entry.objects[i] != null) == drawn, "object_sprites %s, objeto %d: sprite %s" % [key, i, entry.objects[i]])
			if entry.objects[i] != null:
				ids[int(entry.objects[i])] = true
				counts["objetos con sprite"] += 1
	counts["sectores con sprites"] = listed.size()
	_expect(listed == expected, "object_sprites: sus sectores no son los de islands.json")
	counts["sprites de edificio"] = 0
	_expect(map.buildings_by_level.keys() == map.cleared_by, "object_sprites: edificios distintos de cleared_by")
	for building in map.buildings_by_level:
		_expect(map.buildings_by_level[building].size() == 10, "object_sprites: %s no tiene 10 niveles" % building)
		for sprite in map.buildings_by_level[building]:
			if sprite != null:
				ids[int(sprite)] = true
				counts["sprites de edificio"] += 1
	counts["sectores con pit"] = 0
	var kinds := {}
	for element in data.json["tables/elements"]:
		kinds[element.name] = element.kind
	for i in mini(map.sectors.size(), expected.size()):
		var resources: Array = data.json["islands/islands"][expected[i].x].sectors.filter(func(s): return int(s.cell) == expected[i].y)[0].resources
		var pit := resources.any(func(resource): return kinds.get(resource.element) == "pit")
		_expect(map.sectors[i].pit == pit, "object_sprites %s: pit no cuadra con los recursos" % expected[i])
		counts["sectores con pit"] += int(pit)
	_expect(map.anchors.has(str(int(map.pit.sprite))), "object_sprites: el sprite de pit no tiene anchor")
	for parts in map.fixed:
		for part in parts:
			ids[int(part.sprite)] = true
	for anchor in map.anchors:
		ids[int(anchor)] = true
	_expect(map.draw_order_by_terrain.size() == terrains.size(), "object_sprites: faltan órdenes de dibujo")
	for i in mini(map.draw_order_by_terrain.size(), terrains.size()):
		var fixed_steps := range(terrains[i].fixed.size()).map(func(n): return ["fixed", float(n)])
		var steps: Array = fixed_steps + range(terrains[i].objects.size()).map(func(n): return ["objects", float(n)]) \
			+ terrains[i].buildings.keys().map(func(name): return ["buildings", name])
		var order: Array = map.draw_order_by_terrain[i]
		_expect(order.size() == steps.size() and steps.all(func(step): return step in order), "terreno %d: el orden de dibujo no cubre todo" % i)
		_expect(order.slice(0, fixed_steps.size()) == fixed_steps, "terreno %d: los rasgos fijos no van primero" % i)
		for id in terrains[i].fixed:
			_expect(id < map.fixed.size(), "terreno %d: el rasgo fijo %d no existe" % [i, id])
	_expect(map.palette_set == Data.GAME_PALETTE and map.palette_line == 3, "object_sprites: la paleta del mapa no es la 2, línea 3")
	for id in ids:
		if not data.images.has(Data.sprite_path(id)):
			failures.append("object_sprites: el sprite %d no existe" % id)
			continue
		var pixels: PackedInt32Array = data.recolored(Data.sprite_path(id), 3).get_data().to_int32_array()
		for pixel in pixels:
			if pixel >> 24 & 0xFF and not palettes[Data.GAME_PALETTE][3].has(pixel & 0xFFFFFFFF):
				failures.append("sprite %d: color fuera de la línea 3" % id)
				break


## Abre cada sector en la escena real y pulsa su casilla y todo lo que se ve, con y sin edificios.
func _check_viewer() -> void:
	var viewer: Control = load("res://main.tscn").instantiate()
	root.add_child(viewer)
	var islands: Array = data.json["islands/islands"]
	for i in islands.size():
		viewer.select_island(i)
		for sector in islands[i].sectors:
			var where := "visor, %s casilla %d" % [islands[i].name, sector.cell]
			var cell := Vector2(int(sector.cell) % 4, int(sector.cell) / 4)
			viewer.get_node("%IslandView").gui_input.emit(_click((cell * 16 + viewer.CELL_ORIGIN + Vector2(8, 8)) * viewer.ISLAND_SCALE))
			_expect(viewer.sector.cell == sector.cell, where + ": el clic no abre el sector")
			var terrain: Dictionary = data.json["islands/terrain"][int(sector.terrain)]
			_expect(viewer.markers.size() == terrain.objects.size() + terrain.buildings.size(), where + ": faltan marcadores")
			for built in [true, false]:
				viewer.get_node("%Built").button_pressed = built
				_check_clicks(viewer, where)
			viewer.get_node("%Built").button_pressed = true
			var warning: Dictionary = viewer.WARNINGS.get(islands[i].name, {})
			var expected: bool = not warning.is_empty() and warning.cell == int(sector.cell)
			_expect(viewer.get_node("%Sector").text.contains("AVISO") == expected, where + ": aviso mal puesto")
			if expected:
				var elements: Array = sector.resources.map(func(resource): return resource.element)
				_expect(warning.rom in elements and not warning.fans in elements, where + ": el aviso no cuadra con los recursos")
				counts["avisos"] = counts.get("avisos", 0) + 1
	_check_gallery(viewer)
	viewer.free()


func _check_clicks(viewer: Control, where: String) -> void:
	var sites := {}   # sprite que debe verse en cada solar
	var by_level: Dictionary = data.json["object_sprites"].buildings_by_level
	var built: bool = viewer.get_node("%Built").button_pressed
	var level: int = viewer.island.epoch - 1
	_expect(viewer.get_node("%Level").value == viewer.island.epoch, where + ": el nivel inicial no es la época")
	for building in by_level:
		sites[building] = by_level[building][level] if built else null
	var pit: bool = viewer.sector.resources.any(func(r): return r.element in ["moonlite", "planetarium", "bethlium", "solarium"])
	if built and pit and level in [1, 2, 9]:   # niveles 2, 3 y 10: hay torre pero no existe la mina
		sites["mine"] = 222.0
	for m in viewer.markers.size():
		var marker: Dictionary = viewer.markers[m]
		var cleared: bool = marker.type == "resource_object" and sites[marker.cleared_by] != null
		_expect(viewer.is_visible_marker(marker) != cleared, "%s: visibilidad incorrecta del marcador %d" % [where, m])
		if marker.site:
			_expect(viewer.sprite_of(marker) == sites[marker.type], "%s: sprite incorrecto en %s" % [where, marker.type])
		if cleared:
			continue
		viewer.get_node("%SectorView").gui_input.emit(_click(viewer.rect_of(marker).get_center() * viewer.SECTOR_SCALE))
		_expect(viewer.selected == m, "%s: el clic no elige el marcador %d" % [where, m])


## Elige cada entrada de la galería con un equipo distinto del azul: todas muestran imagen salvo las 7 que no la tienen.
func _check_gallery(viewer: Control) -> void:
	var tree: Tree = viewer.get_node("%Gallery")
	var preview: TextureRect = viewer.get_node("%Preview")
	var before: PackedByteArray = viewer.map_texture(223).get_image().get_data()
	viewer.textures.clear()
	viewer.get_node("%Team").select(1)
	_expect(viewer.map_texture(223).get_image().get_data() == before, "visor: el color de equipo cambia el mapa")
	var shown := 0
	var blank := 0
	for group in tree.get_root().get_children():
		for item in group.get_children():
			item.select(0)
			tree.item_selected.emit()
			var entry: Dictionary = item.get_metadata(0)
			_expect((preview.texture == null) == entry.path.is_empty(), "galería, %s: vista previa incorrecta" % item.get_text(0))
			_expect(viewer.get_node("%Details").text.begins_with(item.get_text(0)), "galería, %s: ficha incorrecta" % item.get_text(0))
			shown += int(preview.texture != null)
			blank += int(preview.texture == null)
	_expect(shown == 458 + 501 + 10 + 10 + 8, "galería: %d imágenes" % shown)
	_expect(blank == 7, "galería: %d entradas sin imagen" % blank)


func _click(position: Vector2) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.position = position
	return event
