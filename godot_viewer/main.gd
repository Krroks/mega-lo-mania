extends VBoxContainer
## Visor de islas y sectores. Los nombres son los literales de out/. El mapa usa los sprites de object_sprites.json.

const Data := preload("res://data.gd")
const ISLAND_SCALE := 4.0
const SECTOR_SCALE := 3.0
const CELL_ORIGIN := Vector2(3, 3)   # borde de costa que asoma alrededor de cada casilla de 16x16
# La ROM dibuja el suelo en (88, 24) (0x181F2) y cada objeto en xy + (88, 8) (0x184DE y 0x292E).
const GROUND_ORIGIN := Vector2(0, 16)
const GROUND_SIZE := Vector2(224, 176)
const MARKER_SIZE := Vector2(8, 8)   # de los marcadores de lo que no tiene sprite
const PICK_MARGIN := 2.0             # los sprites de object_c y object_d son diminutos
const COLORS := {"object_a": Color("1b7f3b"), "object_c": Color("8e44ad"), "object_d": Color("c0392b"),
	"resource_object": Color("1f5fbf"), "site": Color("d35400")}
# Sectores donde la ROM y una base de datos de fans no coinciden. No consta en out/; se muestra lo de la ROM.
const WARNINGS := {"Ibiza": {"cell": 9, "rom": "moonlite", "fans": "rocks"},
	"Lada": {"cell": 13, "rom": "moonlite", "fans": "planetarium"},
	"Tapioca": {"cell": 1, "rom": "slate", "fans": "rocks"}}

var data := Data.new()
var textures := {}                   # ruta -> ImageTexture, creadas al usarse
var island: Dictionary
var sector: Dictionary
var markers: Array[Dictionary] = []  # {type, tag, xy, site, sprite, cleared_by}, en el orden en que se pintan
var map_entry: Dictionary            # la entrada del sector en object_sprites.json
var fixed: Array[Dictionary] = []    # rasgos fijos {sprite, xy}: van siempre debajo de todo lo demás
var selected := -1


func _ready() -> void:
	%Status.text = "%s · %d imágenes, %d tilemaps, %d audios, %d errores%s" % [data.root, data.images.size(),
		data.tilemaps.size(), data.audio.size(), data.errors.size(), "" if data.errors.is_empty() else ": " + data.errors[0]]
	if data.errors:
		%Status.modulate = Color.TOMATO
		return
	%IslandView.draw.connect(_draw_island)
	%IslandView.gui_input.connect(_on_island_input)
	%SectorView.draw.connect(_draw_sector)
	%SectorView.gui_input.connect(_on_sector_input)
	%Islands.item_selected.connect(select_island)
	%Built.toggled.connect(func(_on): _refresh_map())
	%Tags.toggled.connect(func(_on): _refresh_map())
	%Level.value_changed.connect(func(_level): _refresh_map())
	for item in data.json["islands/islands"]:
		var warning := " · aviso en casilla %d" % WARNINGS[item.name].cell if WARNINGS.has(item.name) else ""
		%Islands.add_item("%d  %s%s" % [item.id + 1, item.name, warning])
	%"Gráficos".setup(data)
	_fill_recipes()
	_fill_tree(%Combate, %Combate.create_item(), data.json["tables/combat"])
	%Islands.select(0)
	select_island(0)


func select_island(index: int) -> void:
	island = data.json["islands/islands"][index]
	%Level.set_value_no_signal(island.epoch)   # nivel con el que empiezan sus sectores (0x16152 y 0x6942)
	select_sector(island.sectors[0])


func select_sector(value: Dictionary) -> void:
	sector = value
	markers.clear()
	fixed.clear()
	selected = -1
	var map: Dictionary = data.json["object_sprites"]
	var terrain: Dictionary = data.json["islands/terrain"][int(sector.terrain)]
	map_entry = {}
	for entry in map.sectors:
		if entry.island == island.id and entry.cell == sector.cell:
			map_entry = entry
	for step in map.draw_order_by_terrain[int(sector.terrain)]:
		match step[0]:
			"fixed":
				for part in map.fixed[int(terrain.fixed[step[1]])]:
					fixed.append({"sprite": int(part.sprite), "xy": _vector(part.xy)})
			"buildings":
				markers.append({"type": step[1], "tag": step[1], "xy": _vector(terrain.buildings[step[1]]), "site": true,
					"sprite": null, "cleared_by": ""})
			"objects":
				var object: Dictionary = terrain.objects[step[1]]
				var variant: bool = object.has("variant")
				markers.append({"type": object.type, "xy": _vector(object.xy), "site": false, "sprite": map_entry.objects[step[1]],
					"tag": str(int(object.variant)) if variant else object.type.right(1),
					"cleared_by": map.cleared_by[object.variant] if variant else ""})
	%Title.text = "%s · sector de la casilla %d" % [island.name, sector.cell]
	_refresh()


## Sector de la isla bajo un punto en píxeles de su imagen, o {} si la casilla está vacía.
func sector_at(point: Vector2) -> Dictionary:
	var cell := Vector2i(((point - CELL_ORIGIN) / 16).floor())
	if Rect2i(0, 0, 4, 4).has_point(cell):
		for item in island.sectors:
			if int(item.cell) == cell.y * 4 + cell.x:
				return item
	return {}


func _vector(xy: Array) -> Vector2:
	return Vector2(xy[0], xy[1])


## Sprite del solar al nivel elegido, con todo lo posible construido; null si el juego no dibuja nada en él.
func building_sprite(building: String) -> Variant:
	if not %Built.button_pressed:
		return null
	var map: Dictionary = data.json["object_sprites"]
	var sprite: Variant = map.buildings_by_level[building][int(%Level.value) - 1]
	if sprite == null and building == map.pit.building and map_entry.pit and %Level.value >= map.pit.min_level:
		return map.pit.sprite
	return sprite


## Sprite con el que se pinta un marcador, o null si el juego no dibuja nada en ese sitio.
func sprite_of(marker: Dictionary) -> Variant:
	return building_sprite(marker.type) if marker.site else marker.sprite


## Un resource_object desaparece cuando su solar deja de estar vacío.
func is_visible_marker(marker: Dictionary) -> bool:
	return marker.cleared_by.is_empty() or building_sprite(marker.cleared_by) == null


## Zona que ocupa un marcador, en coordenadas xy del sector.
func rect_of(marker: Dictionary) -> Rect2:
	var sprite: Variant = sprite_of(marker)
	if sprite == null:
		return Rect2(marker.xy if marker.site else marker.xy - MARKER_SIZE / 2, MARKER_SIZE)
	var anchor: Array = data.json["object_sprites"].anchors.get(str(int(sprite)), [0, 0])
	return Rect2(marker.xy - _vector(anchor), data.images[Data.sprite_path(sprite)].get_size())


## Índice del marcador visible bajo un punto en coordenadas xy del sector (el de centro más cercano), o -1.
func marker_at(point: Vector2) -> int:
	var best := -1
	var distance := INF
	for i in markers.size():
		var rect := rect_of(markers[i])
		if is_visible_marker(markers[i]) and rect.grow(PICK_MARGIN).has_point(point) and rect.get_center().distance_to(point) < distance:
			distance = rect.get_center().distance_to(point)
			best = i
	return best


func _is_click(event: InputEvent) -> bool:
	return event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT


func _on_island_input(event: InputEvent) -> void:
	if _is_click(event):
		var found := sector_at(event.position / ISLAND_SCALE)
		if found:
			select_sector(found)


func _on_sector_input(event: InputEvent) -> void:
	if _is_click(event):
		selected = marker_at(event.position / SECTOR_SCALE)
		_refresh()


func _refresh_map() -> void:
	if selected >= 0 and not is_visible_marker(markers[selected]):
		selected = -1
	_refresh()


func _refresh() -> void:
	%Sector.text = _sector_text()
	%IslandView.queue_redraw()
	%SectorView.queue_redraw()


func _texture(path: String) -> Texture2D:
	if not textures.has(path):
		textures[path] = ImageTexture.create_from_image(data.images[path])
	return textures[path]


## Los sprites del mapa llevan siempre la línea de paleta del suelo, sea cual sea el equipo.
func map_texture(sprite: int) -> Texture2D:
	var key := "mapa/%d" % sprite
	if not textures.has(key):
		textures[key] = ImageTexture.create_from_image(data.recolored(Data.sprite_path(sprite), int(data.json["object_sprites"].palette_line)))
	return textures[key]


func _draw_island() -> void:
	%IslandView.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE * ISLAND_SCALE)
	%IslandView.draw_texture(_texture(Data.island_path(island)), Vector2.ZERO)
	var cell := Vector2(int(sector.cell) % 4, int(sector.cell) / 4)
	%IslandView.draw_rect(Rect2(cell * 16 + CELL_ORIGIN, Vector2(16, 16)), Color.YELLOW, false, 1)


func _draw_sector() -> void:
	var view: Control = %SectorView
	view.draw_rect(Rect2(Vector2.ZERO, view.size), Color.BLACK)
	view.draw_texture_rect_region(_texture(Data.ground_path(island)),
		Rect2(GROUND_ORIGIN * SECTOR_SCALE, GROUND_SIZE * SECTOR_SCALE), Rect2(Vector2.ZERO, GROUND_SIZE))
	view.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE * SECTOR_SCALE)
	for part in fixed:
		view.draw_texture(map_texture(part.sprite), part.xy)
	for marker in markers:
		if is_visible_marker(marker) and sprite_of(marker) != null:
			view.draw_texture(map_texture(int(sprite_of(marker))), rect_of(marker).position)
	view.draw_set_transform(Vector2.ZERO)
	var font := get_theme_default_font()
	for i in markers.size():
		var marker := markers[i]
		if not is_visible_marker(marker):
			continue
		var rect := rect_of(marker)
		rect = Rect2(rect.position * SECTOR_SCALE, rect.size * SECTOR_SCALE)
		if sprite_of(marker) == null or %Tags.button_pressed:
			_draw_marker(view, font, marker, rect)
		if i == selected:
			view.draw_rect(rect.grow(2), Color.YELLOW, false, 2)
	for marker in markers:   # los nombres, encima de todo
		if marker.site:
			var label: Vector2 = marker.xy * SECTOR_SCALE + Vector2(30, 17)
			label.x = minf(label.x, view.size.x - 80)
			view.draw_string_outline(font, label, marker.tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 6, Color.BLACK)
			view.draw_string(font, label, marker.tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 15)


func _draw_marker(view: Control, font: Font, marker: Dictionary, rect: Rect2) -> void:
	if marker.site:
		var box := Rect2(rect.position, MARKER_SIZE * SECTOR_SCALE)
		view.draw_rect(box.grow(3), Color.BLACK)
		view.draw_rect(box, COLORS.site)
	else:
		var at := rect.get_center()
		view.draw_circle(at, 11, Color.BLACK)
		view.draw_circle(at, 8, COLORS[marker.type])
		view.draw_string(font, at + Vector2(-8, 5), marker.tag, HORIZONTAL_ALIGNMENT_CENTER, 16, 13)


func _sector_text() -> String:
	var terrain: Dictionary = data.json["islands/terrain"][int(sector.terrain)]
	var lines: Array[String] = [
		"%d. %s" % [island.id + 1, island.name],
		"época %d · bioma %s" % [island.epoch, island.biome],
		"jugadores: %s · hombres del rival: %s" % [Data.plain(island.players), Data.plain(island.opponent_men)],
		"casilla %d · tile %d · terreno %d" % [sector.cell, sector.tile, sector.terrain]]
	var warning: Dictionary = WARNINGS.get(island.name, {})
	if warning and warning.cell == int(sector.cell):
		lines.append("[color=yellow]AVISO: la ROM dice %s y una base de datos de fans dice %s. Se muestra la ROM.[/color]" % [warning.rom, warning.fans])
	lines.append_array(["", "SELECCIÓN"])
	if selected < 0:
		lines.append("(pulsa un objeto o edificio del sector)")
	else:
		var marker := markers[selected]
		lines.append("%s%s · xy (%d, %d)" % ["solar de " if marker.site else "", marker.type, marker.xy.x, marker.xy.y])
		if marker.type == "resource_object":
			lines.append("variante %s · desaparece al construir %s" % [marker.tag, marker.cleared_by])
		var sprite: Variant = sprite_of(marker)
		var map: Dictionary = data.json["object_sprites"]
		if sprite != null:
			lines.append("sprite %d · paleta %d, línea %d (fija)" % [sprite, map.palette_set, map.palette_line])
			if sprite == map.pit.sprite:
				lines.append("todavía sin mina: se ve así porque el sector tiene recursos pit")
		elif marker.site and %Built.button_pressed:
			lines.append("sin sprite: el juego no tiene este edificio a nivel %d" % %Level.value)
		elif not marker.site:
			lines.append("sin sprite: el juego no lo dibuja en el bioma %s" % island.biome)
		if marker.site:
			var combat: Dictionary = data.json["tables/combat"]
			lines.append("puestos de defensa: %d" % combat.building_defence_slots[marker.type])
			lines.append("vida por nivel: %s" % Data.plain(combat.building_hit_points_by_level[marker.type]))
	lines.append_array(["", "RECURSOS"])
	if sector.resources.is_empty():
		lines.append("(ninguno)")
	for resource in sector.resources:
		for element in data.json["tables/elements"]:
			if element.name == resource.element:
				lines.append("%s: %s (%s)" % [resource.element, Data.plain(resource.amount), element.kind])
	lines.append_array(["", "SOLARES DE EDIFICIOS"])
	for building in terrain.buildings:
		lines.append("%s · xy (%d, %d)" % [building, terrain.buildings[building][0], terrain.buildings[building][1]])
	lines.append_array(["", "OBJETOS (type: xy)"])
	var groups := {}
	for object in terrain.objects:
		var key: String = object.type + (" variante %d" % object.variant if object.has("variant") else "")
		groups.get_or_add(key, []).append("(%s)" % Data.plain(object.xy))
	groups.sort()
	for key in groups:
		lines.append("%s · %d: %s" % [key, groups[key].size(), " ".join(groups[key])])
	lines.append_array(["", "RASGOS FIJOS (id: sprite en xy)"])
	for id in terrain.fixed:
		var parts: Array = data.json["object_sprites"].fixed[int(id)]
		lines.append("%d: %s" % [id, " + ".join(parts.map(func(part): return "%d en (%s)" % [part.sprite, Data.plain(part.xy)])) if parts else "el juego no lo dibuja"])
	return "\n".join(lines)


func _fill_recipes() -> void:
	var recipes: Dictionary = data.json["tables/recipes"]
	var combat: Dictionary = data.json["tables/combat"]
	%Rule.text = recipes.rule
	var units := {}
	for unit in combat.army.units + combat.defence.units:
		units[unit.name] = unit
	var top: TreeItem = %Recipes.create_item()
	for design in recipes.designs:
		var item := _add_row(%Recipes, top, "%s · nivel %d · %s" % [design.kind, design.level, design.name])
		item.collapsed = true
		for ingredient in design.ingredients:
			_add_row(%Recipes, item, "%s de %s" % [Data.plain(ingredient.amount), " / ".join(ingredient.any_of)])
		if design.kind == "shield":
			_add_row(%Recipes, item, "shield_repair_points: %s" % Data.plain(combat.shield_repair_points.by_level[design.level - 1]))
		else:
			_add_row(%Recipes, item, _unit_text(units[design.name]))


## Vuelca combat.json tal cual: diccionarios como ramas, unidades y listas de números en una línea.
func _fill_tree(tree: Tree, parent: TreeItem, value: Dictionary) -> void:
	for key in value:
		if key == "units":
			for unit in value.units:
				_add_row(tree, parent, "%s · %s" % [unit.name, _unit_text(unit)])
			continue
		if value[key] is Dictionary:
			_fill_tree(tree, _add_row(tree, parent, key), value[key])
		else:
			_add_row(tree, parent, "%s: %s" % [key, Data.plain(value[key])])


func _add_row(tree: Tree, parent: TreeItem, text: String) -> TreeItem:
	var item := tree.create_item(parent)
	item.set_autowrap_mode(0, TextServer.AUTOWRAP_WORD_SMART)
	item.set_text(0, text)
	return item


func _unit_text(unit: Dictionary) -> String:
	return "hit_points %d, strength %d, men %d" % [unit.hit_points, unit.strength, unit.men]
