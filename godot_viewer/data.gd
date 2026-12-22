extends RefCounted
## Único lector de out/: solo abre ficheros en lectura y apunta en `errors` lo que no pueda cargar.

const JSON_FILES: Array[String] = ["islands/islands", "islands/terrain", "tables/elements", "tables/recipes",
	"tables/combat", "tables/help_texts", "tables/japan_offsets", "palettes/palettes", "gfx/gfx",
	"fonts/fonts", "screens/screens", "audio/audio", "object_sprites"]
const AUDIO := {"effects": ["wav"], "drums": ["wav"], "songs": ["wav", "vgm"], "fm_effects": ["wav", "vgm"],
	"drum_sequences": ["wav", "vgm"]}   # audio.json da la ruta sin extensión
const GAME_PALETTE := 2                 # juego de paletas de la partida (gfx.py)
const TEAM_COLORS: Array[int] = [11, 12, 13]   # lo único que cambia entre las 4 líneas (equipos) de esa paleta

var root: String
var errors: Array[String] = []
var json := {}      # "islands/islands" -> contenido
var images := {}    # "gfx/sprites/000.png" -> Image
var audio: Array[String] = []   # rutas de audio que existen; no se abren
var tilemaps := {}  # "0x6b0e6" -> filas de palabras de tilemap (PackedInt32Array)


# shortcut: out/ se busca junto al proyecto, no vale para un .exe exportado; pasar la ruta como argumento si se exporta.
func _init(folder := ProjectSettings.globalize_path("res://").path_join("../out").simplify_path()) -> void:
	root = folder
	for name in JSON_FILES:
		json[name] = JSON.parse_string(_text(name + ".json"))
		if json[name] == null:
			errors.append(name + ".json: no se puede leer")
	if errors:
		return
	for island in json["islands/islands"]:
		_image(island_path(island))
		_image(ground_path(island))
	for palette in json["palettes/palettes"].sets:
		_image("palettes/set%d.png" % palette.set)
	_image("gfx/all_tiles.png")
	for i in json["gfx/gfx"].tilesets.size():
		_image("gfx/tileset%d.png" % i)
	for sprite in json["gfx/gfx"].sprites:
		_image(sprite_path(sprite.id))
	for object in json["gfx/gfx"].objects:
		_image("gfx/objects/%s.png" % object)
	for font in json["fonts/fonts"]:
		_image("fonts/%s.png" % font)
	_image("fonts/name_entry_tiles.png")   # la única fuente que no está en fonts.json
	for kind in AUDIO:
		for entry in json["audio/audio"][kind]:
			for extension in AUDIO[kind]:
				var path := "audio/%s.%s" % [entry.file, extension]
				if _exists(path):
					audio.append(path)
	for screen in json["screens/screens"]:
		_image("screens/%s.png" % screen)
		for offset in json["screens/screens"][screen].tilemaps:
			tilemaps[offset] = _tilemap("screens/tilemap_%05x.csv" % offset.hex_to_int())


static func island_path(island: Dictionary) -> String:
	return "islands/%02d_%s.png" % [island.id + 1, island.name.to_lower()]


static func ground_path(island: Dictionary) -> String:
	return "islands/ground_%s.png" % island.biome


static func sprite_path(id: int) -> String:
	return "gfx/sprites/%03d.png" % id


## JSON entrega todos los números como float: 100.0 se muestra 100, y null como "no consta".
static func plain(value: Variant) -> String:
	if value == null:
		return "no consta"
	if value is Array:
		return ", ".join(value.map(plain))
	return str(int(value)) if value is float and value == floorf(value) else str(value)


## Copia de una imagen guardada con la línea 0 de la paleta de juego, con los colores de otra línea (equipo 0-3).
func recolored(path: String, line: int) -> Image:
	var image: Image = images[path].duplicate()
	var lines: Array = json["palettes/palettes"].sets[GAME_PALETTE].lines
	var swap := {}
	for i in TEAM_COLORS:
		swap[Color(lines[0][i].rgb)] = Color(lines[line][i].rgb)
	for y in image.get_height():
		for x in image.get_width():
			var color := image.get_pixel(x, y)
			if swap.has(color):
				image.set_pixel(x, y, swap[color])
	return image


func _exists(path: String) -> bool:
	if FileAccess.file_exists(root.path_join(path)):
		return true
	errors.append(path + ": no existe")
	return false


func _text(path: String) -> String:
	return FileAccess.get_file_as_string(root.path_join(path)) if _exists(path) else ""


func _image(path: String) -> void:
	if images.has(path) or not _exists(path):
		return
	var image := Image.load_from_file(root.path_join(path))
	if image == null or image.is_empty():
		errors.append(path + ": PNG ilegible")
		return
	image.convert(Image.FORMAT_RGBA8)
	images[path] = image


func _tilemap(path: String) -> Array[PackedInt32Array]:
	var rows: Array[PackedInt32Array] = []
	for line in _text(path).split("\n", false):
		var row := PackedInt32Array()
		for cell in line.strip_edges().split(","):
			if not cell.is_valid_hex_number():
				errors.append("%s: celda '%s' no válida" % [path, cell])
			row.append(cell.hex_to_int())
		rows.append(row)
	return rows
