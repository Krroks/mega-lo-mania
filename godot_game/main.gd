extends "res://../godot_viewer/main.gd"
## Pantallas, panel y menús de la ROM a 320x224. Del visor hereda los datos, los marcadores del sector y las texturas.
## Cada fotograma se rehace `items`: lo que hay en pantalla, dónde, qué hace al pulsarlo y su texto de ayuda.
## Las coordenadas de los paneles son las de la ROM (ver ROM.md): el icono va centrado en (x + 10, y + 92).

enum Screen {TITLE, SELECT, SUNSET, OPTIONS, ALLOCATE, PLAY, RESULT, SOUND_TEST}
enum Page {MAIN, WORKS, STOCKS, DESIGN, FACTORY, SHIELDS, DEFENCES, ARMY, PLANS, PLAN, PAUSE}

const Sim := preload("res://sim.gd")
const Sound := preload("res://sound.gd")
const TITLE_MEGA := "screens/title_mega.png"
const ORIGIN := Vector2(96, 24)           # esquina del sector en pantalla, medida en la ROM
const MAP_AT := Vector2(8, 20)            # imagen de la isla en la esquina
const CELL_AT := Vector2(11, 23)
const SHOT_SECONDS := 0.4
const WALK_SPEED := 18.0
const MAX_FIGURES := 16
const TEAM_NAMES: Array[String] = ["scarlet", "caesar", "oberon", "madcap"]
const LINES: Array[int] = [1, 3, 2, 0]    # línea de la paleta de cada equipo
const YEARS: Array[int] = [-9500, -3000, -100, 900, 1400, 1850, 1915, 1945, 1980, 2001]
const RANKS: Array[Array] = [["PRESIDENT"], ["KING", "QUEEN"], ["CROWN PRINCE", "CROWN PRINCESS"], ["MESSIAH"], ["PRIME MINISTER"],
	["EMPEROR", "EMPRESS"], ["SOVEREIGN"], ["MASTER", "MISTRESS"], ["DICTATOR"], ["HIGH PRIEST", "HIGH PRIESTESS"], ["SULTAN", "SULTANA"],
	["POPE"], ["PROPHET"], ["POTENTATE"], ["MONARCH"], ["MAGNATE"], ["LORD", "LADY"], ["MOGUL"], ["BIG CHEESE"], ["GOVERNOR", "GOVERNESS"],
	["DUKE", "DUCHESS"], ["SUPREMO"], ["MAGNIFICO"], ["ALMIGHTY"], ["BIG KNOB"], ["ORACLE"], ["STALWART"], ["GRANDMASTER"]]
const BUILDINGS: Array[String] = ["tower", "mine", "laboratory", "factory"]
const SHORT_NAMES: Array[String] = ["tower", "mine", "lab", "factory"]
# Hueco de cada defensa respecto a la esquina del edificio, por nivel (0xBE9C); -, sin edificio a ese nivel.
const PORTS: Array[Array] = [
	[[[9,9],[36,9],[9,34],[36,34]], [[7,8],[34,8],[7,33],[34,33]], [[9,7],[36,7],[9,32],[36,32]], [[9,9],[36,9],[9,33],[36,33]],
		[[9,8],[36,8],[9,32],[36,32]], [[8,7],[35,7],[8,31],[35,31]], [[7,11],[34,11],[7,35],[34,35]], [[7,7],[34,7],[7,32],[34,32]],
		[[7,7],[34,7],[7,31],[34,31]], [[7,7],[34,7],[7,31],[34,31]]],
	[[], [], [], [[9,31],[36,31]], [[9,33],[36,33]], [[8,31],[35,31]], [[7,27],[34,27]], [[7,29],[34,29]], [[7,30],[34,30]], [[9,34],[36,34]]],
	[[], [], [], [], [], [[21,17]], [[20,18]], [[17,8]], [[19,12]], [[18,13]]],
	[[], [], [], [], [[9,17],[39,17],[24,34]], [[7,13],[38,13],[23,28]], [[7,18],[37,18],[22,33]], [[7,16],[37,16],[22,31]],
		[[7,15],[37,15],[22,30]], [[9,11],[39,11],[24,26]]]]
# Sprites del panel: id en gfx/sprites, leído de los descriptores de la ROM.
const SITES: Array[int] = [419, 421, 420, 422]
const ICONS: Array[int] = [76, 409, 410, 411]
const HEADERS: Array[int] = [156, 157, 158]
const PAD_KEYS := {JOY_BUTTON_X: KEY_A, JOY_BUTTON_LEFT_SHOULDER: KEY_ESCAPE, JOY_BUTTON_START: KEY_SPACE, JOY_BUTTON_Y: KEY_V, JOY_BUTTON_BACK: KEY_H}
const KINDS: Array[int] = [292, 280, 270]      # escudos 1 a 4, defensas y armas por nivel
const ELEMENT := 250
const MAN := 78                                # más el nivel del sector
const BARE_MAN := 77
const ALLIANCES: Array[int] = [171, 170, 177, 173, 176, 178, 180, 172, 174, 175, 182, 179, 181, 183]   # 0x633C, por bits de equipo
const NO_ALLIANCE := 169
const SHIELD_SIZE := Vector2(11, 14)
const TIMES := 301
const EQUALS := 302
const CLOCK := 185                             # 12 posiciones de la aguja
const FOREVER := 374
const DASH := 376
const SIGNS := {"-": 376, ".": 497, "=": 302, "/": 58}
const SHELF: Array[Vector2] = [Vector2(35, 25), Vector2(61, 25), Vector2(9, 53), Vector2(35, 53)]
# Objetos de gfx/objects.
const HAND := 0
const FACES: Array[int] = [1, 3, 2, 4]
const MAP_AREA := Rect2(96, 20, 224, 196)     # la ROM corta a los 176 (0x1423E) y deja sin respuesta la franja de abajo
const MAP_STOP := Vector2(208, 168)          # donde se para la cruceta si hay tropas (0x139F0)
const FLAG := 111
const FLAG_AT: Array[Vector2] = [Vector2(23, 12), Vector2(20, 12), Vector2(23, 8), Vector2(22, 12), Vector2(22, 13), Vector2(22, 12),
	Vector2(20, 8), Vector2(21, 12), Vector2(19, 13), Vector2(21, 12)]   # por época, 0x17FC4 menos los 8 puntos que sube el sprite
const CHIMNEY := Vector2(1, 9)     # la choza de Mega Drive la lleva y sube la bandera (0x1AE42); la de DOS, no
const PELLET := 68
const BLASTS: Array[int] = [67, 66, 65, 64]
# Primer objeto de cada arma: 4 fotogramas de frente, 4 de espaldas, 4 a la derecha y 4 a la izquierda.
const WALKERS := {10: 88, 0: 115, 1: 152, 2: 189, 3: 213, 4: 241, 5: 266}
const FLYERS := {6: [292, 4], 7: [305, 4], 9: [367, 2]}   # [primer objeto, fotogramas], hacia la izquierda; 369 y 370 son inferred
const GUARDS: Array[int] = [140, 168, 176, 230, 258, 282, 296, 309]   # de frente, espaldas, derecha e izquierda
const FIXED_GUARDS := {8: 322, 9: 371}
# Sonidos de cada arma al disparar (0x7DE0), por ataque de 0 a 9, 10 sin armas y 11 más el nivel de la defensa.
const FIRE: Array[Array] = [[0x62], [0x6B], [0x61, 0x62], [0x4D], [0x4C], [0x54, 0x55, 0x56, 0x57], [0x65], [0x65], [], [0x5E, 0x5F, 0x60], [0x61],
	[0x62], [0x61, 0x62], [0x4D], [0x61, 0x62], [0x6B], [0x58], [0x4E], [0x53], [0x66], [0x5E, 0x5F, 0x60]]
# Disparos por segundo de cada figura o defensa, con los índices de FIRE, medidos en la ROM. Salen de la recarga (0x1988C) y el azar
# (0x198B6) de cada arma. El aceite, defensa 3, no lanza nada. En los FLYERS es lo que dispara el grupo entero, tenga los que tenga.
const SHOTS: Array[float] = [0.156, 0.131, 0.118, 0.18, 0.103, 0.107, 0.57, 0.22, 0, 0.78, 0.081,
	0.034, 0.052, 0.036, 0, 0.039, 0.039, 0.063, 0.044, 0, 0.064]
const MAX_SHOTS := 14            # 0x198D2
const TESTS := {"sfx": 43, "music": 4, "speech": 34}     # prueba de sonido, 0x12990
const TEST_SONGS: Array[int] = [0, 0x77, 0x48, 0x8B]
const BLAST_SOUNDS: Array[int] = [0x4F, 0x50, 0x51]
const LOUD_HITS: Array[int] = [6, 7, 9, 18, 20]          # 0x7EA4: sus proyectiles explotan al llegar
const LOUD_DEATHS: Array[int] = [6, 7, 9, 18, 19, 20]    # 0x7D02: estallan en vez de gritar
const SCREAMS: Array[int] = [0x63, 0x64, 0x67, 0x68]
const FALLS: Array[int] = [0x5B, 0x5C, 0x5D]             # edificio destruido, 0x7C12
const HAMMERS: Array[int] = [0x52, 0x6C, 0x6D]           # capturando un sector, 0x7BEE
const ENGINES := {6: 0x5A, 7: 0x59}
# Voces de cada rival (0x8B02, 0x8C42, 0x8D08, 0x7A42).
const JOIN_ME: Array[int] = [0x08, 0x16, 0x4F, 0x0F]
const ACCEPT: Array[int] = [0x09, 0x17, 0x50, 0x10]
const REFUSE: Array[int] = [0x0A, 0x18, 0x51, 0x11]
# Boca de cada voz, un dibujo cada 6 fotogramas (0x7724): 0 la de la cara, 1 y 2 las de los sprites MOUTHS y MOUTHS + 1.
const LIPS := {0x08: "102020210", 0x09: "102000210", 0x0A: "2200012100", 0x16: "102020210022110220", 0x17: "212001210000220",
	0x18: "1020202100120", 0x4F: "12011010110", 0x50: "102020210", 0x51: "2120122100", 0x0F: "102120210022110",
	0x10: "212212102221100", 0x11: "221222210"}
const MOUTHS: Array[int] = [481, 485, 483, 487]
const MOUTHS_AT: Array[Vector2] = [Vector2(17, 36), Vector2(12, 38), Vector2(14, 40), Vector2(12, 34)]   # en la cara, 0xE2EC
const FACES_AT: Array[Vector2] = [Vector2(19, 28), Vector2(26, 30), Vector2(24, 27), Vector2(24, 30)]
const LAUGH: Array[int] = [0x0C, 0x1A, 0x52, 0x15]
const LOST_BUILDING: Array[int] = [0x3B, 0x31, 0x4C, 0x04]

var screen := Screen.TITLE
var panel := Page.MAIN
var items: Array[Dictionary] = []   # {parts [[textura, sitio]], rect, hint, add, less}
var sim: Sim
var here: Sim.Sector                # el sector a la vista
var campaign := {}                  # {team, epoch, done, men, stored} y copia de lo que había al empezar la época
var rivals: Array = []
var used := 0                       # hombres destinados a esta isla
var speed := 1
var save_path := "user://campaign.dat"
var help := true
var closing := false
var army := Sim.empty_army()        # el que se está formando
var carried := {}                   # {what: shield, defence o troops; level}
var plan := []                      # [clase, nivel] del plano a la vista
var result := {}
var message := ""
var message_left := 0.0
var face := -1                      # rival que propone o contesta
var pointer := Vector2(160, 112)
var goal := pointer                 # adonde resbala el cursor tras un salto de la cruceta
var pad := 0                        # el último mando usado
var pad_cross := Vector2.ZERO
var pad_wait := 0.0
var hovering := 0.0
var holding := 0.0
var held := 0                       # botón mantenido
var clock := 0.0
var time := 0.0
var crowd: Array[Dictionary] = []   # {team, weapon, at, goal, look}: solo se ven, no cuentan en el combate
var shots: Array[Dictionary] = []   # {from, to, t}; de 0 a 1 vuela y hasta 1,5 explota
var glyphs := {}
var sound: Sound
var engine_wait := 0.0             # hasta que vuelva a pasar un avión
var asked := false                 # un rival espera respuesta
var tyrants := sold_as_tyrants(Time.get_time_zone_from_system().bias)   # si no, Mega lo Mania
var auto_slow := true              # volver a 1x cuando atacan un sector propio
var testing := {"sfx": 0, "music": 0, "speech": 0}
var test_song := -1                # la elegida en la prueba de sonido
var object_paths := {}
var best_root: String               # lo que otro sistema tiene mejor que la Mega Drive, preparado por sistemas/juego.py
var best := {}                      # rutas de out/ sustituidas; vacío si no se ha preparado: entonces todo es de Mega Drive
var places := {}                    # sprite de borde del sector -> sitio de su sustituto
var names: Array[Array] = [[], [], []]


func _ready() -> void:
	if data.errors:
		%Title.text = "%s\n%s" % [data.root, data.errors[0]]
		%Title.show()
		set_process(false)
		return
	for name in data.json["gfx/gfx"].objects:
		object_paths.get_or_add(int(data.json["gfx/gfx"].objects[name].id), "gfx/objects/%s.png" % name)
	_load_best(data.root.path_join("../out_sistemas/juego").simplify_path())
	for font in ["large", "small", "digits_white", "digits_blue", "digits_orange", "digits_large_white"]:
		var entry: Dictionary = data.json["fonts/fonts"][font]
		glyphs[font] = {}
		for i in entry.chars.length():
			glyphs[font][entry.chars[i]] = int(entry.sprites[i])
	for design in data.json["tables/recipes"].designs:
		names[["shield", "defence", "offence"].find(design.kind)].append(design.name)
	textures.mega = _texture(TITLE_MEGA) if best.has(TITLE_MEGA) else ImageTexture.create_from_image(Image.load_from_file("res://title_mega.png"))   # out/ solo trae el de Tyrants
	%View.draw.connect(_draw_screen)
	%View.gui_input.connect(_on_input)
	Input.joy_connection_changed.connect(func(_device, _connected): held = 0)   # al desenchufarlo no llega el botón soltado
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	sound = Sound.new(data, best_root)
	add_child(sound)
	new_campaign(3)
	rebuild()


## Sus imágenes llevan la ruta de la que sustituyen; las que cambian con el equipo, además, "_line" y la línea de paleta.
func _load_best(folder: String) -> void:
	best_root = folder
	var index: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("indice.json"))) if FileAccess.file_exists(folder.path_join("indice.json")) else null
	if index == null:
		return
	for path in index.images:
		data.images[path] = Image.load_from_file(folder.path_join(path))
		best[path] = true
	places = index.places


func select_sector(value: Dictionary) -> void:
	super(value)
	for part in fixed:
		if places.has(str(part.sprite)):
			part.xy = _vector(places[str(part.sprite)])


func map_texture(sprite: int) -> Texture2D:
	var path := Data.sprite_path(sprite)
	return _texture(path) if best.has(path) else super(sprite)


func _process(delta: float) -> void:
	delta = minf(delta, 0.1)
	time += delta
	hovering += delta
	message_left -= delta
	_move_pad(delta)
	sound.music(_song(), test_song >= 0)
	if held:
		holding += delta
		if holding > 0.4:   # como en la ROM, mantener el botón sigue sumando o restando
			holding -= 0.05
			click(pointer, held == MOUSE_BUTTON_RIGHT, true)
	if screen == Screen.PLAY and panel != Page.PAUSE:
		clock += delta * 60 * speed
		step(int(clock))
		clock -= int(clock)
	rebuild()


## Avanza la partida tantos fotogramas de la ROM. Lo llama _process y, sin esperar, la autocomprobación.
func step(frames: int) -> void:
	sim.advance(frames)
	for event in sim.events:
		_announce(event)
	sim.events.clear()
	if _is_asked() and not asked:
		sound.speak(JOIN_ME[sim.proposal.from], 2)
	asked = _is_asked()
	if carried.get("what") == "troops" and not here.size(sim.player):   # han muerto todos con la orden a medias
		carried = {}
	if here.owner != sim.player and panel not in [Page.MAIN, Page.PAUSE]:   # el sector se ha perdido con un panel abierto
		_go(Page.MAIN)
	_animate(frames / 60.0)
	if sim.state != Sim.State.PLAYING:
		finish("CONGRATULATIONS" if sim.state == Sim.State.WON else "LOSER")


## La canción de cada pantalla; el resultado de una isla sigue con la que sonara.
func _song() -> int:
	match screen:
		Screen.TITLE, Screen.SELECT: return Sound.TITLE
		Screen.PLAY: return Sound.ISLAND
		Screen.RESULT:
			if result.text == "QUITTER":
				return 0
			return Sound.TITLE if result.title and island.id == Sim.MEGALOMANIA else sound.wanted
	return test_song if test_song >= 0 else Sound.SUNSET


func _is_asked() -> bool:
	return sim.proposal and sim.proposal.from != sim.player and sim.proposal.pending == 1 << sim.player


# ---------------------------------------------------------------- campaña

func new_campaign(team: int) -> void:
	campaign = {"team": team, "epoch": 0, "done": [], "men": 100, "stored": [0, 0, 0, 0], "epoch_men": 100, "epoch_stored": [0, 0, 0, 0]}
	_offer(0)


## Presenta una isla en la pantalla del atardecer.
func _offer(index: int) -> void:
	island = data.json["islands/islands"][index]
	var others := range(4).filter(func(t): return t != campaign.team)
	others.shuffle()
	rivals = others.slice(0, int(island.players) - 1 if island.players != null else 3)
	used = 0


func _islands_left() -> Array:
	return range(campaign.epoch * 3, mini(campaign.epoch * 3 + 3, 28)).filter(func(i): return i not in campaign.done)


func _next_island() -> void:
	var left := _islands_left()
	_offer(left[(left.find(int(island.id)) + 1) % left.size()])


## En la última isla de la novena época y en Megalomania van todos los hombres (0x12492).
func _all_go() -> bool:
	return island.id == Sim.MEGALOMANIA or (campaign.epoch == 8 and campaign.done.size() == 2)


func allocate(change: int) -> void:
	var reserve: int = 0 if _all_go() else 2 - campaign.done.size()   # uno por cada isla que falte (0x12426)
	change = clampi(change, -used, maxi(0, campaign.men - reserve))
	used += change
	campaign.men -= change


func play_island() -> void:
	screen = Screen.ALLOCATE
	if _all_go():
		allocate(campaign.men)


func start(cell: int, seed_value := randi()) -> void:
	sim = Sim.new(data, island, campaign.team, seed_value)
	sim.stored.assign(campaign.stored)
	sim.settle(sim.at(cell), campaign.team, used)
	sim.rivals_settle(rivals)
	sim.events.clear()
	screen = Screen.PLAY
	panel = Page.MAIN
	message_left = 0
	face = -1
	asked = false
	clock = 0
	view(sim.at(cell))


func finish(text: String) -> void:
	_put_back()
	message_left = 0
	sound.paused = false
	match text:
		"CONGRATULATIONS": sound.speak(0x3A, 1)
		"LOSER": sound.speak(0x48, 1)
		"QUITTER":
			var alive := rivals.filter(func(team): return sim.is_alive(team))
			if alive:
				sound.speak(LAUGH[alive.pick_random()], 8)
	screen = Screen.RESULT
	result = {"text": text, "title": ""}
	if text == "CONGRATULATIONS":
		var rank: Array = RANKS.pick_random()
		result.title = "%s OF %s" % [rank[-1] if campaign.team == 0 else rank[0], island.name.to_upper()]
		campaign.stored = sim.stored.duplicate()
		campaign.done.append(int(island.id))
	else:   # se repite la isla con los mismos hombres (0x15BA2, 0x15C08)
		campaign.men += used
	used = 0


## Después de una isla: otra de la época, la época siguiente o el final (0x16976).
func proceed() -> void:
	screen = Screen.SUNSET
	if result.text == "CONGRATULATIONS" and int(island.id) == Sim.MEGALOMANIA:
		screen = Screen.TITLE
		new_campaign(campaign.team)
		return
	if _islands_left().is_empty():
		var last: bool = campaign.epoch == 8
		if last and campaign.stored[campaign.team] < 10:   # a Megalomania va la décima parte
			campaign.done = []
			campaign.men = campaign.epoch_men
			campaign.stored = campaign.epoch_stored.duplicate()
			screen = Screen.RESULT
			result = {"text": "NO ARMY", "title": ""}
			_offer(24)
		else:
			campaign.epoch += 1
			campaign.done = []
			campaign.men = campaign.stored[campaign.team] / 10 if last else campaign.men + 100
			campaign.epoch_men = campaign.men
			campaign.epoch_stored = campaign.stored.duplicate()
	_offer(int(island.id) if int(island.id) in _islands_left() else _islands_left()[0])


## La ROM da una clave; aquí se guarda en un archivo.
func save_campaign() -> void:
	var file := FileAccess.open(save_path, FileAccess.WRITE)
	if file:
		file.store_var(campaign)
	_say("game saved" if file else "cannot save")


func load_campaign() -> void:
	var saved: Variant = FileAccess.open(save_path, FileAccess.READ).get_var() if FileAccess.file_exists(save_path) else null
	if saved is Dictionary and saved.has_all(campaign.keys()):
		campaign = saved
		_offer(_islands_left()[0])
	else:
		sound.speak(0x11, 0)   # como con una clave mala (0x145EE)
	_say("game loaded" if saved else "no saved game")


# ---------------------------------------------------------------- órdenes

func view(sector: Sim.Sector) -> void:
	_go(Page.MAIN)
	here = sector
	crowd.clear()
	shots.clear()
	engine_wait = 0
	select_sector(here.info)


func _go(to: Page) -> void:
	_put_back()
	carried = {}
	closing = false
	if to == Page.PAUSE:
		sound.speak(0x30, 0)
	sound.paused = to == Page.PAUSE
	panel = to


## Lo que quedara a medio formar vuelve a la torre.
func _put_back() -> void:
	if here and Sim.total(army):
		sim.disarm(here, army)


func _open_plan(kind: int, level: int) -> void:
	_go(Page.PLAN)
	plan = [kind, level]


func _add_unit(weapon: int) -> void:
	carried = {}
	sim.arm(here, army, weapon)


func _drop_unit(weapon: int) -> void:
	if army[weapon]:
		var one := Sim.empty_army()
		one[weapon] = 1
		army[weapon] -= 1
		sim.disarm(here, one)


## Manda el ejército que se está formando a un sector, sin parar en este.
func deploy(to: Sim.Sector) -> void:
	var walks := range(11).any(func(w): return army[w] and (w < Sim.FIRST_FLYER or w == Sim.UNARMED))
	if to.destroyed or (army[Sim.NUKE] and to == here) or (walks and not sim.reachable(here, sim.player).has(to)):
		_say("cannot go there")
		return
	army = sim.join(to, sim.player, army, here)
	_go(Page.MAIN)


func _use_cell(to: Sim.Sector) -> void:
	if Sim.total(army):
		deploy(to)
	elif to == here:
		_go(Page.MAIN) if carried else _pick_up()
	elif carried.get("what") == "troops":
		if sim.march(here, to, sim.player):
			_go(Page.MAIN)
		else:
			_say("cannot go there")
	else:
		view(to)


## Con la mano vacía; si no, recoger soltaría lo que se lleva, hasta una bomba.
func _can_pick() -> bool:
	return here.size(sim.player) > 0 and _hand_empty()


func _hand_empty() -> bool:
	return not carried and not Sim.total(army) and panel != Page.PAUSE


func _pick_up() -> void:
	if _can_pick():
		_go(Page.MAIN)
		carried = {"what": "troops"}


func _use_port(building: int, slot: int) -> void:
	if carried.get("what") == "defence":
		sim.place_defence(here, building, slot, carried.level)
		sound.fx(0x69)
		if sim.available(here, Sim.DEFENCE, carried.level) == 0 or here.free == 0:
			carried = {}
	else:
		sim.remove_defence(here, building, slot)
		sound.fx(0x6A)


func _use_shield(building: int) -> void:
	sim.repair(here, building, carried.level)
	if sim.available(here, Sim.SHIELD, carried.level) == 0:
		carried = {}


func _recall() -> void:
	sim.recall(here)
	_go(Page.MAIN)


func _close() -> void:
	if closing:
		sim.close(here)
		_go(Page.MAIN)
	else:
		closing = true


func _ask(team: int) -> void:
	if sim.propose(sim.player, team):
		face = team
		_say("alliance requested")
	else:
		_say("no alliance possible")


func _announce(event: Dictionary) -> void:
	var mine: bool = event.get("team") == sim.player
	match event.what:
		"killed":
			if event.sector == here:
				_kill(event.team, event.weapon)
				_death(event.weapon)
		"disarmed" when event.sector == here: _death(11 + event.level)
		"arrived" when event.sector == here: sound.fx(0x69)
		"left" when event.sector == here: sound.fx(0x6A)
		"attack":
			_say("we are being attacked")
			if auto_slow and event.first:   # 0xD5BC
				speed = 1
		"nuke":
			_say("nuke launched")
			if event.sector == here:
				sound.fx(0x66)
		"annihilated":
			_say("sector annihilated")
			sound.fx(0x76 if event.sector == here else 0x74)
			if mine:
				sound.speak(0x46, 4)
			elif event.by == sim.player and event.team != Sim.NONE:
				sound.speak(0x40, 4)
		"allied", "refused":
			if event.what == "refused" or sim.allied(sim.player, event.team):
				face = event.team if event.team != sim.player else event.other
				_say("alliance formed" if event.what == "allied" else "alliance refused")
				if event.what == "refused" or event.team == sim.player:   # solo contesta aquel a quien se le pide
					sound.speak((ACCEPT if event.what == "allied" else REFUSE)[face], 2)
		"eliminated": _say(TEAM_NAMES[event.team] + " eliminated")
		"designed" when mine:
			_say("design completed")
			if event.exact:   # hecho con los mejores materiales
				sound.speak(0x4D if event.sector.has(Sim.LAB) else 0x1D, 5)
			else:
				sound.speak(0x4B if event.sector.has(Sim.LAB) else 0x1E, 6)
		"advanced" when mine:
			_say("tech level advanced")
			sound.speak(0x58, 4)
		"made" when mine:
			_say("production run finished")
			sound.speak(0x06, 7)
		"stopped" when mine:
			_say("production stopped")
			sound.speak(0x06, 7)
		"exhausted" when mine:
			_say("element exhausted")
			sound.speak(0x33, 5)
		"critical" when mine:
			_say("tower critical")
			sound.speak(0x47, 3)
		"built" when mine: _say(SHORT_NAMES[event.building] + " completed")
		"destroyed":
			if mine:
				_say(SHORT_NAMES[event.building] + " destroyed")
			if event.by == Sim.NONE:   # por una bomba o al clausurar: no hay voz propia
				return
			if event.sector == here:
				sound.fx(FALLS.pick_random())
			if mine:
				sound.speak(LOST_BUILDING[event.building], 3 if event.building == Sim.TOWER else 7)
			elif event.building == Sim.TOWER and event.by == sim.player:
				sound.speak(0x39, 4)
		"closed" when mine: _say("sector shut down")


func _death(weapon: int) -> void:
	sound.fx((BLAST_SOUNDS if weapon in LOUD_DEATHS else SCREAMS).pick_random())


## Letrero que acompaña a las voces, para jugar también sin sonido.
func _say(text: String) -> void:
	message = text
	message_left = 3.0


# ---------------------------------------------------------------- entrada

func _on_input(event: InputEvent) -> void:
	if event is InputEventMouse:
		if event.position != pointer:
			hovering = 0
		pointer = event.position
		goal = pointer
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		_hold(event.button_index, event.pressed)


func _hold(button: MouseButton, pressed: bool) -> void:
	held = button if pressed else 0
	holding = 0
	if pressed:
		pointer = goal
		click(pointer, button == MOUSE_BUTTON_RIGHT)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		_command(event.keycode)
	elif event is InputEventJoypadMotion and absf(event.axis_value) > 0.5:
		pad = event.device
	elif event is InputEventJoypadButton and (get_window().has_focus() or not event.pressed):
		pad = event.device
		if event.button_index == JOY_BUTTON_A or (event.button_index == JOY_BUTTON_START and (screen != Screen.PLAY or not event.pressed)):   # soltar cuenta siempre
			_hold(MOUSE_BUTTON_LEFT, event.pressed)
		elif event.button_index == JOY_BUTTON_B:
			_hold(MOUSE_BUTTON_RIGHT, event.pressed)
		elif event.pressed:
			_command(PAD_KEYS.get(event.button_index, KEY_NONE))


## El stick mueve el cursor libremente; la cruceta salta de icono en icono, como en la ROM.
func _move_pad(delta: float) -> void:
	var stick := Vector2(Input.get_joy_axis(pad, JOY_AXIS_LEFT_X), Input.get_joy_axis(pad, JOY_AXIS_LEFT_Y))
	var cross := Vector2(
		int(Input.is_joy_button_pressed(pad, JOY_BUTTON_DPAD_RIGHT)) - int(Input.is_joy_button_pressed(pad, JOY_BUTTON_DPAD_LEFT)),
		int(Input.is_joy_button_pressed(pad, JOY_BUTTON_DPAD_DOWN)) - int(Input.is_joy_button_pressed(pad, JOY_BUTTON_DPAD_UP)))
	if not get_window().has_focus():   # Godot sigue leyendo el mando con la ventana detrás de otra
		stick = Vector2.ZERO
		cross = Vector2.ZERO
	var push := clampf((stick.length() - 0.2) / 0.75, 0, 1)
	if push:
		goal = (pointer + stick.normalized() * push * push * 180 * delta).clamp(Vector2.ZERO, Vector2(319, 223))
		pointer = goal
		hovering = 0
	pad_wait -= delta
	var pressed := (cross.x and cross.x != pad_cross.x) or (cross.y and cross.y != pad_cross.y)
	pad_cross = cross
	if cross and (pressed or pad_wait <= 0):
		pad_wait = 0.35 if pressed else 0.2
		var item := item_at(goal)
		if cross.x and item.has("turn"):
			item.turn.call(int(cross.x))
			rebuild()
		else:
			goal = next_stop(goal, cross)
		hovering = 0
	pointer = goal if pointer.distance_to(goal) < 0.5 else pointer.lerp(goal, 1 - exp(-15.5 * delta))   # la frenada medida en la ROM


## Adónde salta la cruceta (0x13D46): el sitio pulsable más cercano a menos de 32° de esa dirección; si no hay, un punto libre, y si no, lo que esté a menos de 59°.
## Lo que está a 4 píxeles o menos no cuenta: gastaría una pulsación en un salto que no se ve.
func next_stop(from: Vector2, direction: Vector2) -> Vector2:
	var stops: Array[Vector2] = []
	for item in items:
		if (item.add.is_valid() or item.hint) and not item.get("number"):
			stops.append(MAP_STOP if item.rect == MAP_AREA else item.rect.get_center().floor())
	var places := stops.duplicate()   # la ROM no los prefiere a los puntos libres; aquí para moverse libre está el stick
	if screen == Screen.PLAY and panel != Page.PAUSE:   # en la partida valen además los ocho puntos a 40 píxeles
		for x in [-40, 0, 40]:
			for y in [-40, 0, 40]:
				if (x or y) and Rect2(0, 0, 310, 218).has_point(from + Vector2(x, y)):
					stops.append(from + Vector2(x, y))
	for pass_ in [[places, 32], [stops, 32], [stops, 59]]:
		var best := from
		for stop in pass_[0]:
			if from.distance_to(stop) > 4 and absf(direction.angle_to(stop - from)) < deg_to_rad(pass_[1]) and (best == from or from.distance_to(stop) < from.distance_to(best)):
				best = stop
		if best != from:
			return best
	return from


## El botón A de Mega Drive lleva el cursor del mapa al menú, de ahí al sector actual del minimapa, al corredor y otra vez al mapa (0x136E4).
func _next_zone() -> void:
	if Rect2(78, 20, 15, 17).has_point(goal):
		goal = Vector2(208, 108)
	elif MAP_AREA.has_point(goal):
		goal = Vector2(79, 117) if panel == Page.MAIN and item_at(Vector2(79, 117)) else Vector2(44, 99)
	elif goal.y > 91:
		goal = _cell_at(here.cell) + Vector2(7, 7)
	else:
		goal = Vector2(85, 28)
	hovering = 0


func _command(key: Key) -> void:
	match key:
		KEY_SPACE, KEY_ENTER when screen == Screen.PLAY: _go(Page.MAIN if panel == Page.PAUSE else Page.PAUSE)
		KEY_ESCAPE when screen == Screen.PLAY: _go(Page.MAIN)
		KEY_A when screen == Screen.PLAY and panel != Page.PAUSE: _next_zone()
		KEY_V: speed = 3 - speed
		KEY_H: help = not help
	rebuild()


## Pulsa lo que haya en ese punto: el botón izquierdo hace o suma (B) y el derecho resta (C).
func click(at: Vector2, right := false, repeated := false) -> void:
	hovering = 0
	var item := item_at(at)
	var action: Callable = item.get("less" if right else "add", Callable())
	if action.is_valid() and (not repeated or item.less.is_valid()):
		action.call()
		rebuild()


func item_at(at: Vector2) -> Dictionary:
	for i in range(items.size() - 1, -1, -1):
		if (items[i].add.is_valid() or items[i].hint) and items[i].rect.has_point(at):
			return items[i]
	return {}


# ---------------------------------------------------------------- piezas

func _icon(sprite: int) -> Texture2D:
	return _texture(Data.sprite_path(sprite))


func object_texture(id: int, line: int) -> Texture2D:
	for path in [object_paths[id].trim_suffix(".png") + "_line%d.png" % line, object_paths[id]]:
		if best.has(path):
			return _texture(path)
	var key := "%d/%d" % [id, line]
	if not textures.has(key):
		textures[key] = ImageTexture.create_from_image(data.recolored(object_paths[id], line))
	return textures[key]


func _mouth_texture(sprite: int, line: int) -> Texture2D:
	var key := "mouth%d" % sprite
	if best.has(Data.sprite_path(sprite)):
		textures[key] = _texture(Data.sprite_path(sprite))
	if not textures.has(key):
		textures[key] = ImageTexture.create_from_image(data.recolored(Data.sprite_path(sprite), line))
	return textures[key]


## Boca que toca en este momento de la voz (0x7632).
func _mouth() -> int:
	var frames: String = LIPS[sound.talking]
	var now := int(sound.sampled.get_playback_position() * 10)
	return int(frames[now]) if now < frames.length() else 0


func _add(parts: Array, rect: Rect2, hint := "", add := Callable(), less := Callable()) -> void:
	items.append({"parts": parts, "rect": rect, "hint": hint, "add": add, "less": less})


func _show(texture: Texture2D, center: Vector2, hint := "", add := Callable(), less := Callable()) -> void:
	var corner := (center - texture.get_size() / 2).round()
	_add([[texture, corner]], Rect2(corner, texture.get_size()), hint, add, less)


## Un sprite en coordenadas de panel; los de 8 píxeles de alto van uno más arriba.
func _put(sprite: int, x: float, y: float, hint := "", add := Callable(), less := Callable()) -> void:
	_show(_icon(sprite), Vector2(x + 10, y + (92 if _icon(sprite).get_height() >= 16 else 91)), hint, add, less)


func _number(value: int, x: float, y: float, font := "digits_white", hint := "", add := Callable(), less := Callable()) -> void:
	_write(str(value), x + 9.5, y + 88, font, hint, add, less)


## Una línea centrada en x.
func _write(text: String, x: float, top: float, font := "small", hint := "", add := Callable(), less := Callable()) -> void:
	var width := text.length() * 6
	var corner := Vector2(x - width / 2.0, top).floor()
	var size := Vector2(width, 16 if "large" in font else 8)
	_add(_line(text, corner, font, 6), Rect2(corner, size).grow(1), hint, add, less)
	items[-1].number = text.is_valid_int()   # la cruceta se para en el icono, no en su cifra


func _line(text: String, corner: Vector2, font: String, advance: int) -> Array:
	var parts := []
	for i in text.length():
		var letter := text[i].to_upper()
		var sprite: int = glyphs[font].get(letter, SIGNS.get(letter, -1))
		if sprite >= 0:
			parts.append([_icon(sprite), corner + Vector2(i * advance, 0)])
	return parts


## Nombre con la inicial grande y el resto pequeño, alineado por abajo.
func _name(text: String, corner: Vector2, centered := false) -> void:
	if centered:
		corner.x -= text.length() * 3
	_add(_line(text[0], corner, "large", 6) + _line(text.substr(1), corner + Vector2(6, 7), "small", 6), Rect2())


func _weapon(kind: int, level: int) -> int:
	return KINDS[kind] + (level - sim.epoch if kind == Sim.SHIELD else level)


func _weapon_name(kind: int, level: int) -> String:
	return "this shield" if kind == Sim.SHIELD else names[kind][level]


func _men(task: Sim.Task, x: float, y: float, hint: String) -> void:
	_number(task.men, x, y, "digits_white", hint, _employ.bind(task, 1), _employ.bind(task, -1))


func _employ(task: Sim.Task, change: int) -> void:
	sim.employ(here, task, task.men + change)


## icono × hombres = reloj, con lo que falta debajo
func _row(icon: int, task: Sim.Task, need: int, y: float, hint: String) -> void:
	_put(icon, 9, y)
	_put(TIMES, 22, y)
	_put(MAN + here.level, 35, y, hint, _employ.bind(task, 1), _employ.bind(task, -1))
	_men(task, 35, y + 14, hint)
	_put(EQUALS, 47, y)
	_time(task, need, y)


func _time(task: Sim.Task, need: int, y: float) -> void:
	_put(CLOCK + clampi(task.done * 12 / maxi(need, 1), 0, 11), 61, y)
	var left := sim.remaining(task, need)
	if left < 0:
		_put(FOREVER, 61, y + 14)
	else:
		_number(mini(ceili(left / 10.0), 999), 61, y + 14)   # shortcut: segundos a velocidad 1×; la unidad de la ROM no está comprobada


# ---------------------------------------------------------------- pantallas

## En América salió como Tyrants y en el resto como Mega lo Mania. `bias` son los minutos sobre UTC; de -120 hacia el oeste es América.
static func sold_as_tyrants(bias: int) -> bool:
	return bias <= -120


func rebuild() -> void:
	items.clear()
	match screen:
		Screen.TITLE:
			_add([[_texture("screens/title.png" if tyrants else "mega"), Vector2(1, 0)],
				[_texture("gfx/objects/459_tileset8.png"), Vector2(136, 28)],
				[_texture("gfx/objects/440_tileset8.png"), Vector2(96, 87 if tyrants else 93)]],
				Rect2(0, 0, 320, 224), "", func(): screen = Screen.SELECT)
		Screen.SELECT: _build_select()
		Screen.SUNSET: _build_sunset()
		Screen.OPTIONS: _build_options()
		Screen.SOUND_TEST: _build_sound_test()
		Screen.ALLOCATE: _build_allocate()
		Screen.PLAY: _build_play()
		Screen.RESULT: _build_result()
	%View.queue_redraw()


func _build_select() -> void:
	var rows := [0, 2, 1, 3]
	for i in 4:
		var team: int = rows[i]
		_add([], Rect2(0, 32 + 48 * i, 320, 48), "", func(): new_campaign(team); screen = Screen.SUNSET)
		_show(object_texture(FACES[team], LINES[team]), Vector2(26 if i % 2 == 0 else 298, 60 + 46 * i), "", items[-1].add)


func _build_sky() -> void:
	_show(object_texture(FACES[campaign.team], LINES[campaign.team]), Vector2(100, 60))
	for i in rivals.size():
		_show(object_texture(FACES[rivals[i]], LINES[rivals[i]]), Vector2([[258], [222, 285], [213, 258, 298]][rivals.size() - 1][i], 60))
	if screen not in [Screen.OPTIONS, Screen.SOUND_TEST]:
		_name(island.name, Vector2(48, 100), true)
		if island.id != Sim.MEGALOMANIA:
			_write("of the", 48, 117)
			_write(["1ST", "2ND", "3RD"][campaign.epoch] + " EPOCH" if campaign.epoch < 3 else "%dTH EPOCH" % (campaign.epoch + 1), 48, 125, "large")


func _build_sunset() -> void:
	_build_sky()
	_add([[_texture(Data.island_path(island)), MAP_AT + Vector2(0, 8)]], Rect2(MAP_AT + Vector2(0, 8), Vector2(76, 76)),
		"view next island" if _islands_left().size() > 1 else "", _next_island)
	_write("OPTIONS", 48, 151, "large", "", func(): screen = Screen.OPTIONS)
	_write("PLAY ISLAND", 48, 178, "large", "", play_island)
	_show(_icon(BARE_MAN), Vector2(48, 205))
	_write(str(campaign.men), 48, 215, "digits_white")


func _build_options() -> void:
	_build_sky()
	_add([[_texture(Data.island_path(island)), MAP_AT + Vector2(0, 8)]], Rect2())
	_write("CONTINUE", 48, 101, "large", "", func(): screen = Screen.SUNSET)
	_write("auto slow " + ("on" if auto_slow else "off"), 48, 119, "small", "", func(): auto_slow = not auto_slow)
	for i in 3:
		var option: String = ["speech", "music", "sfx"][i]
		_write(option + (" on" if sound.options[option] else " off"), 48, 129 + 10 * i, "small", "", sound.toggle.bind(option))
	_write("help " + ("on" if help else "off"), 48, 159, "small", "", func(): help = not help)
	_write("sound test", 48, 169, "small", "", func(): screen = Screen.SOUND_TEST)
	_write("LOAD", 32, 179, "large", "", load_campaign)
	_write("SAVE", 64, 179, "large", "", save_campaign)
	_write("new game", 48, 199, "small", "", func(): screen = Screen.SELECT)


## Cada fila suena al pulsarla. El número se cambia con la cruceta a los lados, como en la ROM, o pulsándolo con el ratón.
func _build_sound_test() -> void:
	_build_sky()
	_add([[_texture(Data.island_path(island)), MAP_AT + Vector2(0, 8)]], Rect2())
	for i in 3:
		var kind: String = TESTS.keys()[i]
		var top := 120 + 10 * i
		var number := str(testing[kind] + int(kind != "music"))
		_add(_line(kind, Vector2(14, top), "small", 6) + _line(number, Vector2(78 - 6 * number.length(), top), "digits_orange", 6),
			Rect2(13, top - 1, 65, 10), "play this sound", _play_test.bind(kind))
		items[-1].turn = _turn_test.bind(kind)
		_add([], Rect2(62, top - 1, 16, 10), "choose another sound", _turn_test.bind(1, kind), _turn_test.bind(-1, kind))
		items[-1].number = true
		items[-1].turn = _turn_test.bind(kind)
	_write("quit", 48, 160, "small", "", func():
		test_song = -1
		screen = Screen.OPTIONS)


func _turn_test(by: int, kind: String) -> void:
	testing[kind] = clampi(testing[kind] + by, 0, TESTS[kind] - 1)


func _play_test(kind: String) -> void:
	match kind:
		"music": test_song = TEST_SONGS[testing.music]
		"sfx": sound.test("sfx", 0x4C + testing.sfx)
		"speech": sound.test("speech", sound.voices()[testing.speech])


func _build_allocate() -> void:
	_build_sky()
	_add([[_texture(Data.island_path(island)), MAP_AT + Vector2(0, 8)]], Rect2())
	if used:
		for value in island.sectors:
			_add([], Rect2(_cell_at(int(value.cell)) + Vector2(0, 8), Vector2(16, 16)), "place starting tower\nin this sector" + _warning(value),
				start.bind(int(value.cell)))
	var hint := "" if _all_go() else "alter number of men\nto play this island"
	var add := Callable() if _all_go() else allocate.bind(1)
	var less := Callable() if _all_go() else allocate.bind(-1)
	_show(_icon(75), Vector2(48, 146), hint, add, less)
	_show(_icon(76), Vector2(48, 160), hint, add, less)
	_write(str(used), 48, 170, "digits_white", hint, add, less)
	_show(_icon(75), Vector2(48, 192), hint, add, less)
	_show(_icon(BARE_MAN), Vector2(48, 205), hint, add, less)
	_write(str(campaign.men), 48, 215, "digits_white", hint, add, less)


func _build_result() -> void:
	if result.text == "NO ARMY":
		for i in 3:
			_write(["YOU HAVE FALLEN AT THE FINAL HURDLE", "NO MEN STORED IN SUSPENDED ANIMATION", "YOU HAVE NO ARMY TO FIGHT FOR YOU"][i], 160, 88 + 16 * i)
	elif result.title:
		_show(object_texture(FACES[campaign.team], LINES[campaign.team]), Vector2(43, 127))
		_write(result.text, 156, 101, "large")
		_write("o", 156, 121)
		_write(result.title, 156, 133, "large")
		_add([[_texture(Data.island_path(island)), Vector2(236, 88)]], Rect2())
	else:
		_show(object_texture(FACES[campaign.team], LINES[campaign.team]), Vector2(161, 114))
		_write(result.text, 161, 147, "large")
	_add([], Rect2(0, 0, 320, 224), "", proceed)


func _cell_at(cell: int) -> Vector2:
	return CELL_AT + Vector2(cell % 4, cell / 4) * 16


## Las tres casillas en que la ROM y la base de datos de fans no coinciden.
func _warning(value: Dictionary) -> String:
	var warning: Dictionary = WARNINGS.get(island.name, {})
	return "\nROM = %s\nFANS = %s" % [warning.rom, warning.fans] if warning and warning.cell == int(value.cell) else ""


# ---------------------------------------------------------------- partida

func _build_play() -> void:
	_build_ground()
	_build_corner()
	_build_shields()
	if panel == Page.PAUSE:
		_write("PAUSE", 48.5, 93, "large")
		_write("help " + ("on" if help else "off"), 48.5, 127, "small", "", func(): help = not help)
		_write("continue", 48.5, 147, "small", "", _go.bind(Page.MAIN))
		_write("quit", 48.5, 159, "small", "", finish.bind("QUITTER"))
	elif here.owner != sim.player or panel == Page.MAIN:
		_build_date()
		if here.owner == sim.player:
			_panel_main()
		elif here.capturer == sim.player:
			_put(SITES[0], 9, 25)
			_put(TIMES, 22, 25)
			_put(MAN + here.level, 35, 25)
			_number(here.captures[sim.player].men, 35, 39)
			_put(EQUALS, 47, 25)
			_time(here.captures[sim.player], Sim.CAPTURE, 25)
	else:
		match panel:
			Page.WORKS: _panel_works()
			Page.STOCKS: _panel_stocks()
			Page.DESIGN: _panel_design()
			Page.FACTORY: _panel_factory()
			Page.SHIELDS: _panel_shields()
			Page.DEFENCES: _panel_defences()
			Page.ARMY: _panel_army()
			Page.PLANS: _panel_plans()
			Page.PLAN: _panel_plan()


## Lo que se puede pulsar en el mapa del sector: tropas, suelo, edificios y huecos de defensa.
func _build_ground() -> void:
	var ground := MAP_AREA
	var what: String = carried.get("what", "")
	if Sim.total(army) and not army[Sim.NUKE]:
		_add([], ground, "place army in this sector", deploy.bind(here))
	elif what == "troops":
		_add([], ground, "", _go.bind(Page.MAIN))
	elif _can_pick():   # en cualquier punto del mapa (0x1423E)
		_add([], ground, _pick_hint(), _pick_up)
	if here.owner != sim.player:
		return
	for marker in markers:
		if not marker.site or not here.has(BUILDINGS.find(marker.type)):
			continue
		var building := BUILDINGS.find(marker.type)
		var rect := Rect2(rect_of(marker).position + ORIGIN, rect_of(marker).size)
		if what == "shield":
			_add([], rect, "repair this building", _use_shield.bind(building))
		elif building == Sim.TOWER and (what == "troops" or Sim.total(army)):
			_add([], rect, "return army to tower", _recall if what == "troops" else _go.bind(Page.MAIN))
		elif what == "defence" or _hand_empty():   # con cualquier panel abierto (0xE8B0)
			for slot in Sim.SLOTS[building]:
				var full: bool = here.defences[building][slot] >= 0
				if what == "defence" or full:
					var hint := "return building weapon\nto tower" if what != "defence" else "replace current weapon" if full else "install current weapon"
					_add([], Rect2(_port(marker, building, slot) + ORIGIN - Vector2(8, 14), Vector2(16, 16)), hint, _use_port.bind(building, slot))


func _pick_hint() -> String:
	return "withdraw army from sector" if sim.has_enemies(here, sim.player) else "remove army from sector"


func _port(marker: Dictionary, building: int, slot: int) -> Vector2:
	var at: Array = PORTS[building][here.level][slot]
	return marker.xy + Vector2(at[0], at[1])


## Esquina superior: cara de un rival, ejércitos del sector o minimapa.
func _build_corner() -> void:
	var asks := _is_asked()
	var speaker := -1
	for team in 4:
		if sound.talking in [JOIN_ME[team], ACCEPT[team], REFUSE[team]]:
			speaker = team
	if asks:
		face = sim.proposal.from
	elif speaker >= 0:
		face = speaker
	elif message_left <= 0:
		face = -1
	if face >= 0:
		_add([[object_texture(FACES[face], LINES[face]), FACES_AT[face]]], Rect2())
		var mouth := _mouth() if face == speaker else 0
		if mouth:
			var at := FACES_AT[face] + MOUTHS_AT[face] + Vector2(0, int(face == 0 and mouth == 2))
			_add([[_mouth_texture(MOUTHS[face] + mouth - 1, LINES[face]), at]], Rect2())
		if asks:
			_show(_icon(397), Vector2(26, 84), "", sim.answer.bind(true))
			_show(_icon(398), Vector2(60, 84), "", sim.answer.bind(false))
		return
	if panel != Page.PAUSE and not carried and not Sim.total(army) and MAP_AREA.has_point(pointer) and range(4).any(func(t): return here.size(t) > 0):   # 0x6842
		var x := 14
		var rows := _alliances()
		for weapon in [Sim.UNARMED] + range(sim.epoch, sim.top + 1):
			_show(_icon(BARE_MAN if weapon == Sim.UNARMED else KINDS[Sim.OFFENCE] + weapon), Vector2(x, 28))
			for row in rows.size():   # una fila por alianza (0xDED6)
				var teams := range(4).filter(func(t): return rows[row] >> t & 1 and here.size(t))
				for i in teams.size():
					if here.armies[teams[i]][weapon]:
						_add(_tinted(here.armies[teams[i]][weapon], Vector2(x, 36 + 15 * row + [0, -3, -7][teams.size() - 1] + 7 * i), teams[i]), Rect2())
			x += 14
		return
	_add([[_texture(Data.island_path(island)), MAP_AT]], Rect2())
	for sector in sim.sectors:
		var at := _cell_at(sector.cell)
		var parts := []
		if sector.destroyed:
			parts.append([object_texture(40, 0), at + Vector2(5, 5)])
		elif sector.owner != Sim.NONE or sector.closed:
			parts.append([object_texture(39, LINES[sector.former if sector.closed else sector.owner]), at + Vector2(5, 5)])
			if sector.closed:
				parts.append([object_texture(42, 0), at + Vector2(5, 5)])
		for team in 4:
			if sector.size(team):
				parts.append([object_texture(41, LINES[team]), at + Vector2(1 + 8 * (team % 2), 1 + 8 * (team / 2))])
		if sector.nuke and int(time * 6) % 2:
			parts.append([object_texture(BLASTS[2], 0), at + Vector2(8, 8) - object_texture(BLASTS[2], 0).get_size() / 2])
		if sector == here:
			parts.append([object_texture(43, 0), at])
		var hint := "view this sector"
		if army[Sim.NUKE]:
			hint = "send nuke to this sector"
		elif Sim.total(army) or (carried.get("what") == "troops" and sector != here):
			hint = "place army in this sector"
		elif sector == here:
			hint = _pick_hint() if _can_pick() else ""
		_add(parts, Rect2(at, Vector2(16, 16)), hint + _warning(sector.info), _use_cell.bind(sector))


## Cifras pequeñas del color de cada equipo, centradas en x.
func _tinted(value: int, corner: Vector2, team: int) -> Array:
	var parts := []
	corner.x -= (str(value).length() * 4 - 1) / 2
	for digit in str(value):
		parts.append([_icon([399, 447, 457, 467][team] + int(digit)), corner])
		corner.x += 4
	return parts


func _alliances() -> Array:
	var groups := []
	for team in 4:
		if sim.is_alive(team) and sim.allies[team] & sim.alive not in groups:
			groups.append(sim.allies[team] & sim.alive)
	return groups


func _build_shields() -> void:
	_show(_icon(153 if speed == 1 else 155), Vector2(86, 28), "alter the passage\nof time", func(): speed = 2, func(): speed = 1)
	# Un hueco por jugador vivo y un escudo por alianza. Con soldados suyos en el sector, sus cifras lo sustituyen (0x6698).
	var alliances := _alliances()
	var at := Vector2(80, 37)
	for slot in range(4).filter(sim.is_alive).size():
		var hint := ""
		var action := Callable()
		if slot >= alliances.size():       # el hueco que deja una alianza sirve para romper la propia
			if sim.has_allies(sim.player):
				hint = "break current alliance"
				action = sim.break_alliance.bind(sim.player)
			_add([[_icon(NO_ALLIANCE), at]], Rect2(at, SHIELD_SIZE), hint, action)
		else:
			var teams := range(4).filter(func(t): return alliances[slot] >> t & 1)
			if sim.player not in teams:
				hint = "request alliance with\n" + TEAM_NAMES[teams[0]]
				action = _ask.bind(teams[0])
			var parts := [[_icon(ALLIANCES[alliances[slot] - 1]), at]]
			if teams.any(func(t): return here.size(t) > 0):
				parts = []
				var top: float = at.y + [3, 0, -4][teams.size() - 1]      # 0x6394
				for team in teams:
					parts += _tinted(here.size(team), Vector2(at.x + 4, top), team)
					top += 7
			_add(parts, Rect2(at, SHIELD_SIZE), hint, action)
		at.y += 15


func _build_date() -> void:
	_name(island.name if island.id != Sim.MEGALOMANIA else "Mega", Vector2(9, 92))
	var year := YEARS[here.level]
	_add(_line(str(absi(year)), Vector2(77 - 6 * str(absi(year)).length(), 92), "digits_large_white", 6), Rect2())
	_show(_icon(381 if year > 0 else 383), Vector2(86, 103))


# ---------------------------------------------------------------- paneles

func _title(sprite: int) -> void:
	_put(sprite, 35, 8, "return to sector control", _go.bind(Page.MAIN))


func _levels() -> Array:
	return range(sim.epoch, sim.top + 1)


func _panel_main() -> void:   # 0
	var can_design: bool = not here.design.is_empty() or here.designable.any(func(bits): return bits != 0)
	if here.recipes:
		_put(303, 9, 26, "view blueprints\nof completed designs", _go.bind(Page.PLANS))
	_put(149, 29, 27, "check on building\ndamage status\nand repair buildings", _go.bind(Page.SHIELDS))
	if _levels().any(func(l): return sim.available(here, Sim.DEFENCE, l) > 0) or here.defences.any(func(slots): return slots.max() >= 0):
		_put(300, 49, 26, "view building weapon\nstocks and deploy\nbuilding weapons", _go.bind(Page.DEFENCES))
	_put(152, 69, 26, "view army weapon stocks\nand assemble army", _go.bind(Page.ARMY))
	_put(425, 60, 39)
	_put(MAN + here.level, 39, 48)
	_number(here.free, 39, 62)
	if can_design:
		_put(410 if here.has(Sim.LAB) else 150, 9, 50, "view and alter\ncurrent design", _go.bind(Page.DESIGN))
		_put(426, 24, 51)
		if here.design:
			_men(here.research, 9, 63, "change number of\ndesigners")
	if here.has(Sim.FACTORY):
		_put(411, 69, 50, "view and alter\ncurrent production run", _go.bind(Page.FACTORY))
		_put(427, 52, 51)
		if here.product:
			_men(here.making, 69, 63, "change number of\nfactory workers")
	elif sim.can_build(here, Sim.FACTORY):
		_put(SITES[Sim.FACTORY], 69, 50, "view current\nbuilding projects", _go.bind(Page.WORKS))
		_put(427, 52, 51)
		_men(here.works[Sim.FACTORY], 69, 63, "change number of men\nbuilding factory")
	if sim.can_build(here, Sim.LAB):
		_put(SITES[Sim.LAB], 9, 85, "view current\nbuilding projects", _go.bind(Page.WORKS))
		_put(431, 21, 66)
		_men(here.works[Sim.LAB], 9, 98, "change number of men\nbuilding lab")
	var deposits := _deposits()
	if here.has(Sim.MINE) or sim.can_build(here, Sim.MINE) or deposits.any(sim.needs_men):
		_put(428, 39, 72)
		if sim.can_build(here, Sim.MINE):
			_put(SITES[Sim.MINE], 39, 85, "view current\nbuilding projects", _go.bind(Page.WORKS))
			_men(here.works[Sim.MINE], 39, 98, "change number of men\nbuilding mine")
		else:
			_put(409 if here.has(Sim.MINE) else 417, 39, 85, "view elements stocks", _go.bind(Page.STOCKS))
	var places := [Vector2(69, 85), Vector2(69, 111), Vector2(39, 111), Vector2(9, 111)]
	for i in deposits.size():
		var at: Vector2 = places[i]
		var element := _element_name(deposits[i].element)
		_put(ELEMENT + deposits[i].element, at.x, at.y, "view elements stocks", _go.bind(Page.STOCKS))
		if sim.needs_men(deposits[i]):
			_put([427, 424, 428, 423][i], [55, 51, 39, 26][i], [86, 98, 98 if not sim.can_build(here, Sim.MINE) else 103, 98][i])
			_men(deposits[i].task, at.x, at.y + 13, "change number of men\nmining " + element)
		elif i < 2:
			_put([429, 430][i], [56, 55][i], [69, 86][i])


## Los yacimientos a los que ya se llega, primero los de la superficie.
func _deposits() -> Array:
	var open := here.deposits.filter(func(d): return sim.is_accessible(here, d))
	return open.filter(func(d): return not sim.needs_men(d)) + open.filter(sim.needs_men)


func _element_name(id: int) -> String:
	for element in data.json["tables/elements"]:
		if int(element.id) == id:
			return element.name
	return ""


func _panel_works() -> void:   # 1
	_title(168)
	var y := 25
	for building in [Sim.MINE, Sim.LAB, Sim.FACTORY]:
		if sim.can_build(here, building):
			_row(SITES[building], here.works[building], Sim.BUILD, y, "change number of men\nbuilding " + SHORT_NAMES[building])
			y += 28


func _panel_stocks() -> void:   # 2
	_title(167)
	var y := 25
	for deposit in _deposits():
		var hint := "change number of men\nmining " + _element_name(deposit.element)
		_put(ELEMENT + deposit.element, 9, y)
		if sim.needs_men(deposit):
			_put(TIMES, 22, y)
			_put(MAN + here.level, 35, y, hint, _employ.bind(deposit.task, 1), _employ.bind(deposit.task, -1))
			_men(deposit.task, 35, y + 14, hint)
		_put(EQUALS, 47, y)
		_put(414, 61, y)
		_number(sim.shown_stock(here, deposit) / 2, 61, y + 14, "digits_blue")
		y += 28


## Tres columnas de armas: las que cumplen `filter`.
func _columns(top_y: float, first: float, gap: float, filter: Callable, hint: String, action: Callable) -> void:
	for kind in 3:
		_put(HEADERS[kind], [9, 35, 61][kind], top_y)
		var y := first
		for level in _levels():
			if filter.call(kind, level):
				_put(_weapon(kind, level), [9, 35, 61][kind], y, hint + "\n" + _weapon_name(kind, level), action.bind(kind, level))
				y += gap


func _panel_design() -> void:   # 3
	_title(164 if here.has(Sim.LAB) else 162)
	if here.design:
		_row(_weapon(here.design[0], here.design[1]), here.research, Sim.RESEARCH * here.effort, 25, "change number of\ndesigners")
	else:
		_put(MAN + here.level, 35, 25)
		_put(DASH, 35, 39)
	_columns(52, 69, 16, func(k, l): return here.designable[k] >> l & 1 and (here.design.is_empty() or here.design[0] != k or here.design[1] != l),
		"start to design", func(k, l): sim.start_design(here, k, l))


func _panel_factory() -> void:   # 4
	_title(159)
	if here.product:
		_row(_weapon(here.product[0], here.product[1]), here.making, sim.make_need(here, here.product[1]), 23, "change number of\nfactory workers")
		var add := func(): here.quantity = mini(here.quantity + 1, Sim.MAX_STOCK)
		var less := func(): here.quantity = maxi(here.quantity - 1, 0)
		var hint := "change number\nof units in\nproduction run"
		_put(416, 9, 50, hint, add, less)
		if here.quantity:
			_number(here.quantity, 35, 50, "digits_white", hint, add, less)
		else:
			_put(FOREVER, 35, 50, hint, add, less)
	else:
		_put(MAN + here.level, 35, 23)
		_put(DASH, 35, 37)
	_columns(66, 82, 15, func(k, l): return here.makeable[k] >> l & 1, "start to manufacture", func(k, l): sim.start_making(here, k, l, 0))


func _panel_shields() -> void:   # 5
	_title(160)
	var i := 0
	for level in _levels():
		if sim.is_designed(here, Sim.SHIELD, level) or here.arms[Sim.SHIELD][level]:
			var at: Vector2 = [Vector2(9, 25), Vector2(35, 25), Vector2(61, 25), Vector2(35, 53)][i]
			var chosen: bool = carried.get("level") == level
			_put(_weapon(Sim.SHIELD, level), at.x, at.y, "return shield to stockpile" if chosen else "select this shield\nto repair buildings",
				func(): carried = {} if chosen or not sim.available(here, Sim.SHIELD, level) else {"what": "shield", "level": level})
			_number(sim.available(here, Sim.SHIELD, level), at.x, at.y + 14, "digits_orange")
			i += 1
	for building in 4:
		if here.has(building):
			var y := 75 + 15 * building
			var full := sim.max_hp(building, here.level)
			var hint := "repair this building" if carried else ""
			var action := _use_shield.bind(building) if carried else Callable()
			_put(ICONS[building], 9, y, hint, action)
			var bar := _icon(332 - clampi(here.hp[building] * 19 / full, 0, 19))
			_add([[bar, Vector2(32, y + 88)]], Rect2(32, y + 84, 40, 14), hint, action)
	if sim.can_close(here):
		_put(87, 9, 53, "shut down this sector" if closing else "get ready to\nshut down sector", _close, func(): closing = false)
		if closing and int(time * 4) % 2:
			items.pop_back()


func _panel_defences() -> void:   # 6
	_title(166)
	_put(MAN + here.level, 9, 25)
	_number(here.free, 9, 39)
	_shelf(Sim.DEFENCE, func(level): return "select %s\nto place in\nbuilding ports" % names[Sim.DEFENCE][level],
		func(level): carried = {"what": "defence", "level": level}, func(_level): carried = {})


func _panel_army() -> void:   # 7
	_title(161)
	_put(BARE_MAN, 9, 25, "add an unarmed man\nto this army", _add_unit.bind(Sim.UNARMED), _drop_unit.bind(Sim.UNARMED))
	_number(here.free, 9, 39, "digits_orange")
	_shelf(Sim.OFFENCE, func(level): return "add\n%s\nto this army" % names[Sim.OFFENCE][level], _add_unit, _drop_unit)
	_put(415, 61, 53, "return army to tower" if Sim.total(army) else "", _put_back if Sim.total(army) else Callable())
	if Sim.total(army):
		_number(Sim.total(army), 61, 67, "digits_orange")
	else:
		_put(DASH, 61, 67)


func _shelf(kind: int, hint: Callable, add: Callable, less: Callable) -> void:
	var i := 0
	for level in _levels():
		var units := sim.available(here, kind, level)
		if units or sim.is_designed(here, kind, level) or (kind == Sim.OFFENCE and army[level]):
			var at := SHELF[i]
			_put(_weapon(kind, level), at.x, at.y, hint.call(level), add.bind(level) if units else Callable(), less.bind(level))
			_number(units, at.x, at.y + 14, "digits_orange")
			i += 1


func _panel_plans() -> void:   # 8
	_title(165)
	_columns(25, 43, 18, func(k, l): return sim.is_designed(here, k, l), "view blueprint for", _open_plan)


func _panel_plan() -> void:   # 9
	if not sim.is_designed(here, plan[0], plan[1]):
		_go(Page.PLANS)
		_panel_plans()
		return
	_put(165, 35, 8, "view blueprints\nof completed designs", _go.bind(Page.PLANS))
	_put(_weapon(plan[0], plan[1]), 9, 25)
	_put(EQUALS, 22, 25)
	var y := 25
	for part in here.recipes[plan[0] * 10 + plan[1]]:
		_put(ELEMENT + part[0], 35, y)
		if part[1] >= 2:
			_number(part[1] / 2, 35, y + 14)
		if part[1] % 2:
			_put(373, 42 if part[1] >= 2 else 35, y + 15)
		y += 28
	_put(290 if plan[1] < Sim.HAND_MADE else 411, 61, 25)   # se hace a mano o en la fábrica
	_put(291, 9, 109, "trash this design", func(): sim.forget(here, plan[0], plan[1]); _go(Page.PLANS))


# ---------------------------------------------------------------- figuras del sector

func _figures(team: int, weapon: int) -> int:
	var sum := 0
	for t in 4:
		sum += here.size(t)
	return ceili(here.armies[team][weapon] * minf(1.0, float(MAX_FIGURES) / maxi(sum, 1))) if weapon != Sim.NUKE else 0


func _animate(delta: float) -> void:
	for team in 4:
		for weapon in 11:
			var group := crowd.filter(func(f): return f.team == team and f.weapon == weapon)
			var wanted := _figures(team, weapon)
			for i in range(group.size(), wanted):
				var at := _somewhere()
				crowd.append({"team": team, "weapon": weapon, "at": at, "goal": at, "look": Vector2.DOWN})
			for i in range(wanted, group.size()):
				crowd.erase(group[i])
	var fighting := sim.is_contested(here)
	for figure in crowd:
		if figure.at.distance_to(figure.goal) < 1:
			if randf() < delta * (2.0 if fighting else 0.4):
				figure.goal = _somewhere()
			else:
				figure.look = Vector2.ZERO
				continue
		figure.look = figure.goal - figure.at
		figure.at = figure.at.move_toward(figure.goal, WALK_SPEED * delta)
	for shot in shots:
		var flying: bool = shot.t < 1
		shot.t += delta / SHOT_SECONDS
		if flying and shot.t >= 1 and shot.weapon in LOUD_HITS:
			sound.fx(BLAST_SOUNDS.pick_random())
	shots = shots.filter(func(shot): return shot.t < 1.5)
	_animate_noise(delta)
	if fighting:
		for team in 4:
			for shooter in _spots(team):
				if shots.size() < MAX_SHOTS and randf() < delta * _fire_rate(team, shooter.weapon):
					_shoot(team, shooter)


func _fire_rate(team: int, weapon: int) -> float:
	if weapon not in FLYERS:
		return SHOTS[weapon]
	if sim.allied(team, here.owner):   # sobre su propio sector no disparan (0x1AD04)
		return 0
	return SHOTS[weapon] / crowd.filter(func(f): return f.team == team and f.weapon == weapon).size()


func _shoot(team: int, shooter: Dictionary) -> void:
	var targets := []
	for other in 4:
		if not sim.allied(team, other):
			targets.append_array(_spots(other, true))
	if targets.is_empty():
		return
	shots.append({"from": shooter.at, "to": targets.pick_random().at, "t": 0.0, "weapon": shooter.weapon})
	if FIRE[shooter.weapon] and (shooter.weapon != Sim.UNARMED or randi() % 4 == 0):
		sound.fx(FIRE[shooter.weapon].pick_random())


## Aviones que sobrevuelan el sector y martillazos de quien lo captura.
func _animate_noise(delta: float) -> void:
	var engines := crowd.filter(func(f): return ENGINES.has(f.weapon))
	engine_wait -= delta
	if engines and engine_wait <= 0:
		engine_wait = randf_range(1.5, 5)
		sound.fx(ENGINES[engines.pick_random().weapon])
	if here.capturer != -1 and here.captures[here.capturer].men:   # 0x7F92, una vez cada 4 fotogramas
		if randf() < delta * 15 / (2 * (12 - mini(30, here.captures[here.capturer].men) / 3)):
			sound.fx(HAMMERS.pick_random())


func _somewhere() -> Vector2:
	var at := Vector2.ZERO
	for i in 10:
		at = Vector2(randf_range(24, 200), randf_range(48, 176)).round()
		if not markers.any(func(m): return m.site and rect_of(m).grow(4).has_point(at)):
			break
	return at


## Sitios {at, weapon} de un equipo desde los que dispara o, con `targets`, a los que se le dispara.
func _spots(team: int, targets := false) -> Array:
	var spots := crowd.filter(func(f): return f.team == team).map(func(f): return {"at": f.at - Vector2(0, 8), "weapon": f.weapon})
	if team == here.owner:
		for marker in markers:
			var building := BUILDINGS.find(marker.type) if marker.site else -1
			if building < 0 or not here.has(building):
				continue
			if targets:
				spots.append({"at": rect_of(marker).get_center()})
			for slot in Sim.SLOTS[building]:
				if here.defences[building][slot] >= 0:
					spots.append({"at": _port(marker, building, slot) - Vector2(0, 6), "weapon": 11 + here.defences[building][slot]})
	return spots


func _kill(team: int, weapon: int) -> void:
	for figure in crowd:
		if figure.team == team and figure.weapon == weapon:
			shots.append({"from": figure.at, "to": figure.at - Vector2(0, 8), "t": 1.0, "weapon": weapon})
			if _figures(team, weapon) < crowd.filter(func(f): return f.team == team and f.weapon == weapon).size():
				crowd.erase(figure)
			return


# ---------------------------------------------------------------- dibujo

func _refresh() -> void:   # el visor lo llama al cambiar de sector; aquí todo se redibuja solo
	pass


func building_sprite(building: String) -> Variant:
	var map: Dictionary = data.json["object_sprites"]
	if here.has(BUILDINGS.find(building)):
		return map.buildings_by_level[building][here.level]
	if building == map.pit.building and map_entry.pit and here.owner != Sim.NONE and here.level + 1 >= map.pit.min_level:
		return map.pit.sprite
	return null


func _draw_screen() -> void:
	var view: Control = %View
	match screen:
		Screen.TITLE: view.draw_rect(Rect2(0, 0, 320, 224), Color.BLACK)
		Screen.SELECT: view.draw_texture(_texture("screens/player_select.png"), Vector2.ZERO)
		Screen.SUNSET, Screen.OPTIONS, Screen.SOUND_TEST, Screen.ALLOCATE: view.draw_texture(_texture("screens/sunset.png"), Vector2.ZERO)
		Screen.PLAY:
			view.draw_texture(_texture("screens/map_background.png"), Vector2.ZERO)
			_draw_sector()
		Screen.RESULT:
			var final: bool = result.title and island.id == Sim.MEGALOMANIA
			view.draw_texture(_texture("screens/ending.png" if final else "screens/map_background.png"), Vector2.ZERO)
			if result.text != "NO ARMY":
				_draw_frame(Rect2(8, 78, 304, 96) if result.title else Rect2(113, 69, 96, 112))
	for item in items:
		for part in item.parts:
			view.draw_texture(part[0], part[1])
	if screen == Screen.SELECT:
		for i in 4:
			if not Rect2(0, 32 + 48 * i, 320, 48).has_point(pointer):
				view.draw_rect(Rect2(0, 32 + 48 * i, 320, 48), Color(0, 0, 0, 0.5))
	var hint: String = item_at(pointer).get("hint", "")
	if message_left > 0:
		_draw_box(message, 200)
	if help and hint and hovering > 0.5:
		_draw_box(hint, clampf(pointer.y - 8, 24, 170))
	var cursor: Texture2D = object_texture(HAND, LINES[campaign.team])
	if screen == Screen.PLAY:
		if carried.get("what") in ["shield", "defence"]:
			cursor = _icon(_weapon(Sim.SHIELD if carried.what == "shield" else Sim.DEFENCE, carried.level))
		elif carried or Sim.total(army):
			cursor = _icon(415)
	view.draw_texture(cursor, pointer.round())


## El letrero azul de la ROM, a la derecha del panel.
func _draw_box(text: String, y: float) -> void:
	var lines := text.split("\n")
	var width := 0
	for line in lines:
		width = maxi(width, line.length() * 8)
	var box := Rect2(104, y, width + 16, lines.size() * 8 + 14)
	%View.draw_rect(box, Color("0000b6"))
	%View.draw_rect(box.grow(-0.5), Color("6db6ff"), false, 1)
	for i in lines.size():
		for part in _line(lines[i], box.position + Vector2(8 + (width - lines[i].length() * 8) / 2, 7 + 8 * i), "small", 8):
			%View.draw_texture(part[0], part[1])


## Marco de 16 en 16 con los sprites 304 a 312.
func _draw_frame(rect: Rect2) -> void:
	var size := Vector2i(rect.size) / 16
	for y in size.y:
		for x in size.x:
			var row := 0 if y == 0 else 2 if y == size.y - 1 else 1
			var column := 0 if x == 0 else 2 if x == size.x - 1 else 1
			%View.draw_texture(_icon(304 + row * 3 + column), rect.position + Vector2(x, y) * 16)


func _draw_sector() -> void:
	var view: Control = %View
	view.draw_set_transform(ORIGIN)
	view.draw_texture_rect_region(_texture(Data.ground_path(island)), Rect2(GROUND_ORIGIN, GROUND_SIZE), Rect2(Vector2.ZERO, GROUND_SIZE),
		Color(0.35, 0.35, 0.35) if here.destroyed else Color.WHITE)
	for part in fixed:
		view.draw_texture(map_texture(part.sprite), part.xy)
	for marker in markers:
		if is_visible_marker(marker) and sprite_of(marker) != null:
			view.draw_texture(map_texture(int(sprite_of(marker))), rect_of(marker).position)
	for marker in markers:
		if marker.site:
			_draw_site(view, marker, BUILDINGS.find(marker.type))
	var standing := crowd.duplicate()
	standing.sort_custom(func(a, b): return a.at.y < b.at.y)   # los de abajo tapan a los de arriba
	for figure in standing:
		var frame := int(time * 8) if figure.look != Vector2.ZERO else 0
		var line := LINES[figure.team]
		if FLYERS.has(figure.weapon):
			var flyer: Array = FLYERS[figure.weapon]
			_draw_standing(view, object_texture(flyer[0] + frame % flyer[1], line), figure.at, figure.look.x > 0)
		else:
			_draw_standing(view, object_texture(WALKERS[figure.weapon] + 4 * _heading(figure.look) + frame % 4, line), figure.at, false)
	for shot in shots:
		var texture := object_texture(BLASTS[clampi(int((shot.t - 1) * 8), 0, 3)] if shot.t >= 1 else PELLET, 0)
		view.draw_texture(texture, (shot.from.lerp(shot.to, minf(shot.t, 1)) - texture.get_size() / 2).round())
	view.draw_set_transform(Vector2.ZERO)


func _flag_at(marker: Dictionary) -> Vector2:
	var chimney: bool = here.level == 0 and not best.has(Data.sprite_path(int(sprite_of(marker))))
	return marker.xy + FLAG_AT[here.level] - (CHIMNEY if chimney else Vector2.ZERO)


## Obras en marcha, bandera y defensas de un edificio.
func _draw_site(view: Control, marker: Dictionary, building: int) -> void:
	if not here.has(building):
		if here.works[building].men or (building == Sim.TOWER and here.capturer >= 0):
			view.draw_texture(_icon(SITES[building]), marker.xy + Vector2(16, 16))
		return
	if building == Sim.TOWER and here.owner != Sim.NONE:
		view.draw_texture(object_texture(FLAG + int(time * 6) % 4, LINES[here.owner]), _flag_at(marker))
	for slot in Sim.SLOTS[building]:
		var level: int = here.defences[building][slot]
		if level >= 0:
			var foot := _port(marker, building, slot)
			var id: int = FIXED_GUARDS[level] if FIXED_GUARDS.has(level) else GUARDS[level] + _heading(Vector2(112, 104) - foot)
			_draw_standing(view, object_texture(id, LINES[here.owner]), foot, false)


## 0 de frente, 1 de espaldas, 2 a la derecha, 3 a la izquierda: el orden de los objetos.
func _heading(look: Vector2) -> int:
	if absf(look.x) > absf(look.y):
		return 2 if look.x > 0 else 3
	return 1 if look.y < 0 else 0


func _draw_standing(view: Control, texture: Texture2D, foot: Vector2, flipped: bool) -> void:
	var size := texture.get_size()
	var corner := (foot - Vector2(size.x / 2, size.y)).round()
	view.draw_texture_rect(texture, Rect2(corner, Vector2(-size.x if flipped else size.x, size.y)), false)
