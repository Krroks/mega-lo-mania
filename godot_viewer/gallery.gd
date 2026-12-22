extends VBoxContainer
## Inspector de objetos y galería de paletas, tilesets, sprites y fuentes, con selector de equipo.

const Data := preload("res://data.gd")
const TEAMS := ["azul", "rojo", "amarillo", "verde"]   # líneas 0-3 de la paleta de juego

var data: Data


func setup(value: Data) -> void:
	data = value
	for team in TEAMS:
		%Team.add_item(team)
	%Team.item_selected.connect(func(_index): _refresh())
	%Gallery.item_selected.connect(_refresh)
	%Gallery.create_item()
	var gfx: Dictionary = data.json["gfx/gfx"]
	_fill_objects(gfx)
	var group := _group("Sprites · %d" % gfx.sprites.size())
	for sprite in gfx.sprites:
		_add(group, "%03d" % sprite.id, Data.sprite_path(sprite.id),
			_lines(sprite) + "\ngfx.json no dice si el juego lo recolorea por equipo", true)
	group = _group("Tilesets · %d" % gfx.tilesets.size())
	for i in gfx.tilesets.size():
		_add(group, "tileset%d" % i, "gfx/tileset%d.png" % i, "\n".join(gfx.tilesets[i].map(
			func(block): return "%s · %d tiles · slot %d" % [block.offset, block.tiles, block.slot])))
	group = _group("Paletas · %d" % data.json["palettes/palettes"].sets.size())
	for palette in data.json["palettes/palettes"].sets:
		var text := "offset: %s\nused_by: %s" % [palette.offset, Data.plain(palette.used_by)]
		for i in palette.lines.size():
			text += "\nlínea %d: %s" % [i, " ".join(palette.lines[i].map(func(color): return color.rgb))]
		_add(group, "set%d" % palette.set, "palettes/set%d.png" % palette.set, text)
	group = _group("Fuentes · %d" % (data.json["fonts/fonts"].size() + 1))
	for font in data.json["fonts/fonts"]:
		_add(group, font, "fonts/%s.png" % font, _lines(data.json["fonts/fonts"][font]))
	_add(group, "name_entry_tiles", "fonts/name_entry_tiles.png", "no consta en fonts.json")


func _fill_objects(gfx: Dictionary) -> void:
	var group := _group("Objetos · %d imágenes, %d sin imagen" % [gfx.objects.size(), gfx.objects_missing.size()])
	var names := {}   # nombre con el id delante -> clave en gfx.json, para listar todo por orden de id
	for name in gfx.objects:
		names[name] = name
	for id in gfx.objects_missing:
		names["%03d" % int(id)] = id
	names.sort()
	for name in names:
		if gfx.objects_missing.has(names[name]):
			_add(group, name + " · SIN IMAGEN", "", "id: %s\nsin imagen: %s" % [names[name], gfx.objects_missing[names[name]]])
			continue
		var object: Dictionary = gfx.objects[name]
		var inferred: bool = object.get("inferred", false)
		var item := _add(group, name + (" · INFERRED" if inferred else ""), "gfx/objects/%s.png" % name,
			_lines(object), object.palette_line is String)   # "equipo"; un número es una línea fija
		if inferred:
			item.set_custom_color(0, Color.YELLOW)


func _group(title: String) -> TreeItem:
	var item: TreeItem = %Gallery.create_item()
	item.set_text(0, title)
	item.set_selectable(0, false)
	item.collapsed = true
	return item


func _add(group: TreeItem, title: String, path: String, text: String, team := false) -> TreeItem:
	var item: TreeItem = %Gallery.create_item(group)
	item.set_text(0, title)
	item.set_metadata(0, {"path": path, "text": text, "team": team})
	if path.is_empty():
		item.set_custom_color(0, Color.TOMATO)
	return item


func _lines(entry: Dictionary) -> String:
	return "\n".join(entry.keys().map(func(key): return "%s: %s" % [key, Data.plain(entry[key])]))


func _refresh() -> void:
	var item: TreeItem = %Gallery.get_selected()
	if item == null:
		return
	var entry: Dictionary = item.get_metadata(0)
	var team: int = %Team.selected if entry.team else 0
	%Preview.texture = null
	if entry.path:
		%Preview.texture = ImageTexture.create_from_image(data.recolored(entry.path, team) if team else data.images[entry.path])
	%Details.text = "%s%s\n%s" % [item.get_text(0), " · equipo " + TEAMS[team] if entry.team else " · sin color de equipo", entry.text]
