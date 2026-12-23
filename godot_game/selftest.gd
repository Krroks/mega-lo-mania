extends "res://../godot_viewer/selftest.gd"
## Autocomprobación: godot --headless --path godot_game --script selftest.gd
## Que out/ esté bien lo comprueba el selftest.gd del visor; aquí se prueban las reglas y una campaña jugada a clics.
## Sale con 0 solo si los 203 sectores se abren, las cuentas de hombres cuadran y se gana, se pierde y se abandona sin errores.

const Sim := preload("res://sim.gd")
const TIME_LIMIT := 120.0
const PLAYED := {"islas": 28, "sectores": 203, "avisos": 3, "sin imagen": 7, "inferred": 5}
const TEST_SAVE := "user://selftest.dat"
# Aloha en la ROM con 11 hombres libres, leído de su RAM: progreso del nacimiento en los tics 89 y 449, y madera que deja de recogerse.
const ROM_BIRTH := [89, 972, 449, 5328]
const ROM_WOOD_LEFT := 109

var game: Control
var logger := ErrorCounter.new()
var elapsed := 0.0
var widths := {}
var heard: Array[int] = []       # lo que ha empezado a sonar


func _initialize() -> void:
	OS.add_logger(logger)
	seed(1)
	data = Data.new()
	failures.append_array(data.errors)
	if failures.is_empty():
		game = load("res://main.tscn").instantiate()
		game.save_path = TEST_SAVE
		root.add_child(game)
		await process_frame
		game.set_process(false)   # desde aquí el tiempo solo pasa cuando lo pide la prueba
		game.sound.played.connect(func(id): heard.append(id))
		var before := var_to_str(game.data.json)
		_check_units()
		_check_rom_trace()
		_check_rules()
		_check_wars()
		_check_every_sector()
		_check_campaign()
		_check_reserve()
		_check_withdrawal()
		_check_orders()
		_check_endings()
		_check_voices()
		await _check_sound()
		await _check_lips()
		await _check_extras()
		await _check_input()
		_expect(var_to_str(game.data.json) == before, "la partida modifica los datos cargados de out/")
		for name in PLAYED:
			_expect(counts.get(name) == PLAYED[name], "%s: %s, se esperaban %d" % [name, counts.get(name), PLAYED[name]])
		game.free()
	_finish()


## Un error de script corta _initialize a medias: lo detecta el contador, y el límite de tiempo cubre lo demás.
func _process(delta: float) -> bool:
	elapsed += delta
	if logger.count or elapsed > TIME_LIMIT:
		_finish()
	return false


func _finish() -> void:
	_expect(logger.count == 0, "%d errores del motor o de script" % logger.count)
	_expect(elapsed <= TIME_LIMIT, "tiempo agotado")
	OS.remove_logger(logger)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SAVE))
	for failure in failures:
		print("FALLO ", failure)
	print("%s: %s, %d fallos" % ["ERROR" if failures else "OK", counts, failures.size()])
	quit(1 if failures else 0)


# ---------------------------------------------------------------- reglas

func _island(index: int) -> Dictionary:
	return data.json["islands/islands"][index]


func _sim(index: int, team := 3, sown := 1) -> Sim:
	return Sim.new(data, _island(index), team, sown)


func _check_units() -> void:
	var ids := []
	for first in game.WALKERS.values():
		ids += range(first, first + 16)
	for first in game.GUARDS:
		ids += range(first, first + 4)
	for flyer in game.FLYERS.values():
		ids += range(flyer[0], flyer[0] + flyer[1])
	ids += game.FIXED_GUARDS.values() + game.BLASTS + game.FACES + range(39, 44) + range(game.FLAG, game.FLAG + 4) + [game.PELLET, game.HAND]
	for id in ids:
		var objects: Array = data.json["gfx/gfx"].objects.values().filter(func(object): return object.id == id)
		_expect(objects.size() > 0 and not objects.any(func(object): return object.has("inferred")), "el objeto %d no tiene imagen fiable" % id)
	counts["sin imagen"] = data.json["gfx/gfx"].objects_missing.size()
	counts["inferred"] = data.json["gfx/gfx"].objects.values().filter(func(object): return object.has("inferred")).size()
	for building in 4:
		var sprites: Array = data.json["object_sprites"].buildings_by_level[game.BUILDINGS[building]]
		for level in 10:
			if sprites[level] != null:
				_expect(game.PORTS[building][level].size() == Sim.SLOTS[building], "%s nivel %d: huecos de defensa" % [game.BUILDINGS[building], level])


func _check_rom_trace() -> void:
	var sim := _sim(0)
	var home := sim.at(10)
	sim.settle(home, 3, 11)
	sim.settle(sim.at(6), 1, 11)
	home.birth = ROM_BIRTH[1]
	sim.advance((ROM_BIRTH[2] - ROM_BIRTH[0]) * Sim.TICK_FRAMES)
	_expect(absi(home.birth - ROM_BIRTH[3]) <= 12 * 11, "nacimiento: %d, en la ROM %d" % [home.birth, ROM_BIRTH[3]])   # una vuelta de margen
	sim.advance(48 * 6)
	_expect(home.people == 11, "el duodécimo hombre nace antes que en la ROM")
	sim.advance(24 * 6)   # en la ROM, entre los tics 449 y 509
	_expect(home.people == 12, "a los 521 tics hay %d personas y en la ROM 12" % home.people)
	sim.advance(400 * 6)
	_expect(home.deposits[0].left == ROM_WOOD_LEFT, "quedan %d de madera y en la ROM %d" % [home.deposits[0].left, ROM_WOOD_LEFT])


func _check_rules() -> void:
	# Una torre se captura con 48000 / ritmo tics y el ejército vuelve a ser población, menos uno.
	var sim := _sim(1)
	sim.settle(sim.sectors[0], 3, 40)
	sim.settle(sim.sectors[-1], 0, 40)
	var army := Sim.empty_army()
	army[Sim.UNARMED] = 30
	var target: Sim.Sector = sim.sectors.filter(func(s): return s.owner == Sim.NONE)[0]
	sim.join(target, 3, army)
	var ticks := sim.remaining(target.captures[3], Sim.CAPTURE)
	_expect(ticks == ceili(48000.0 / Sim.pace(30)), "captura en %d tics" % ticks)
	sim.advance((ticks - 20) * 6)
	_expect(target.owner == Sim.NONE, "captura antes de tiempo")
	sim.advance(40 * 6)
	_expect(target.owner == 3 and target.has(Sim.TOWER) and target.people >= 29 and target.size(3) == 0, "captura: dueño %d, %d personas" % [target.owner, target.people])
	# Diseñar: puntos, nivel nuevo a los tres puntos y vida de los edificios a escala.
	var home: Sim.Sector = sim.sectors[0]
	home.people = 100
	home.free = 100
	home.stock.fill(200)
	home.hp[Sim.TOWER] = 100
	for design in [[Sim.SHIELD, 0], [Sim.DEFENCE, 0], [Sim.OFFENCE, 0]]:
		_expect(sim.start_design(home, design[0], design[1]), "no se puede diseñar %s" % [design])
		sim.employ(home, home.research, 90)
		sim.advance(6 * (sim.remaining(home.research, Sim.RESEARCH * home.effort) + 16))
		_expect(sim.is_designed(home, design[0], design[1]), "diseño %s sin acabar" % [design])
	_expect(home.level == 1 and home.points == 0 and home.hp[Sim.TOWER] == 150, "nivel %d, %d puntos, torre %d" % [home.level, home.points, home.hp[Sim.TOWER]])
	_expect(sim.start_design(home, Sim.SHIELD, 0) == false, "se vuelve a diseñar lo ya diseñado")
	# Armas a mano: se pagan al usarlas y se devuelven.
	var stock := home.stock.duplicate()
	_expect(sim.arm(home, army, 0), "no se puede armar a nadie")
	_expect(home.stock != stock, "el arma no cuesta material")
	army[Sim.UNARMED] = 0
	sim.disarm(home, army)
	_expect(home.stock == stock, "al deshacer el ejército no vuelve el material")
	# Reparar no pasa del máximo; una defensa ocupa a un hombre.
	var free := home.free
	_expect(sim.place_defence(home, Sim.TOWER, 2, 0) and home.free == free - 1, "defensa sin colocar")
	_expect(sim.repair(home, Sim.TOWER, 0) and home.hp[Sim.TOWER] == 200, "reparación: %d" % home.hp[Sim.TOWER])
	_check_men(sim, "reglas")
	# Quien trabaja en un edificio muere con él.
	home.product = [Sim.OFFENCE, 4]
	sim.employ(home, home.making, 10)
	var people := home.people
	sim._built(home, Sim.FACTORY)
	sim._demolish(home, Sim.FACTORY)
	_expect(home.people == people - 10 and home.making.men == 0, "de %d personas quedan %d" % [people, home.people])
	_check_men(sim, "fábrica destruida")
	# Sin armas no se daña una torre, salvo en Megalomania.
	for index in [0, 27]:
		sim = _sim(index)
		sim.settle(sim.sectors[0], 3, 1)
		sim.settle(sim.sectors[1], 0, 1)
		army = Sim.empty_army()
		army[Sim.UNARMED] = 200
		sim.join(sim.sectors[0], 0, army)
		var full: int = sim.sectors[0].hp[Sim.TOWER]
		sim.advance(120)
		_expect((sim.sectors[0].hp[Sim.TOWER] == full) == (index == 0), "isla %d: 200 hombres sin armas dejan la torre en %d de %d" % [index, sim.sectors[0].hp[Sim.TOWER], full])
	# Alianzas: hacen falta tres bandos, y los aliados no se hacen daño.
	sim = _sim(3)
	for team in 3:
		sim.settle(sim.sectors[team], [3, 0, 1][team], 20)
	_expect(sim.propose(0, 3) and sim.proposal.pending == 1 << 3, "la propuesta no espera al jugador")
	sim.answer(true)
	_expect(sim.allied(0, 3) and not sim.allied(1, 3), "alianza sin hacer")
	_expect(not sim.propose(1, 3), "se admite una alianza que acaba la partida")
	_expect(sim.reachable(sim.sectors[0], 3).has(sim.sectors[0]), "sin caminos")
	sim.break_alliance(3)
	_expect(not sim.allied(0, 3), "la alianza no se rompe")
	# Bomba: destruye el sector y todo lo que hay en él, salvo que haya defensa nuclear.
	for guarded in [false, true]:
		sim = _sim(24)
		for team in 4:
			sim.settle(sim.sectors[team], team, 100)
		var hit: Sim.Sector = sim.sectors[0]
		if guarded:
			hit.defences[Sim.TOWER][0] = Sim.NUKE
			hit.free -= 1
		army = Sim.empty_army()
		army[Sim.NUKE] = 1
		sim.join(hit, 1, army)   # sin sector de origen, para que no haya respuesta
		for i in 60:
			if hit.nuke:
				sim.advance(Sim.LOOP_FRAMES)
		_expect(hit.destroyed != guarded and hit.nuke == 0, "bomba con defensa %s: destruido %s" % [guarded, hit.destroyed])
	# Clausura: guarda a los hombres para Megalomania.
	sim = _sim(26)
	sim.settle(sim.sectors[0], 3, 80)
	sim.settle(sim.sectors[1], 3, 80)
	sim.settle(sim.sectors[2], 0, 80)
	_expect(not sim.can_close(sim.sectors[0]), "se clausura antes del último nivel")
	sim.sectors[0].maxed = true
	_expect(sim.close(sim.sectors[0]) and sim.stored[3] == 81 and sim.sectors[0].owner == Sim.NONE, "clausura: %s" % [sim.stored])


## Partidas enteras de la IA contra sí misma: las cuentas tienen que cuadrar siempre.
func _check_wars() -> void:
	var seen := {}
	for index in [0, 4, 9, 13, 18, 20, 23, 24, 25, 26, 27]:
		var sim := _sim(index, 3, 40 + index)
		sim.autoplay = true
		sim.stored.assign([900, 900, 900, 900])
		sim.settle(sim.sectors[0], 3, 60)
		sim.rivals_settle(range(3).slice(0, int(_island(index).players) - 1 if _island(index).players != null else 3))
		for i in (200 if index in [20, 24, 25] else 80):
			sim.advance(450)
			for event in sim.events:
				seen[event.what] = true
			sim.events.clear()
			if not _check_men(sim, "%s, tic %d" % [_island(index).name, sim.tick]) or sim.state != Sim.State.PLAYING:
				break
	for what in ["built", "killed", "captured", "allied", "designed", "made", "nuke", "destroyed", "eliminated"]:
		_expect(seen.has(what), "en once partidas no ha pasado nunca: " + what)


func _check_men(sim: Sim, where: String) -> bool:
	var found := failures.size()
	for sector in sim.sectors:
		var busy: int = sector.free + sector.research.men + sector.making.men
		for task in sector.works + sector.deposits.map(func(d): return d.task):
			busy += task.men
		for slots in sector.defences:
			busy += slots.filter(func(level): return level >= 0).size()
		_expect(sector.destroyed or busy == sector.people, "%s, casilla %d: %d personas y %d contadas" % [where, sector.cell, sector.people, busy])
		_expect(sector.free >= 0 and sector.people <= Sim.MAX_PEOPLE, "%s, casilla %d: %d libres de %d" % [where, sector.cell, sector.free, sector.people])
		for value in sector.stock:
			_expect(value >= 0, "%s, casilla %d: existencias negativas" % [where, sector.cell])
		for team in 4:
			_expect(sector.size(team) <= Sim.MAX_ARMY and Array(sector.armies[team]).min() >= 0, "%s, casilla %d: ejército imposible" % [where, sector.cell])
	return failures.size() == found


# ---------------------------------------------------------------- pantallas

func _start(index: int, cell := -1, men := 50) -> void:
	game.new_campaign(3)
	game.campaign.epoch = mini(index / 3, 9)
	game.campaign.men = 100
	game._offer(index)
	game.allocate(men)
	game.start(cell if cell >= 0 else int(_island(index).sectors[0].cell), 7)
	game.rebuild()


func _hints(hint: String) -> Array:
	return game.items.filter(func(item): return item.hint.replace("\n", " ").begins_with(hint))


## Pulsa como lo haría el ratón: en un punto donde de verdad responda ese elemento.
func _use(hint: String, right := false, which := 0) -> void:
	game.pointer = Vector2(4, 210)   # sobre el mapa grande, el detalle de ejércitos taparía el minimapa
	game.rebuild()
	var found := _hints(hint)
	if found.size() <= which:
		_expect(false, "no está en pantalla: " + hint)
		return
	var at: Vector2 = found[which].rect.get_center()
	var top: Dictionary = game.item_at(at)
	_expect(top.get("hint") == found[which].hint, "%s: lo tapa «%s»" % [hint, top.get("hint")])
	game.click(at, right)
	if game.screen == game.Screen.PLAY and game.panel != game.Page.PAUSE:
		game.step(0)   # entre dos clics siempre pasa algún fotograma, y la interfaz se repasa en cada uno


## Pulsa un texto de menú, que no lleva ayuda.
func _press(at: Vector2) -> void:
	game.rebuild()
	game.click(at)


## Todo lo que se ve tiene que caber en la pantalla y tener letra en la fuente del juego.
func _check_screen(where: String) -> void:
	game.rebuild()
	for item in game.items:
		for part in item.parts:
			_expect(part[0] != null and Rect2(0, 0, 320, 224).encloses(Rect2(part[1], part[0].get_size()).grow(-2)), "%s: fuera de la pantalla en %s" % [where, part[1]])
		for line in item.hint.split("\n"):
			if not widths.has(line):
				widths[line] = true
				_expect(line.length() * 8 <= 200, "%s: «%s» no cabe en el letrero" % [where, line])
				for letter in line.to_upper():
					_expect(letter == " " or game.glyphs.small.has(letter) or game.SIGNS.has(letter), "%s: «%s» usa una letra que no existe" % [where, line])


## Con la cruceta, saliendo del centro, se llega a todo lo que se puede pulsar.
func _check_cross(where: String) -> void:
	_check_screen(where)
	var seen := {Vector2(160, 112): true}
	var pending := [Vector2(160, 112)]
	var hit := []
	while pending:
		var at: Vector2 = pending.pop_back()
		hit.append(game.item_at(at))
		for direction in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			var next: Vector2 = game.next_stop(at, direction)
			if not seen.has(next):
				seen[next] = true
				pending.append(next)
	for item in game.items:
		var center: Vector2 = item.rect.get_center().floor()
		if item.add.is_valid() and not item.get("number") and is_same(game.item_at(center), item):
			_expect(hit.any(func(other): return is_same(other, item)), "%s: la cruceta no llega a «%s» en %s" % [where, item.hint, center])


func _check_every_sector() -> void:
	counts["islas"] = data.json["islands/islands"].size()
	counts["sectores"] = 0
	counts["avisos"] = 0
	for index in counts["islas"]:
		_start(index)
		game.screen = game.Screen.ALLOCATE
		game.used = 1
		_check_screen(_island(index).name + ", reparto")
		counts["avisos"] += game.items.filter(func(item): return "FANS" in item.hint).size()
		game.screen = game.Screen.PLAY
		for sector in game.sim.sectors:
			counts["sectores"] += 1
			var where := "%s %d" % [_island(index).name, sector.cell]
			game.view(sector)
			_expect(int(game.map_entry.get("cell", -1)) == sector.cell and int(game.sector.cell) == sector.cell, where + ": no se abre")
			_check_screen(where)
			sector.owner = 3   # con todo construido y diseñado, para ver todos los paneles
			sector.people = 300
			sector.free = 300
			sector.stock.fill(100)
			for building in 4:
				if building == Sim.TOWER or sector.level >= Sim.UNLOCK[building]:
					game.sim._built(sector, building)
			for kind in 3:
				for level in game._levels():
					if game.sim.start_design(sector, kind, level) and level > game.sim.epoch:
						sector.recipes[kind * 10 + level] = sector.design[2]
			game.sim._review(sector)
			for page in game.Page.values():
				if page != game.Page.PLAN:
					game._go(page)
					_check_screen("%s, panel %d" % [where, page])
			for id in sector.recipes:
				game._open_plan(id / 10, id % 10)
				_check_screen("%s, plano %d" % [where, id])
			sector.people = 0
			sector.free = 0
			sector.design = []
			sector.owner = Sim.NONE


# ---------------------------------------------------------------- una campaña a clics

func _check_campaign() -> void:
	game.new_campaign(3)
	game.screen = game.Screen.TITLE
	for zone in [[60, false], [0, false], [-60, false], [540, false], [-150, true], [-300, true], [-600, true]]:   # Madrid, Londres, Azores, Tokio, Terranova, Nueva York, Hawái
		_expect(game.sold_as_tyrants(zone[0]) == zone[1], "título equivocado con %d minutos sobre UTC" % zone[0])
	for tyrants in [true, false]:
		game.tyrants = tyrants
		game.rebuild()
		_expect(game.items[0].parts[0][0] == game._texture("screens/title.png" if tyrants else "mega"), "la portada no cambia de logo")
	_press(Vector2(160, 112))
	_expect(game.screen == game.Screen.SELECT, "la portada no lleva a elegir jugador")
	_press(Vector2(160, 60))
	_expect(game.screen == game.Screen.SUNSET and game.campaign.team == 0, "no se elige a Scarlet")
	_check_cross("atardecer")
	_use("view next island")
	_expect(game.island.name == "Bazooka", "la isla siguiente es " + game.island.name)
	_use("view next island")
	_use("view next island")
	_press(Vector2(48, 158))
	_expect(game.screen == game.Screen.OPTIONS, "no se abren las opciones")
	_check_cross("opciones")
	game.campaign.men = 77
	_press(Vector2(64, 186))
	game.campaign.men = 100
	_press(Vector2(32, 186))
	_expect(game.campaign.men == 77 and game.campaign.team == 0, "lo guardado no se recupera")
	game.campaign.men = 100
	_press(Vector2(48, 108))
	_press(Vector2(48, 186))
	_expect(game.screen == game.Screen.ALLOCATE and _hints("place starting tower").is_empty(), "se puede empezar sin hombres")
	for i in 20:
		_use("alter number of men")
	_check_cross("reparto")
	_use("alter number of men", true)
	_expect(game.used == 19 and game.campaign.men == 81, "reparto: %d y %d" % [game.used, game.campaign.men])
	_use("place starting tower", false, 1)
	_expect(game.screen == game.Screen.PLAY and game.here.cell == 10 and game.here.free == 19, "la partida no empieza en la casilla elegida")
	_expect(game.sim.alive == 1 | 1 << game.rivals[0], "equipos en juego: %d" % game.sim.alive)
	var quiet: Array = game.sim._profiles[game.rivals[0]].duplicate()   # el rival no ataca: aquí se prueba el camino del jugador
	quiet[Sim.P_ATTACK] = 0
	game.sim._profiles[game.rivals[0]] = quiet
	# Diseño, con hombres puestos y quitados.
	game.step(120)
	_use("view and alter current design")
	_use("start to design")
	for i in 12:
		_use("change number of designers")
	_use("change number of designers", true)
	_expect(game.here.research.men == 11, "diseñadores: %d" % game.here.research.men)
	_check_cross("diseñando")
	for i in 400:
		if game.here.design:
			game.step(180)
	_expect(game.here.recipes.size() == 1 and game.here.research.men == 0, "el diseño no se acaba")
	_use("return to sector control")
	_use("view blueprints")
	_use("view blueprint for")
	_check_cross("plano")
	_use("view blueprints")
	_use("return to sector control")
	# Ejército contra la torre del rival, hasta ganar.
	var rival: Sim.Sector = game.sim.at(6)
	rival.hp[Sim.TOWER] = 30
	rival.people = 1
	rival.free = 1
	game.here.people += 60
	game.here.free += 60
	game.here.arms[Sim.OFFENCE][0] = 60
	_use("view army weapon stocks")
	for i in 60:
		_use("add a rock weapon")
	_use("add a rock weapon", true)
	_expect(Sim.total(game.army) == 59, "ejército de %d" % Sim.total(game.army))
	_use("place army in this sector", false, 0)
	_expect(game.here.size(0) == 59, "el ejército no sale al sector")
	game.step(6)
	_expect(game.crowd.size() == game.MAX_FIGURES, "se ven %d figuras" % game.crowd.size())
	_check_cross("ejército desplegado")
	_use("remove army from sector")
	_use("place army in this sector", false, 0)
	_expect(rival.size(0) == 59, "el ejército no marcha")
	_use("view this sector", false, 0)
	_expect(game.here == rival, "no se ve el sector atacado")
	game.pointer = Vector2(200, 120)
	game.rebuild()
	_expect(_hints("view this sector").is_empty(), "con el cursor en el mapa no sale el detalle de ejércitos")
	_check_cross("detalle de ejércitos")
	# Las tropas se recogen desde cualquier punto del mapa y desde la casilla actual, y otro clic ahí las suelta.
	for at in [Vector2(100, 28), Vector2(200, 210), game._cell_at(rival.cell) + Vector2(8, 8)]:
		for taken in [true, false]:
			game.pointer = at
			game.rebuild()
			game.click(at)
			_expect((game.carried.get("what") == "troops") == taken, "clic en %s: tropas en la mano %s" % [at, not taken])
	_expect(rival.size(0) == 59, "coger y soltar cambia el ejército")
	# Con una bomba en la mano o en pausa, el mapa no recoge nada.
	game.army[Sim.NUKE] = 1
	game.rebuild()
	game.click(Vector2(200, 120))
	_expect(game.army[Sim.NUKE] == 1 and not game.carried, "un clic en el mapa suelta la bomba")
	game.army[Sim.NUKE] = 0
	game._go(game.Page.PAUSE)
	game.rebuild()
	game.click(Vector2(200, 120))
	_expect(game.panel == game.Page.PAUSE and not game.carried, "un clic en el mapa quita la pausa")
	game._go(game.Page.MAIN)
	for i in 400:
		if game.screen == game.Screen.PLAY:
			game.step(30)
	_expect(game.screen == game.Screen.RESULT and game.result.get("text") == "CONGRATULATIONS", "no se gana: %s, torre %s" % [game.result, rival.hp])
	_check_cross("victoria")
	_press(Vector2(160, 112))
	_expect(game.screen == game.Screen.SUNSET and game.campaign.men == 81 and game.campaign.done == [0] and int(game.island.id) == 1, "después de ganar: %s" % game.campaign)
	# Con las tres islas, época nueva y 100 hombres más.
	for i in 2:
		game.used = 0
		game.sim = _sim(int(game.island.id))
		game.finish("CONGRATULATIONS")
		_press(Vector2(160, 112))
	_expect(game.campaign.epoch == 1 and game.campaign.men == 181 and int(game.island.id) == 3, "época siguiente: %s" % game.campaign)


## Como en la ROM (0x12426), se guarda un hombre por cada isla que falte: gastarlos todos no deja la campaña sin salida.
func _check_reserve() -> void:
	game.new_campaign(3)
	for left in [2, 1, 0]:
		game.play_island()
		game.allocate(1000)
		_expect(game.used > 0 and game.campaign.men == left, "quedan %d hombres para %d islas" % [game.campaign.men, left])
		game.rebuild()
		if _hints("place starting tower").is_empty():
			_expect(false, "no se puede jugar " + game.island.name)
			return
		_use("place starting tower")
		game.finish("CONGRATULATIONS")
		_press(Vector2(160, 112))
	_expect(game.campaign.epoch == 1 and game.campaign.men == 100, "tras gastar todo: %s" % game.campaign)


## Un ejército en un sector ajeno se retira y se manda a otro, con fotogramas de por medio.
func _check_withdrawal() -> void:
	_start(1)
	var sim: Sim = game.sim
	var free: Array = sim.sectors.filter(func(s): return s.owner == Sim.NONE)
	var from: Sim.Sector = free[0]
	var to: Sim.Sector = sim.sectors[0]
	var army := Sim.empty_army()
	army[Sim.UNARMED] = 10
	sim.join(from, 3, army)
	game.view(from)
	game.step(6)
	_use("withdraw army from sector" if sim.has_enemies(from, 3) else "remove army from sector")
	game.step(6)
	_expect(game.carried.get("what") == "troops", "el ejército recogido en un sector ajeno se suelta solo")
	_use("place army in this sector", false, sim.sectors.find(to))
	_expect(from.size(3) == 0 and to.size(3) == 10, "el ejército no se retira: %d y %d" % [from.size(3), to.size(3)])


func _check_orders() -> void:
	# Un sector avanzado con todo: fábrica, escudo, defensas, bomba y clausura desde los paneles.
	_start(24, 5, 90)
	var sim: Sim = game.sim
	var here: Sim.Sector = game.here
	here.people = 400
	here.free = 400
	here.stock.fill(200)
	for building in 4:
		sim._built(here, building)
	for id in [8, 18, 17 + 1, 28, 29, 19]:
		here.recipes[id] = [[0, 1]]
	here.arms[Sim.SHIELD][8] = 1
	here.arms[Sim.DEFENCE][8] = 2
	here.arms[Sim.OFFENCE][8] = 1
	here.hp[Sim.LAB] = 100
	game.step(120)
	for page in game.Page.values():
		if page != game.Page.PLAN:
			game._go(page)
			_check_cross("panel %d" % page)
	game._go(game.Page.MAIN)
	_use("view and alter current production run")
	_use("start to manufacture a spaceship")
	_expect(here.product == [2, 9] and here.quantity == 0, "no se fabrica")
	_use("change number of units")
	for i in 60:
		_use("change number of factory workers")
	for i in 100:
		if here.product:
			game.step(30)
	_expect(here.arms[Sim.OFFENCE][9] == 1 and here.making.men == 0, "naves: %d" % here.arms[Sim.OFFENCE][9])
	_use("return to sector control")
	_use("check on building damage")
	var damaged: int = here.hp[Sim.LAB]
	_use("select this shield")
	_use("repair this building", false, 4)   # los cuatro primeros son los edificios del mapa
	_expect(here.hp[Sim.TOWER] == sim.max_hp(Sim.TOWER, here.level), "la torre pasa de su vida")
	_use("repair this building", false, 8 if game.items.size() > 8 and _hints("repair this building").size() > 8 else 2)
	_expect(here.hp[Sim.LAB] > damaged and game.carried.is_empty(), "laboratorio: %d" % here.hp[Sim.LAB])
	_use("return to sector control")
	_use("view building weapon stocks")
	_use("select a nuke defence")
	_expect(game.carried.get("what") == "defence", "no se coge la defensa")
	_use("install current weapon")
	_expect(here.defences.any(func(slots): return Sim.NUKE in slots), "defensa sin instalar")
	game.carried = {}
	_use("return to sector control")
	_use("return building weapon")   # vale con cualquier panel
	_expect(not here.defences.any(func(slots): return Sim.NUKE in slots), "la defensa no vuelve")
	_use("view army weapon stocks")
	_use("add a nuke")
	var target: Sim.Sector = sim.sectors.filter(func(s): return s != here and s.owner != Sim.NONE)[0]
	var index: int = sim.sectors.find(target)
	_expect(_hints("send nuke to this sector").size() == 4, "la bomba no se puede mandar")
	_use("send nuke to this sector", false, index)
	_expect(target.nuke > 0 and Sim.total(game.army) == 0, "bomba sin lanzar")
	# Con soldados en el sector, la cifra ocupa el sitio del escudo; sin ellos, vuelve.
	var armies: Array = here.armies.duplicate(true)
	for busy in [true, false]:
		for team in 4:
			here.armies[team] = sim.empty_army()
			here.armies[team][1] = 12 if busy and team == 1 else 0
		game.rebuild()
		for team in 4:
			var drawn: bool = game.items.any(func(item): return item.parts.any(func(p): return p[0] == game._icon(game.ALLIANCES[(1 << team) - 1])))
			_expect(drawn == (sim.is_alive(team) and not (busy and team == 1)), "escudo %d con soldados %s: %s" % [team, busy, drawn])
	here.armies.assign(armies)
	game.rebuild()
	# Alianza pedida y propuesta recibida.
	_use("request alliance with")
	sim.proposal = {"from": 0, "to": 3, "pending": 8}
	game.rebuild()
	_check_cross("propuesta")
	_press(Vector2(26, 84))
	_expect(sim.allied(0, 3), "decir que sí no forma la alianza")
	game.rebuild()
	_expect(game.items.any(func(item): return item.parts.any(func(p): return p[0] == game._icon(game.NO_ALLIANCE))), "la alianza no deja su hueco")
	_use("break current alliance")
	_expect(not sim.allied(0, 3), "la alianza no se rompe")
	# Clausura en dos pasos.
	here.maxed = true
	var other: Sim.Sector = sim.sectors.filter(func(s): return s != here and s != target)[0]
	other.owner = 3
	_use("check on building damage")
	_use("get ready to shut down")
	_expect(here.owner == 3, "se clausura sin confirmar")
	game.time = 0.0
	_use("shut down this sector")
	_expect(here.closed and sim.stored[3] > 0, "sin clausurar")
	_expect(game.panel == game.Page.MAIN, "el panel sigue abierto en un sector clausurado")


func _check_endings() -> void:
	# Derrota: vuelven los hombres y se repite la isla.
	_start(0, 10, 12)
	game.here.hp[Sim.TOWER] = 1
	var army := Sim.empty_army()
	army[0] = 200   # sin armas no se derriba una torre
	game.sim.join(game.here, game.rivals[0], army)
	for i in 200:
		if game.screen == game.Screen.PLAY:
			game.step(30)
	_expect(game.result.get("text") == "LOSER", "no se pierde: %s" % game.result)
	_check_cross("derrota")
	_press(Vector2(160, 112))
	_expect(game.screen == game.Screen.SUNSET and game.campaign.men == 100 and int(game.island.id) == 0, "tras perder: %s" % game.campaign)
	# Abandono desde la pausa.
	_start(0, 10, 12)
	game._go(game.Page.PAUSE)
	_check_cross("pausa")
	_press(Vector2(48, 163))
	_expect(game.result.text == "QUITTER" and game.campaign.men == 100, "abandono: %s" % game.result)
	# Novena época: sin hombres guardados se repite; con ellos, Megalomania y el final.
	for stored in [0, 450]:
		_start(26, -1, 50)
		game.campaign.done = [24, 25]
		game.sim.stored[3] = stored
		game.finish("CONGRATULATIONS")
		_press(Vector2(160, 112))
		_check_cross("final de la novena época")
		if stored == 0:
			_expect(game.result.text == "NO ARMY" and game.campaign.epoch == 8, "sin ejército: %s" % game.campaign)
			_press(Vector2(160, 112))
			_expect(game.screen == game.Screen.SUNSET and int(game.island.id) == 24, "la novena época no se repite")
	_expect(int(game.island.id) == 27 and game.campaign.men == 45, "Megalomania con %d" % game.campaign.men)
	_press(Vector2(48, 186))
	_expect(game.used == 45 and game.campaign.men == 0, "no van todos")
	_use("place starting tower")
	_expect(game.sim.alive == 15, "faltan rivales")
	game.finish("CONGRATULATIONS")
	_press(Vector2(160, 112))
	_expect(game.screen == game.Screen.TITLE and game.campaign.epoch == 0, "la campaña no vuelve a empezar")


## Cada suceso pide la voz que pide la ROM, y las reglas los producen con los datos que hacen falta.
func _check_voices() -> void:
	_start(24, 5, 90)
	var sim: Sim = game.sim
	var here: Sim.Sector = game.here
	var other: Sim.Sector = sim.sectors.filter(func(s): return s != here)[0]
	other.owner = 0
	var lab := {"what": "designed", "sector": here, "team": 3, "exact": false}
	for case in [
		[lab, 0x1E], [lab.merged({"exact": true}, true), 0x1D], [{"what": "advanced", "team": 3}, 0x58],
		[{"what": "made", "team": 3}, 0x06], [{"what": "stopped", "team": 3}, 0x06], [{"what": "made", "team": 0}, 0],
		[{"what": "exhausted", "team": 3}, 0x33], [{"what": "critical", "team": 3}, 0x47], [{"what": "critical", "team": 0}, 0],
		[{"what": "destroyed", "sector": here, "team": 3, "building": Sim.TOWER, "by": 0}, 0x3B],
		[{"what": "destroyed", "sector": here, "team": 3, "building": Sim.MINE, "by": 0}, 0x31],
		[{"what": "destroyed", "sector": here, "team": 3, "building": Sim.LAB, "by": 0}, 0x4C],
		[{"what": "destroyed", "sector": here, "team": 3, "building": Sim.FACTORY, "by": 0}, 0x04],
		[{"what": "destroyed", "sector": here, "team": 3, "building": Sim.TOWER, "by": Sim.NONE}, 0],
		[{"what": "destroyed", "sector": other, "team": 0, "building": Sim.TOWER, "by": 3}, 0x39],
		[{"what": "destroyed", "sector": other, "team": 0, "building": Sim.TOWER, "by": 1}, 0],
		[{"what": "annihilated", "sector": here, "team": 3, "by": 0}, 0x46], [{"what": "annihilated", "sector": other, "team": 0, "by": 3}, 0x40],
		[{"what": "refused", "team": 1}, 0x18]]:
		game.sound.waiting = {}
		game._announce(case[0])
		_expect(game.sound.waiting.get("id", 0) == case[1], "%s: voz %x en vez de %x" % [case[0].what, game.sound.waiting.get("id", 0), case[1]])
	sim._built(here, Sim.LAB)
	game.sound.waiting = {}
	game._announce(lab)
	_expect(game.sound.waiting.id == 0x4B, "diseño en el laboratorio")
	game.sound.speak(0x06, 7)
	_expect(game.sound.waiting.id == 0x4B, "una voz menos importante quita a la que espera")
	game.sound.speak(0x47, 3)
	_expect(game.sound.waiting.id == 0x47, "una voz más importante no pasa delante")
	# La torre cae por debajo del 20 % y luego del todo.
	sim.events.clear()
	here.hp[Sim.TOWER] = sim.max_hp(Sim.TOWER, here.level) / 4
	for building in [Sim.MINE, Sim.LAB, Sim.FACTORY]:
		here.hp[building] = -1
	sim._hit_buildings(here, sim.max_hp(Sim.TOWER, here.level) / 10, 0)
	sim._hit_buildings(here, 1, 0)
	_expect(sim.events.map(func(e): return e.what) == ["critical"], "torre crítica: %s" % [sim.events])
	sim._hit_buildings(here, 9999, 0)
	_expect(sim.events.any(func(e): return e.what == "destroyed" and e.by == 0), "la torre no cae por el equipo 0")
	# Con los mejores materiales el diseño es exacto; con un sustituto, no.
	var home := _sim(0)
	home.settle(home.sectors[0], 3, 10)
	home.sectors[0].stock.fill(100)
	_expect(home.plan(home.sectors[0], Sim.OFFENCE, 0).exact, "con de todo el diseño no es exacto")
	# Un rival propone y la voz suena una sola vez.
	_start(24, 5, 90)
	game.sim.proposal = {"from": 2, "to": 3, "pending": 8}
	game.sound.waiting = {}
	game.step(0)
	_expect(game.sound.waiting.get("id") == 0x4F, "Oberon no propone de viva voz")
	game.sound.waiting = {}
	game.step(0)
	_expect(game.sound.waiting.is_empty(), "la propuesta se repite")
	game.sim.proposal = {}


## Lo que suena de verdad: archivos, canción de cada pantalla, canal compartido, pausa y opciones.
func _check_sound() -> void:
	var sound: Node = game.sound
	for kind in sound._files:
		for id in sound._files[kind]:
			_expect(sound.stream(kind, id) != null and sound.stream(kind, id).get_length() > (0.5 if kind == "effects" else 0.05), "%s %x no se puede oír" % [kind, id])
	var used: Array = game.FIRE + [game.BLAST_SOUNDS, game.SCREAMS, game.FALLS, game.HAMMERS, game.ENGINES.values(), [0x66, 0x69, 0x6A, 0x74, 0x76]]
	for ids in used:
		for id in ids:
			_expect(sound._files.fm_effects.has(id) or sound._files.drum_sequences.has(id), "no hay efecto %x" % id)
	for ids in [game.JOIN_ME, game.ACCEPT, game.REFUSE, game.LAUGH, game.LOST_BUILDING]:
		for id in ids:
			_expect(sound._files.effects.has(id), "no hay voz %x" % id)
	var menu: AudioStreamWAV = sound.stream("songs", 0x77)
	_expect(menu.loop_mode == AudioStreamWAV.LOOP_FORWARD and absf(menu.loop_begin / 44100.0 - (0.0 if game.best else 7.69)) < 0.01 and menu.loop_end <= menu.data.size() / 4, "bucle de %d a %d" % [menu.loop_begin, menu.loop_end])
	game.set_process(true)
	for case in [[game.Screen.TITLE, 0x77], [game.Screen.SUNSET, 0x8B], [game.Screen.OPTIONS, 0x8B], [game.Screen.PLAY, 0x48]]:
		game.screen = case[0]
		game.panel = game.Page.MAIN
		await _wait(0.7)
		_expect(sound.song.playing and sound.song.stream == sound.stream("songs", case[1]) and sound.song.volume_db > -1, "pantalla %d sin su canción" % case[0])
	_expect(heard.count(0x8B) == 1, "la canción vuelve a empezar al abrir las opciones")
	# La voz manda sobre la percusión, y esta no la corta.
	sound.waiting = {}
	sound.sampled.stop()
	await _wait(0.1)
	heard.clear()
	sound.fx(0x62)
	sound.speak(0x47, 3)
	await _wait(0.1)
	sound.fx(0x63)
	sound.fx(0x5B)
	await _wait(0.1)
	_expect(heard == [0x62, 0x47, 0x5B] and sound.talking == 0x47, "ha sonado %s" % [heard])
	# Un golpe deja paso al siguiente a los 0,5 s, como en la ROM.
	sound.waiting = {}
	sound.sampled.stop()
	await _wait(0.1)
	heard.clear()
	sound.fx(0x62)
	await _wait(0.7)
	sound.fx(0x63)
	_expect(heard == [0x62, 0x63], "la percusión se queda muda: %s" % [heard])
	# En la pausa se oye la voz y después calla la música.
	game._go(game.Page.PAUSE)
	await _wait(0.3)
	_expect(not sound.song.stream_paused, "la música calla antes de tiempo")
	await _wait(3.2)
	_expect(heard[-1] == 0x30 and sound.song.stream_paused, "pausa: %s" % [heard])
	game._go(game.Page.MAIN)
	await _wait(0.1)
	_expect(not sound.song.stream_paused, "la música no vuelve")
	# Opciones, pulsadas en su pantalla.
	game.screen = game.Screen.OPTIONS
	game.rebuild()
	for y in [133, 143, 153]:
		_press(Vector2(48, y))
	_expect(sound.options == {"speech": false, "music": false, "sfx": false}, "opciones: %s" % sound.options)
	await _wait(0.5)
	heard.clear()
	sound.fx(0x5B)
	sound.speak(0x47, 3)
	await _wait(0.1)
	_expect(heard.is_empty() and not sound.song.playing, "suena %s con todo apagado" % [heard])
	for y in [133, 143, 153]:
		_press(Vector2(48, y))
	await _wait(0.5)
	_expect(sound.song.playing, "la música no se enciende")
	# Una batalla a la vista se oye.
	_start(0, 10, 12)
	var army := Sim.empty_army()
	army[0] = 40
	game.sim.join(game.here, game.rivals[0], army)
	heard.clear()
	await _wait(4)
	_expect(0x69 in heard and 0x62 in heard, "la batalla suena %s" % [heard])
	game.set_process(false)
	# Disparos en 100 segundos con 30 hombres por bando, medidos en la ROM. Los aviones, el doble de tiempo por ser pocos.
	for case in [[1, 209, 100], [3, 287, 100], [4, 164, 100], [6, 57, 200], [7, 22, 200], [9, 78, 200]]:
		_face_off(case[0], case[0])
		var expected: float = case[1] * case[2] / 100.0
		var fired := _fired(case[0], case[2])
		_expect(absf(fired - expected) < 4 * sqrt(expected), "arma %d: %d disparos en %d segundos y no %d" % [case[0], fired, case[2], expected])
	_face_off(6, 1)
	_expect(_fired(6, 60) == 0, "los aviones del dueño disparan")


func _face_off(mine: int, theirs: int) -> void:
	_start(0, 10, 12)
	for side in [[3, mine], [game.rivals[0], theirs]]:
		var army := Sim.empty_army()
		army[side[1]] = 30
		game.sim.join(game.here, side[0], army)


func _fired(weapon: int, seconds: int) -> int:
	heard.clear()
	for i in seconds * 10:
		game._animate(0.1)
	return heard.filter(func(id): return id in game.FIRE[weapon]).size()


## Los rivales mueven la boca mientras dura su voz, y solo ellos.
func _check_lips() -> void:
	_start(24, 5, 90)
	game.set_process(true)
	game.sim.advance(0)
	for team in 4:
		for id in [game.JOIN_ME[team], game.ACCEPT[team], game.REFUSE[team]]:
			_expect(game.LIPS[id].ends_with("0"), "%x se queda con la boca abierta" % id)
		game.sound.waiting = {}
		game.sound.sampled.stop()
		await _wait(0.1)
		game.sound.speak(game.JOIN_ME[team], 0)
		var seen := {}
		for i in 60:
			await _wait(0.01)
			if game.sound.talking and i > 5:
				_expect(game.face == team, "habla %d y se ve a %d" % [team, game.face])
				for item in game.items:
					for part in item.parts:
						seen[part[0]] = part[1]
		for mouth in [0, 1]:   # la segunda de Scarlet va un píxel más abajo
			var texture: Texture2D = game.textures.get("mouth%d" % (game.MOUTHS[team] + mouth))
			_expect(seen.get(texture) == game.FACES_AT[team] + game.MOUTHS_AT[team] + Vector2(0, mouth * int(team == 0)), "boca %d de %d: %s" % [mouth, team, seen.get(texture)])
	# Un golpe que llega justo al acabar la voz no sigue moviendo la boca.
	game.sound.sampled.stop()
	await _wait(0.1)
	game.sound.speak(game.JOIN_ME[0], 0)
	await _wait(0.1)
	game.sound.sampled.stop()
	game.sound.fx(0x62)
	await _wait(0.1)
	_expect(game.sound.sampled.playing and game.sound.talking == 0, "la boca sigue a la percusión")
	game.sound.sampled.stop()
	await _wait(0.1)
	game.rebuild()
	_expect(game.face == -1, "la cara se queda al callar")
	game.set_process(false)


## Prueba de sonido y auto slow.
func _check_extras() -> void:
	var sound: Node = game.sound
	game.set_process(true)
	game.screen = game.Screen.OPTIONS
	game.rebuild()
	_press(Vector2(48, 143))   # música apagada: en la prueba suena igual
	_press(Vector2(48, 173))
	_expect(game.screen == game.Screen.SOUND_TEST, "no se abre la prueba de sonido")
	_check_cross("prueba de sonido")
	_expect(sound.voices().size() == game.TESTS.speech and sound._files.fm_effects.has(0x4C + game.TESTS.sfx - 1), "faltan sonidos que probar")
	heard.clear()
	_press(Vector2(30, 124))
	_press(Vector2(74, 124))
	_press(Vector2(30, 124))
	_press(Vector2(74, 134))
	_press(Vector2(30, 134))
	_press(Vector2(74, 144))
	_press(Vector2(74, 144))
	game.click(Vector2(74, 144), true)
	_press(Vector2(30, 144))
	await _wait(0.6)
	heard.sort()
	_expect(heard == [0x06, 0x4C, 0x4D, 0x77], "la prueba suena %s" % [heard])
	# La cruceta a los lados cambia el número sin mover el cursor.
	game.goal = Vector2(40, 124)
	game.pointer = game.goal
	await _button(JOY_BUTTON_DPAD_RIGHT, 0.1)
	_expect(game.testing.sfx == 2 and game.goal == Vector2(40, 124), "cruceta: %s en %s" % [game.testing, game.goal])
	_press(Vector2(48, 164))
	await _wait(0.5)
	_expect(game.screen == game.Screen.OPTIONS and not sound.song.playing, "al salir de la prueba sigue la música")
	_press(Vector2(48, 143))
	game.set_process(false)
	# Auto slow: solo el primer ataque a un sector propio, y si está puesto.
	for on in [true, false]:
		_start(0, 10, 12)
		game.auto_slow = on
		var army := Sim.empty_army()
		army[0] = 5
		for turn in 2:
			game.speed = 2
			game.sim.join(game.here, game.rivals[0], army.duplicate())
			game.step(0)
			_expect(game.speed == (1 if on and turn == 0 else 2), "auto slow %s, ataque %d: velocidad %d" % [on, turn, game.speed])
	game.auto_slow = true
	game.speed = 1
	game.screen = game.Screen.OPTIONS
	game.rebuild()
	_press(Vector2(48, 123))
	_expect(not game.auto_slow, "la opción no apaga auto slow")
	_press(Vector2(48, 123))
	_press(Vector2(48, 203))
	_expect(game.screen == game.Screen.SELECT, "no se empieza otra partida")


## Ratón y teclado de verdad, con el reloj de verdad.
func _check_input() -> void:
	_start(0, 10, 12)
	game.set_process(true)
	for case in [[1, "pausa"], [1, "marcha"], [2, "doble velocidad"]]:
		if case[1] == "pausa":
			_key(KEY_SPACE)
		elif case[1] == "marcha":
			_key(KEY_SPACE)
		else:
			_key(KEY_V)
		var before: float = game.sim._frame + game.clock
		var until: float = game.time + 1.0
		while game.time < until:
			await process_frame
		var frames: float = game.sim._frame + game.clock - before
		var expected: float = 0.0 if case[1] == "pausa" else 60.0 * case[0]
		_expect(absf(frames - expected) <= 14.0 * case[0], "%s: %.0f fotogramas en un segundo" % [case[1], frames])
	_key(KEY_V)
	_expect(game.speed == 1, "V no vuelve a 1×")
	# Mantener el botón sigue sumando; el derecho resta.
	game.here.stock.fill(100)
	game.step(120)
	game._go(game.Page.DESIGN)
	_use("start to design")
	var at: Vector2 = _hints("change number of designers")[0].rect.get_center()
	_mouse(at, MOUSE_BUTTON_LEFT, true)
	var end: float = game.time + 0.8
	while game.time < end:
		await process_frame
	_mouse(at, MOUSE_BUTTON_LEFT, false)
	var men: int = game.here.research.men
	_expect(men > 3, "mantener el botón suma %d" % men)
	_mouse(at, MOUSE_BUTTON_RIGHT, true)
	_mouse(at, MOUSE_BUTTON_RIGHT, false)
	_expect(game.here.research.men == men - 1, "el botón derecho no resta")
	_key(KEY_ESCAPE)
	_expect(game.panel == game.Page.MAIN, "Escape no vuelve al panel principal")
	_key(KEY_H)
	_expect(not game.help, "H no quita la ayuda")
	await _check_pad()
	game.set_process(false)


## El mando de Xbox entero, como segundo mando enchufado.
func _check_pad() -> void:
	await _button(JOY_BUTTON_BACK)
	_expect(game.help, "View no devuelve la ayuda")
	await _button(JOY_BUTTON_Y)
	_expect(game.speed == 2, "Y no cambia la velocidad")
	await _button(JOY_BUTTON_Y)
	await _button(JOY_BUTTON_START)
	_expect(game.panel == game.Page.PAUSE, "Menú no pausa")
	await _button(JOY_BUTTON_START)
	game._go(game.Page.DESIGN)
	game.rebuild()
	# A mantenido suma, B resta y LB vuelve.
	var at: Vector2 = _hints("change number of designers")[0].rect.get_center()
	game.goal = at
	game.pointer = at
	game.here.people += 60
	game.here.free += 60
	var men: int = game.here.research.men
	await _button(JOY_BUTTON_A, 0.8)
	_expect(game.here.research.men > men + 3, "mantener A suma %d" % (game.here.research.men - men))
	men = game.here.research.men
	await _wait(0.5)
	_expect(game.here.research.men == men, "A sigue sumando después de soltarlo")
	await _button(JOY_BUTTON_B)
	_expect(game.here.research.men == men - 1, "B no resta")
	await _button(JOY_BUTTON_LEFT_SHOULDER)
	_expect(game.panel == game.Page.MAIN, "LB no vuelve al panel principal")
	# X recorre el mapa, el menú, el sector actual del minimapa y el corredor.
	game.goal = Vector2(200, 120)
	game.pointer = game.goal
	for hint in ["view army weapon stocks", "", "alter the passage", null]:
		await _button(JOY_BUTTON_X)
		var under: Dictionary = game.item_at(game.goal)
		if hint == "":
			_expect(Rect2(game._cell_at(game.here.cell), Vector2(16, 16)).has_point(game.goal), "X no va al sector actual: %s" % game.goal)
		elif hint:
			_expect(under.get("hint", "").begins_with(hint), "X lleva a %s en vez de a «%s»" % [game.goal, hint])
		else:
			_expect(game.goal == Vector2(208, 108), "X no vuelve al mapa: %s" % game.goal)
	# Un toque de cruceta es un salto; mantenida, varios.
	game.goal = Vector2(200, 120)
	game.pointer = game.goal
	await _button(JOY_BUTTON_DPAD_DOWN, 0.1)
	await _wait(0.4)
	_expect(game.pointer == Vector2(200, 160), "un toque lleva el cursor a %s y en la ROM a (200, 160)" % game.pointer)
	await _button(JOY_BUTTON_DPAD_UP, 0.65)
	_expect(game.goal.y < 100, "la cruceta mantenida se queda en %s" % game.goal)
	# Sin nada enfrente vale lo que esté a menos de 59° (0x13D46); más allá, no.
	game.panel = game.Page.PAUSE
	for case in [[Vector2(100, 150), true], [Vector2(100, 200), false]]:
		game.items.assign([{"rect": Rect2(case[0], Vector2(1, 1)), "hint": "x", "add": Callable()}])
		_expect((game.next_stop(Vector2(60, 100), Vector2.RIGHT) == case[0]) == case[1], "salto hacia la derecha hasta %s" % case[0])
	game.panel = game.Page.MAIN
	# Un sitio pulsable gana a los puntos libres, aunque esté más lejos; el que ya se toca descentrado se centra.
	for case in [[Vector2(160, 110), true], [Vector2(66, 100), true], [Vector2(63, 100), false]]:
		game.items.assign([{"rect": Rect2(case[0] - Vector2(8, 8), Vector2(17, 17)), "hint": "x", "add": Callable()}])
		_expect((game.next_stop(Vector2(60, 100), Vector2.RIGHT) == case[0]) == case[1], "la cruceta y el sitio de %s" % case[0])
	game.rebuild()
	# El stick se mueve suelto, tiene zona muerta y no se sale de la pantalla.
	await _stick(0.15, 0.2)
	await _wait(0.4)
	var before: Vector2 = game.pointer
	await _stick(0.15, 0.2)
	_expect(game.pointer == before, "el stick en reposo mueve el cursor")
	await _stick(0.6, 0.3)
	_expect(game.pointer.x > before.x + 3 and game.pointer.x < before.x + 40, "medio stick mueve %s" % (game.pointer - before))
	await _stick(1.0, 2.0)
	_expect(game.pointer.x == 319, "el cursor acaba en %s" % game.pointer)
	# Menú empieza la isla y se suelta ya dentro de la partida.
	game.screen = game.Screen.ALLOCATE
	game.used = 1
	game.rebuild()
	game.goal = _hints("place starting tower")[0].rect.get_center()
	await _button(JOY_BUTTON_START)
	_expect(game.screen == game.Screen.PLAY and game.panel == game.Page.MAIN and game.held == 0, "Menú se queda pulsado al empezar la isla")


func _wait(seconds: float) -> void:
	var end: float = game.time + seconds
	while game.time < end:
		await process_frame


func _button(button: JoyButton, seconds := 0.05) -> void:
	for pressed in [true, false]:
		var event := InputEventJoypadButton.new()
		event.device = 1
		event.button_index = button
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await _wait(seconds if pressed else 0.02)


func _stick(value: float, seconds: float) -> void:
	for amount in [value, 0.0]:
		var event := InputEventJoypadMotion.new()
		event.device = 1
		event.axis = JOY_AXIS_LEFT_X
		event.axis_value = amount
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await _wait(seconds if amount else 0.02)


func _mouse(position: Vector2, button: MouseButton, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = position
	event.button_index = button
	event.pressed = pressed
	root.push_input(event, true)


func _key(keycode: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	root.push_input(event, true)
