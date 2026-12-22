extends RefCounted
## Una isla en juego, con las reglas de la ROM y aritmética entera. Las direcciones son de la ROM; el detalle, en ROM.md.

enum State {PLAYING, WON, LOST}
enum {TOWER, MINE, LAB, FACTORY}
enum {SHIELD, DEFENCE, OFFENCE}

const Data := preload("res://data.gd")
const NONE := 4                    # sin dueño (0x3FE del sector)
const UNARMED := 10
const NUKE := 8
const FIRST_FLYER := 6             # desde el biplano se llega a cualquier sector (0xD428)
const TICK_FRAMES := 6             # 0x5CB0
const LOOP_FRAMES := 4             # 0x5D8C: en cada vuelta se atiende uno de los 16 sectores (0xAAA8)
const AI_TICKS := 30
const MAX_PEOPLE := 998
const IDLE_LIMIT := 500            # con tanta gente ociosa no nace nadie (0xADC0)
const MAX_ARMY := 250
const MAX_STOCK := 200
const LAST_LEVEL := 9
const MEGALOMANIA := 27
# Tareas: umbral = constante * 6 * esfuerzo (0xABEE); constantes en 0xA608.
const CAPTURE := 80 * 6 * 100
const BUILD := 40 * 6 * 100
const BIRTH := 10 * 6 * 100
const EXTRACT := 5 * 6 * 100
const GATHER := 4 * 6 * 100
const RESEARCH := 25 * 6 * 10
const MANUFACTURE := 15 * 6 * 100
const UNLOCK := {MINE: 3, LAB: 5, FACTORY: 4}   # nivel del sector que permite cada obra
const HAND_MADE := 4               # por debajo de este nivel las armas se hacen al usarlas, sin fábrica
const LAB_LEVEL := 6               # desde este nivel hace falta laboratorio para diseñar
const DESIGN_POINTS: Array[int] = [1, 1, 2, 3, 4, 5, 6]          # 0xA884, por ventaja de nivel (la primera, sin ventaja)
const LEVEL_POINTS := 3            # 0xA898
const SLOTS: Array[int] = [4, 2, 1, 3]                           # 0xBEAC
const NUKE_STEP := 4               # 0x1923C / 2, por vuelta
# Personalidad de los rivales (0xFF0302, 02CA, 033A, 0292), repartidas en este orden saltando al jugador (0x16140).
const PROFILES: Array[Array] = [
	[100, 25, 20, 15, 40, 25, 25, 50, 100, 66, 66, 66, 25, 100, 500, 5, 50, 30, 100, 500, 100, 100, 500, 10, 100, 50, 25, 50],
	[100, 25, 15, 20, 40, 33, 33, 34, 100, 75, 75, 75, 20, 125, 350, 10, 30, 50, 100, 350, 50, 125, 350, 25, 150, 34, 50, 34],
	[100, 30, 10, 20, 40, 50, 30, 20, 100, 100, 100, 100, 15, 150, 200, 15, 25, 100, 100, 200, 25, 150, 200, 50, 200, 25, 34, 25],
	[100, 25, 15, 20, 40, 33, 33, 34, 30, 30, 30, 30, 50, 125, 350, 10, 30, 50, 100, 350, 50, 125, 350, 25, 200, 30, 50, 25]]
const PROFILE_ORDER: Array[int] = [0, 2, 1, 3]   # 0x15452
enum {P_MINE = 1, P_LAB, P_FACTORY, P_IDLE, P_KINDS, P_REPAIR = 8, P_ATTACK = 12, P_ATTACK_MIN, P_ATTACK_MAX, P_MEN_MIN, P_MEN_MAX,
	P_DEFEND, P_DEFEND_MIN, P_DEFEND_MAX, P_MOVE, P_MOVE_MIN, P_MOVE_MAX, P_RETURN, P_PERIOD, P_PROPOSE, P_WILLING, P_BREAK}


class Task:
	var men := 0
	var done := 0


class Sector:
	var cell: int
	var info: Dictionary           # el sector de islands.json
	var owner := NONE
	var former := NONE             # quien lo clausuró
	var closed := false
	var destroyed := false
	var maxed := false             # ha pasado del nivel 8: se puede clausurar
	var clock := 0
	var ai_clock := 0
	var level := 0
	var points := 0
	var people := 0
	var free := 0
	var birth := 0
	var capturer := -1
	var captures: Array[Task] = [Task.new(), Task.new(), Task.new(), Task.new()]
	var works: Array[Task] = [Task.new(), Task.new(), Task.new(), Task.new()]   # el 0, la torre, no se usa
	var hp: Array[int] = [-1, -1, -1, -1]          # -1, sin edificio
	var defences: Array[Array] = [[-1, -1, -1, -1], [-1, -1], [-1], [-1, -1, -1]]   # nivel del arma de cada hueco
	var defence_hp: Array[Array] = [[0, 0, 0, 0], [0, 0], [0], [0, 0, 0]]
	var deposits: Array[Dictionary] = []           # {element, left, task}
	var stock := PackedInt32Array()                # medias unidades de cada elemento
	var arms: Array[PackedInt32Array] = []         # existencias [clase][nivel]
	var credited := {}             # diseños que ya dieron puntos
	var recipes := {}                              # clase * 10 + nivel -> [[elemento, medias unidades]]
	var research := Task.new()
	var design := []                               # [clase, nivel] en curso
	var effort := 0
	var making := Task.new()
	var product := []                              # [clase, nivel] en fabricación
	var quantity := 0                              # 0, sin límite
	var waiting := false                           # el jugador se quedó sin material
	var designable: Array[int] = [0, 0, 0]         # bits de nivel, por clase
	var makeable: Array[int] = [0, 0, 0]
	var armies: Array[PackedInt32Array] = []       # [equipo][arma]
	var front: Array[PackedInt32Array] = []        # vida de la primera unidad de cada arma
	var nuke := 0                                  # cuenta atrás
	var nuke_from: Sector
	var nuke_team := -1

	func _init() -> void:
		stock.resize(20)
		for i in 3:
			arms.append(PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
		for i in 4:
			armies.append(PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
			front.append(PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]))

	func has(building: int) -> bool:
		return hp[building] >= 0

	func size(team: int) -> int:
		var sum := 0
		for units in armies[team]:
			sum += units
		return sum


var state := State.PLAYING
var island: Dictionary
var epoch: int                     # desde 0, como los niveles de las armas
var top: int                       # nivel más alto que se puede diseñar en la isla (0xFFB5B8)
var player: int
var alive := 0                     # bits de los equipos en juego
var allies: Array[int] = [0, 0, 0, 0]
var tick := 0
var sectors: Array[Sector] = []    # solo los que existen
var stored: Array[int] = [0, 0, 0, 0]   # hombres en animación suspendida
var proposal := {}                 # {from, targets, pending}
var events: Array[Dictionary] = []      # {what, sector, team, building}; los retira quien los muestra
var autoplay := false              # la IA lleva también al jugador, como en la demostración de la ROM
var rng := 0

var _by_cell := {}
var _frame := 0
var _turn := 0
var _loops := 0
var _pause_moves := 0
var _profiles := {}
var _willing := 0
var _asked: Array[int] = [0, 0, 0, 0]
var _army_hp := PackedInt32Array()
var _army_force := PackedInt32Array()
var _army_men := PackedInt32Array()
var _defence_hp := PackedInt32Array()
var _defence_force := PackedInt32Array()
var _shield := PackedInt32Array()
var _building_hp: Array[PackedInt32Array] = []
var _effort := {}
var _kinds: Array[String] = []
var _designs := {}                 # clase * 10 + nivel -> [[elementos posibles, medias unidades]]


func _init(data: Data, island_info: Dictionary, team := 3, sown := 1) -> void:
	island = island_info
	player = team
	rng = sown & 0xFFFF
	epoch = mini(int(island.id) / 3, LAST_LEVEL)
	top = mini(epoch + 3, LAST_LEVEL)
	var ids := {}
	for element in data.json["tables/elements"]:
		ids[element.name] = int(element.id)
		_kinds.append(element.kind)
	var combat: Dictionary = data.json["tables/combat"]
	for unit in combat.army.units:
		_army_hp.append(unit.hit_points)
		_army_force.append(unit.strength)
		_army_men.append(unit.men)
	for unit in combat.defence.units:
		_defence_hp.append(unit.hit_points)
		_defence_force.append(unit.strength)
	_shield = PackedInt32Array(combat.shield_repair_points.by_level)
	for building in ["tower", "mine", "laboratory", "factory"]:
		_building_hp.append(PackedInt32Array(combat.building_hit_points_by_level[building]))
	for key in combat.research_effort_by_level_minus_sector_level:
		if key != "source":
			_effort[int(key)] = int(combat.research_effort_by_level_minus_sector_level[key])
	for design in data.json["tables/recipes"].designs:
		_designs[["shield", "defence", "offence"].find(design.kind) * 10 + int(design.level) - 1] = design.ingredients.map(
			func(i): return [i.any_of.map(func(e): return ids[e]), int(i.amount * 2)])
	for info in island.sectors:
		var sector := Sector.new()
		sector.info = info
		sector.cell = int(info.cell)
		sector.level = epoch
		for resource in info.resources:
			var id: int = ids[resource.element]
			var left := int(resource.amount * 2)
			sector.deposits.append({"element": id, "left": left, "task": Task.new()})
			if _kinds[id] == "surface":
				sector.stock[id] += left   # 0x6D5A: lo de la superficie se puede gastar desde el principio
		sectors.append(sector)
		_by_cell[sector.cell] = sector
	var order := PROFILES.duplicate()
	for t in PROFILE_ORDER:
		if t != player:
			_profiles[t] = order.pop_front()
	_profiles[player] = order[0]


## Pone a un equipo en la isla con su torre (0x16450).
func settle(sector: Sector, team: int, men: int) -> void:
	alive |= 1 << team
	allies[team] = 1 << team
	sector.owner = team
	sector.people = men
	sector.free = men
	_built(sector, TOWER)


func team_men(team: int) -> int:
	return maxi(1, stored[team] / 10) if island.id == MEGALOMANIA else int(island.opponent_men)


func rivals_settle(teams: Array) -> void:
	for team in teams:
		var empty := sectors.filter(func(s): return s.owner == NONE)
		settle(empty[random(empty.size())], team, team_men(team))
	for team in 4:
		if random(100) < _profiles[team][P_WILLING]:
			_willing |= 1 << team


## El azar de la ROM (0x5ED0): de 0 a n - 1.
func random(n: int) -> int:
	n = maxi(n, 1)
	var odd := n % 2
	while true:
		rng = (rng * 0x805 + 0x3619) & 0xFFFF
		var value := rng % (n + odd)
		if value < n:
			return value
	return 0


static func pace(men: int) -> int:
	return men - men * men / 1996


static func total(army: PackedInt32Array) -> int:
	var sum := 0
	for n in army:
		sum += n
	return sum


static func empty_army() -> PackedInt32Array:
	return PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])


func at(cell: int) -> Sector:
	return _by_cell.get(cell)


func is_alive(team: int) -> bool:
	return alive >> team & 1


func allied(a: int, b: int) -> bool:   # también consigo mismo
	return a < 4 and b < 4 and allies[a] >> b & 1


func has_allies(team: int) -> bool:
	return allies[team] != 1 << team


func groups() -> int:
	var seen := {}
	for team in 4:
		if is_alive(team):
			seen[allies[team]] = true
	return seen.size()


func force(sector: Sector, team: int) -> int:
	var sum := 0
	for weapon in 11:
		sum += sector.armies[team][weapon] * _army_force[weapon]
	if sector.owner == team:
		for building in sector.defences:
			for level in building:
				if level >= 0:
					sum += _defence_force[level]
	return sum


func army_men(army: PackedInt32Array) -> int:
	var sum := 0
	for weapon in 11:
		sum += army[weapon] * _army_men[weapon]
	return sum


func men_of(weapon: int) -> int:
	return _army_men[weapon]


func max_hp(building: int, level: int) -> int:
	return _building_hp[building][level]


# ---------------------------------------------------------------- tiempo

## Avanza fotogramas de la ROM (60 por segundo).
func advance(frames: int) -> void:
	for i in frames:
		if state != State.PLAYING:
			return
		_frame += 1
		if _frame % TICK_FRAMES == 0:
			tick += 1
		if _frame % LOOP_FRAMES == 0:
			_loop()


func _loop() -> void:
	for sector in sectors:
		if sector.nuke > 0:
			_nuke_falls(sector)
	for team in range(3, -1, -1):
		_diplomacy(team)
	var sector: Sector = _by_cell.get(_turn)
	_turn = (_turn + 1) % 16
	_loops += 1
	if sector and not sector.destroyed:
		var dt := tick - sector.clock
		sector.clock = tick
		_review(sector)
		if sector.owner != NONE:
			_grow(sector, dt)
			_build(sector, dt)
			_extract(sector, dt)
			_research(sector, dt)
			_manufacture(sector, dt)
			_gather(sector, dt)
		_check_capture(sector)
		_capture(sector, dt)
		_fight(sector, dt)
		sector.ai_clock += dt
		if sector.ai_clock >= AI_TICKS:
			sector.ai_clock -= AI_TICKS
			_think(sector)
	_eliminate()


# ---------------------------------------------------------------- economía de un sector

func is_accessible(sector: Sector, deposit: Dictionary) -> bool:
	match _kinds[deposit.element]:
		"pit": return sector.level > 0
		"mine": return sector.has(MINE)
	return true


func needs_men(deposit: Dictionary) -> bool:
	return _kinds[deposit.element] != "surface"


## Medias unidades que enseña el HUD: lo de la superficie ya está en stock, pero se ve según se recoge (0x6E4A).
func shown_stock(sector: Sector, deposit: Dictionary) -> int:
	return maxi(0, sector.stock[deposit.element] - (0 if needs_men(deposit) else deposit.left))


## Ingredientes de un diseño: {effort, parts, exact}, o {} si no se puede (0xB8F4).
func plan(sector: Sector, kind: int, level: int) -> Dictionary:
	var left := sector.stock.duplicate()
	var missing := 0
	for ingredient in _designs[kind * 10 + level]:
		var options: Array = ingredient[0].filter(func(e): return left[e] >= ingredient[1])
		if options:
			left[options[random(options.size())]] -= ingredient[1]
		elif missing:
			return {}
		else:
			missing = ingredient[1]
	if missing:
		var options := range(20).filter(func(e): return left[e] >= missing)
		if options.is_empty():
			return {}
		left[options[random(options.size())]] -= missing
	var effort: int = _effort.get(level - sector.level, 0) * (2 if missing else 1)
	if effort == 0:
		return {}
	var parts := []
	for e in 20:
		if left[e] != sector.stock[e]:
			parts.append([e, sector.stock[e] - left[e]])
	return {"effort": effort, "parts": parts, "exact": missing == 0}


func is_designed(sector: Sector, kind: int, level: int) -> bool:
	return sector.recipes.has(kind * 10 + level)


func _affordable(sector: Sector, kind: int, level: int) -> int:
	var units := MAX_STOCK
	for part in sector.recipes[kind * 10 + level]:
		units = mini(units, sector.stock[part[0]] / part[1])
	return units


func _spend(sector: Sector, kind: int, level: int, units: int) -> void:
	for part in sector.recipes[kind * 10 + level]:
		sector.stock[part[0]] -= part[1] * units


## Armas disponibles, contando las que se harían a mano (0x6FCE).
func available(sector: Sector, kind: int, level: int) -> int:
	var units := sector.arms[kind][level]
	if level < HAND_MADE and is_designed(sector, kind, level):
		units += _affordable(sector, kind, level)
	return units


func take(sector: Sector, kind: int, level: int, units: int) -> int:   # 0x70F0
	var ready := mini(units, sector.arms[kind][level])
	sector.arms[kind][level] -= ready
	if ready < units and level < HAND_MADE and is_designed(sector, kind, level):
		var made := mini(units - ready, _affordable(sector, kind, level))
		_spend(sector, kind, level, made)
		ready += made
	return ready


## Devuelve armas al almacén; las hechas a mano vuelven a ser material (0x703A).
func give_back(sector: Sector, kind: int, level: int, units: int) -> void:
	if level < HAND_MADE and is_designed(sector, kind, level):
		_spend(sector, kind, level, -units)
	else:
		_store(sector, kind, level, units)


func _store(sector: Sector, kind: int, level: int, units: int) -> void:
	sector.arms[kind][level] = mini(MAX_STOCK, sector.arms[kind][level] + units)


func _review(sector: Sector) -> void:   # 0xB7CA, 0xB842
	for kind in 3:
		sector.designable[kind] = 0
		sector.makeable[kind] = 0
		for level in range(epoch, top + 1):
			if is_designed(sector, kind, level):
				if level >= HAND_MADE and sector.has(FACTORY) and _affordable(sector, kind, level) > 0:
					sector.makeable[kind] |= 1 << level
			elif (level < LAB_LEVEL or sector.has(LAB)) and plan(sector, kind, level):
				sector.designable[kind] |= 1 << level


func _run(task: Task, dt: int, need: int) -> bool:
	task.done += dt * pace(task.men)
	return task.men > 0 and task.done >= need


func _grow(sector: Sector, dt: int) -> void:   # 0xAFA8
	if sector.free + 1 < IDLE_LIMIT:
		sector.birth += dt * pace(sector.free + 1)
	while sector.birth >= BIRTH:
		sector.birth -= BIRTH
		if sector.people < MAX_PEOPLE:
			sector.people += 1
			sector.free += 1


func _build(sector: Sector, dt: int) -> void:   # 0xB004
	for building in [MINE, LAB, FACTORY]:
		var task := sector.works[building]
		if _run(task, dt, BUILD):
			_dismiss(sector, task)
			task.done = 0
			_built(sector, building)


func _built(sector: Sector, building: int) -> void:   # 0xD852
	sector.hp[building] = max_hp(building, sector.level)
	sector.defences[building].fill(-1)
	events.append({"what": "built", "sector": sector, "team": sector.owner, "building": building})


func _extract(sector: Sector, dt: int) -> void:   # 0xB214
	for deposit in sector.deposits:
		var task: Task = deposit.task
		if needs_men(deposit) and task.men > 0 and deposit.left > 0:
			task.done += dt * pace(task.men)
			while task.done >= EXTRACT and deposit.left > 0:
				task.done -= EXTRACT
				sector.stock[deposit.element] += 1
				deposit.left -= 1
			if deposit.left == 0:
				task.done = 0
				_dismiss(sector, task)
				events.append({"what": "exhausted", "sector": sector, "team": sector.owner})


func _gather(sector: Sector, dt: int) -> void:   # 0xB642, 0x6DB2: ritmo fijo según lo que ya se ve
	for deposit in sector.deposits:
		if needs_men(deposit) or deposit.left == 0:
			continue
		var seen: int = sector.stock[deposit.element] - deposit.left
		if seen < 0:
			deposit.left += seen
			seen = 0
		var speed := pace(800) if seen <= 20 else (pace(130) if seen <= 40 else 0)
		deposit.task.done += dt * speed
		while speed and deposit.task.done >= GATHER and deposit.left > 0:
			deposit.task.done -= GATHER
			deposit.left -= 1


func _research(sector: Sector, dt: int) -> void:   # 0xB2DA
	if sector.design.is_empty() or not _run(sector.research, dt, RESEARCH * sector.effort):
		return
	var level: int = sector.design[1]
	var id: int = sector.design[0] * 10 + level
	if not sector.credited.has(id):
		sector.credited[id] = true
		sector.points += DESIGN_POINTS[maxi(0, level - sector.level + 1)]
	sector.recipes[id] = sector.design[2]
	_dismiss(sector, sector.research)
	sector.research.done = 0
	events.append({"what": "designed", "sector": sector, "team": sector.owner, "kind": sector.design[0], "level": level, "exact": sector.design[3]})
	sector.design = []
	while sector.level != top and sector.level != LAST_LEVEL and not sector.maxed and sector.points >= LEVEL_POINTS:
		sector.points -= LEVEL_POINTS
		if sector.level == 8:
			sector.maxed = true   # 0xCD8A
			break
		sector.level += 1
		for building in 4:
			if sector.has(building):
				sector.hp[building] = sector.hp[building] * max_hp(building, sector.level) / max_hp(building, sector.level - 1)
		events.append({"what": "advanced", "sector": sector, "team": sector.owner})


func _manufacture(sector: Sector, dt: int) -> void:   # 0xB482
	if sector.product.is_empty():
		return
	var kind: int = sector.product[0]
	var level: int = sector.product[1]
	if sector.waiting:
		sector.waiting = not sector.makeable[kind] >> level & 1
		return
	if sector.making.men == 0:
		return
	if sector.making.done == 0 and not _pay_unit(sector, kind, level):
		_stop_making(sector)
		return
	sector.making.done += dt * pace(sector.making.men)
	while sector.making.done >= make_need(sector, level):
		sector.making.done += 1 - make_need(sector, level)   # nunca 0, que significa material sin pagar
		_store(sector, kind, level, 1)
		if sector.quantity > 0:
			sector.quantity -= 1
			if sector.quantity == 0:
				_finish_making(sector)
				return
		if not _pay_unit(sector, kind, level):
			_stop_making(sector)
			return


func make_need(sector: Sector, level: int) -> int:   # 0xAD0C, coste 0xA8BE
	return MANUFACTURE * maxi(1, level - sector.level + 1)


func _pay_unit(sector: Sector, kind: int, level: int) -> bool:
	if _affordable(sector, kind, level) == 0:
		return false
	_spend(sector, kind, level, 1)
	return true


func _stop_making(sector: Sector) -> void:
	if sector.owner != player:
		_finish_making(sector)
		return
	sector.waiting = true
	sector.making.done = 0
	_dismiss(sector, sector.making)
	events.append({"what": "stopped", "sector": sector, "team": sector.owner})


func _finish_making(sector: Sector) -> void:
	events.append({"what": "made", "sector": sector, "team": sector.owner, "kind": sector.product[0], "level": sector.product[1]})
	_dismiss(sector, sector.making)
	sector.making.done = 0
	sector.product = []
	sector.waiting = false


# ---------------------------------------------------------------- órdenes

func _dismiss(sector: Sector, task: Task) -> void:
	sector.free += task.men
	task.men = 0


## Cambia los hombres de una tarea, sin pasar de los que hay libres. Devuelve los que quedan en ella.
func employ(sector: Sector, task: Task, men: int) -> int:
	men = clampi(men, 0, sector.free + task.men)
	sector.free += task.men - men
	task.men = men
	return men


func can_build(sector: Sector, building: int) -> bool:
	return building != TOWER and not sector.has(building) and sector.level >= UNLOCK[building] and island.id != MEGALOMANIA


func start_design(sector: Sector, kind: int, level: int) -> bool:   # 0xAEB0
	if sector.design and sector.design[0] == kind and sector.design[1] == level:
		return true
	var made := plan(sector, kind, level)
	if made.is_empty() or is_designed(sector, kind, level) or (level >= LAB_LEVEL and not sector.has(LAB)):
		return false
	sector.effort = made.effort
	sector.research.done = 0
	sector.design = [kind, level, made.parts, made.exact]
	return true


func start_making(sector: Sector, kind: int, level: int, quantity: int) -> bool:   # 0xAF44
	if level < HAND_MADE or not is_designed(sector, kind, level) or not sector.has(FACTORY):
		return false
	if sector.product != [kind, level]:
		sector.product = [kind, level]
		sector.waiting = false
		sector.making.done = 0
	sector.quantity = quantity
	return true


func forget(sector: Sector, kind: int, level: int) -> void:   # 0x72E4
	if sector.product == [kind, level]:
		_finish_making(sector)
	sector.recipes.erase(kind * 10 + level)


## Ticks que faltan para acabar una tarea, o -1 si nadie trabaja en ella.
func remaining(task: Task, need: int) -> int:
	return -1 if task.men == 0 else ceili(float(maxi(0, need - task.done)) / pace(task.men))


func place_defence(sector: Sector, building: int, slot: int, level: int) -> bool:   # 0xD926
	if not sector.has(building) or sector.free < 1 or take(sector, DEFENCE, level, 1) == 0:
		return false
	remove_defence(sector, building, slot)
	sector.defences[building][slot] = level
	sector.defence_hp[building][slot] = _defence_hp[level]
	sector.free -= 1
	return true


func remove_defence(sector: Sector, building: int, slot: int) -> void:   # 0xD17E
	var level: int = sector.defences[building][slot]
	if level >= 0:
		sector.defences[building][slot] = -1
		_store(sector, DEFENCE, level, 1)
		sector.free += 1


func repair(sector: Sector, building: int, level: int) -> bool:   # 0xD8CE
	var full := max_hp(building, sector.level)
	if not sector.has(building) or sector.hp[building] >= full or take(sector, SHIELD, level, 1) == 0:
		return false
	sector.hp[building] = mini(full, sector.hp[building] + _shield[level])
	return true


## Saca un arma (o un hombre sin armar) del sector para el ejército que se está formando.
func arm(sector: Sector, army: PackedInt32Array, weapon: int) -> bool:
	if sector.free < _army_men[weapon] or total(army) >= MAX_ARMY or (army[NUKE] and weapon != NUKE):
		return false
	if weapon == NUKE and total(army):
		return false
	if weapon != UNARMED and take(sector, OFFENCE, weapon, 1) == 0:
		return false
	army[weapon] += 1
	sector.free -= _army_men[weapon]
	sector.people -= _army_men[weapon]
	return true


func disarm(sector: Sector, army: PackedInt32Array) -> void:   # 0xD512
	for weapon in 10:
		if army[weapon]:
			give_back(sector, OFFENCE, weapon, army[weapon])
	var men := mini(army_men(army), MAX_PEOPLE - sector.people)
	sector.people += men
	sector.free += men
	army.fill(0)


## Sectores a los que se llega por tierra: contiguos a una cadena propia o aliada (0x6EAA).
func reachable(from: Sector, team: int) -> Dictionary:
	var reached := {from: true}
	var edge: Array[Sector] = [from]
	while edge:
		var sector: Sector = edge.pop_back()
		for step in [-4, 4, -1, 1]:
			var next: Sector = _by_cell.get(sector.cell + step)
			if next == null or next.destroyed or reached.has(next) or (absi(step) == 1 and next.cell / 4 != sector.cell / 4):
				continue
			reached[next] = true
			if _is_friendly(next, team):
				edge.append(next)
	return reached


func _is_friendly(sector: Sector, team: int) -> bool:   # 0xC9A6
	if sector.owner != NONE:
		return allied(sector.owner, team)
	var ally := false
	for other in 4:
		if is_alive(other) and sector.size(other):
			if not allied(other, team):
				return false
			ally = true
	return ally


func has_enemies(sector: Sector, team: int) -> bool:   # 0xC93C
	if sector.owner != NONE and not allied(sector.owner, team):
		return true
	return _enemy_army(sector, team)


func _enemy_army(sector: Sector, team: int) -> bool:   # 0xD4C2
	for other in 4:
		if is_alive(other) and sector.size(other) and not allied(other, team):
			return true
	return false


## Mueve el ejército entero de un equipo; si por tierra no se llega, solo van los que vuelan (0x13F84).
func march(from: Sector, to: Sector, team: int) -> bool:
	if to == from or to.destroyed:
		return false
	var army := from.armies[team].duplicate()
	if not reachable(from, team).has(to):
		for weapon in 11:
			if weapon < FIRST_FLYER or weapon == UNARMED:
				army[weapon] = 0
	if total(army) == 0:
		return false
	for weapon in 11:
		from.armies[team][weapon] -= army[weapon]
	events.append({"what": "left", "sector": from, "team": team})
	if has_enemies(from, team):
		_retreat(army, team)
	var rest := join(to, team, army, from)
	if total(rest):
		join(from, team, rest, from)
	_check_capture(from)
	return true


func _retreat(army: PackedInt32Array, team: int) -> void:   # 0xC0FE
	var percent := 10 + random(41) if team == player else 5 + random(6)
	for weapon in 11:
		if army[weapon]:
			army[weapon] -= maxi(1, army[weapon] * percent / 100)


func withdraw(sector: Sector, team: int) -> PackedInt32Array:   # 0xD714
	var army := sector.armies[team].duplicate()
	if total(army):
		events.append({"what": "left", "sector": sector, "team": team})
	sector.armies[team].fill(0)
	sector.front[team].fill(0)
	return army


func recall(sector: Sector) -> void:   # el ejército vuelve a la torre
	if sector.owner == player and sector.size(player):
		disarm(sector, withdraw(sector, player))


## Añade un ejército a un sector y devuelve lo que no cabe (0xD576).
func join(sector: Sector, team: int, army: PackedInt32Array, from: Sector = null) -> PackedInt32Array:
	var rest := army.duplicate()
	if sector.destroyed:
		return rest
	if army[NUKE]:
		if sector.nuke == 0:
			sector.nuke = 100 + random(40)
			sector.nuke_from = from
			sector.nuke_team = team
			rest.fill(0)
			events.append({"what": "nuke", "sector": sector, "team": team})
		return rest
	var size := sector.size(team)
	var calm := not _enemy_army(sector, player)
	for weapon in [9, 7, 6, 5, 4, 3, 2, 1, 0, UNARMED]:
		var units := mini(rest[weapon], MAX_ARMY - size)
		if units > 0:
			if sector.armies[team][weapon] == 0:
				sector.front[team][weapon] = _army_hp[weapon]
			sector.armies[team][weapon] += units
			rest[weapon] -= units
			size += units
	if total(rest) < total(army):
		events.append({"what": "arrived", "sector": sector, "team": team})
	if sector.owner == player and team != player and not allied(team, player):
		events.append({"what": "attack", "sector": sector, "team": team, "first": calm})
	_check_capture(sector)
	return rest


## Clausura un sector en su último nivel y guarda a su gente para la última isla (0xCE3E).
func can_close(sector: Sector) -> bool:   # 0xD2B8
	if island.id == MEGALOMANIA or sector.owner == NONE or not sector.maxed:
		return false
	var owned := 0
	var elsewhere := false
	for other in sectors:
		if other.closed and other.former == sector.owner:
			return false
		if other.owner == sector.owner:
			owned += 1
		elsewhere = elsewhere or other.size(sector.owner) > 0
	return owned > 1 or elsewhere


func close(sector: Sector) -> bool:
	if not can_close(sector):
		return false
	_release(sector)
	_remove_defences(sector)
	for building in [MINE, LAB, FACTORY]:
		if sector.has(building):
			_demolish(sector, building)
	stored[sector.owner] += clampi(sector.free + 1, 1 if sector.owner == player else 100, 500)
	sector.closed = true
	sector.former = sector.owner
	sector.owner = NONE
	sector.level = LAST_LEVEL
	events.append({"what": "closed", "sector": sector, "team": sector.former})
	return true


func _release(sector: Sector) -> void:   # 0xCEDC: todos los trabajadores quedan libres
	_dismiss(sector, sector.research)
	_dismiss(sector, sector.making)
	for deposit in sector.deposits:
		_dismiss(sector, deposit.task)
	for task in sector.works:
		_dismiss(sector, task)


func _remove_defences(sector: Sector) -> void:   # 0xD1FC
	for building in 4:
		for slot in SLOTS[building]:
			remove_defence(sector, building, slot)


# ---------------------------------------------------------------- captura y combate

func _check_capture(sector: Sector) -> void:   # 0xB086
	if sector.owner != NONE or sector.has(TOWER) or sector.closed:
		return
	var team := -1
	for other in 4:
		if is_alive(other) and sector.size(other):
			if team != -1:
				team = -1
				break
			team = other
	if team == -1 or has_allies(team):   # los aliados no pueden quedarse un sector
		if sector.capturer != -1:
			sector.captures[sector.capturer].men = 0
			sector.capturer = -1
		return
	sector.capturer = team
	sector.captures[team].men = army_men(sector.armies[team])


func _capture(sector: Sector, dt: int) -> void:   # 0xB138, 0xCA92
	if sector.capturer == -1 or not _run(sector.captures[sector.capturer], dt, CAPTURE):
		return
	var team := sector.capturer
	sector.capturer = -1
	for task in sector.captures:
		task.men = 0
		task.done = 0
	sector.owner = team
	_built(sector, TOWER)
	disarm(sector, withdraw(sector, team))
	if sector.free:
		sector.free -= 1
		sector.people -= 1
	events.append({"what": "captured", "sector": sector, "team": team})


func is_contested(sector: Sector) -> bool:
	for team in 4:
		if is_alive(team) and sector.size(team) and has_enemies(sector, team):
			return true
	return false


static func percent_up(value: int, percent: int) -> int:
	return (value * percent + 99) / 100


func _fight(sector: Sector, dt: int) -> void:   # 0xC3D0
	for team in range(3, -1, -1):
		if not is_alive(team):
			continue
		var damage := percent_up(force(sector, team), dt)
		if damage == 0:
			continue
		if team == sector.owner:
			_hit_troops(sector, damage, team)
			continue
		var bare := percent_up(sector.armies[team][UNARMED], dt)
		var part := percent_up(damage, 25 + random(75))
		var rest := _hit_troops(sector, part, team) + damage - part
		part = percent_up(rest, 25 + random(75))
		rest = _hit_defences(sector, part, team) + rest - part
		if island.id != MEGALOMANIA:   # sin armas no se derriba un edificio
			rest -= bare - (damage - rest) * bare / damage
		_hit_buildings(sector, rest, team)
	_check_capture(sector)


func _hit_troops(sector: Sector, damage: int, team: int) -> int:   # 0xC59A
	while damage > 0:
		var targets := range(3, -1, -1).filter(func(t): return is_alive(t) and not allied(team, t) and sector.size(t) > 0)
		if targets.is_empty():
			return damage
		var target: int = targets[random(targets.size())]
		var weapons := [UNARMED] + range(epoch, top + 1)
		weapons = weapons.filter(func(w): return sector.armies[target][w] > 0)
		if weapons.is_empty():
			return damage
		var weapon: int = weapons[random(weapons.size())]
		if damage < sector.front[target][weapon]:
			sector.front[target][weapon] -= damage
			return 0
		damage -= sector.front[target][weapon]
		sector.front[target][weapon] = _army_hp[weapon]
		sector.armies[target][weapon] -= 1
		events.append({"what": "killed", "sector": sector, "team": target, "weapon": weapon})
	return 0


func _hit_defences(sector: Sector, damage: int, team: int) -> int:   # 0xC6DA
	if sector.closed or allied(sector.owner, team):
		return damage
	while damage > 0:
		var slots := []
		for building in 4:
			for slot in SLOTS[building]:
				if sector.has(building) and sector.defences[building][slot] >= 0:
					slots.append([building, slot])
		if slots.is_empty():
			return damage
		var hit: Array = slots[random(slots.size())]
		if damage < sector.defence_hp[hit[0]][hit[1]]:
			sector.defence_hp[hit[0]][hit[1]] -= damage
			return 0
		damage -= sector.defence_hp[hit[0]][hit[1]]
		_lose_defence(sector, hit[0], hit[1])
	return 0


func _lose_defence(sector: Sector, building: int, slot: int) -> void:   # 0xD116: su hombre muere con ella
	events.append({"what": "disarmed", "sector": sector, "team": sector.owner, "level": sector.defences[building][slot]})
	sector.defences[building][slot] = -1
	sector.people -= 1


func _hit_buildings(sector: Sector, damage: int, team: int) -> void:   # 0xC79C
	while damage > 0 and sector.has(TOWER) and not sector.closed and not allied(sector.owner, team):
		var standing := range(4).filter(func(b): return sector.has(b))
		var building: int = standing[random(standing.size())]
		if damage < sector.hp[building]:
			var full := max_hp(building, sector.level)
			var before := sector.hp[building] * 100 / full
			sector.hp[building] -= damage
			if building == TOWER and before >= 20 and sector.hp[building] * 100 / full < 20:
				events.append({"what": "critical", "sector": sector, "team": sector.owner})
			return
		damage -= sector.hp[building]
		if building != TOWER:
			_demolish(sector, building, team)
			continue
		if sector.owner != player and close(sector):
			return
		_demolish(sector, TOWER, team)
		_collapse(sector)
		return


func _demolish(sector: Sector, building: int, by := NONE) -> void:   # 0xCF94: quien trabaja dentro muere
	for slot in SLOTS[building]:
		if sector.defences[building][slot] >= 0:
			_lose_defence(sector, building, slot)
	if building == LAB and sector.design and sector.design[1] >= LAB_LEVEL:
		_lose_workers(sector, sector.research)
		sector.design = []
	if building == FACTORY and sector.product:
		_lose_workers(sector, sector.making)
		sector.product = []
		sector.waiting = false
	if building == MINE:
		for deposit in sector.deposits:
			if _kinds[deposit.element] == "mine":
				_lose_workers(sector, deposit.task)
	sector.hp[building] = -1
	events.append({"what": "destroyed", "sector": sector, "team": sector.owner, "building": building, "by": by})


func _lose_workers(sector: Sector, task: Task) -> void:
	sector.people -= task.men
	task.men = 0
	task.done = 0


## Cae la torre: se pierden la gente libre, los diseños y las existencias, y el sector queda sin dueño (0xCAD6, 0xCC10).
func _collapse(sector: Sector) -> void:
	sector.people -= sector.free
	sector.free = 0
	sector.recipes.clear()
	for e in 20:
		if _kinds[e] != "surface":
			sector.stock[e] = 0
	for kind in 3:
		sector.arms[kind].fill(0)
	_release(sector)
	sector.design = []
	sector.product = []
	sector.waiting = false
	_remove_defences(sector)
	var helped := range(4).filter(func(t): return allied(sector.owner, t) and sector.size(t) > 0)
	var troops := 0
	for team in helped:
		troops += sector.size(team)
	var men := sector.free
	for team in helped:   # los que estaban trabajando se unen, sin armas, al ejército propio o aliado
		var army := empty_army()
		army[UNARMED] = mini(men * sector.size(team) / troops, MAX_ARMY - sector.size(team))
		sector.free -= army[UNARMED]
		sector.people -= army[UNARMED]
		join(sector, team, army)
	sector.owner = NONE
	# shortcut: 0xCAD6 deja en pie los demás edificios y la gente que sobra; aquí también, para quien capture el sector.


func _nuke_falls(sector: Sector) -> void:   # 0xC1C2
	var before := sector.nuke
	sector.nuke = maxi(0, sector.nuke - NUKE_STEP)
	if sector.owner != NONE:
		if before > 0x3C and sector.nuke <= 0x3C and sector.nuke_from and _use_nuke_defence(sector, true):
			var army := empty_army()
			army[NUKE] = 1
			join(sector.nuke_from, sector.owner, army)
		if before >= 0x1A and sector.nuke <= 0x19 and _use_nuke_defence(sector, true):
			sector.nuke = 0
			events.append({"what": "intercepted", "sector": sector, "team": sector.nuke_team})
			return
	if sector.nuke == 0:
		_annihilate(sector)


func _use_nuke_defence(sector: Sector, spend: bool) -> bool:   # 0xD78E, 0xD0D4: aquí el hombre se salva
	for building in 4:
		var slot: int = sector.defences[building].find(NUKE)
		if sector.has(building) and slot >= 0:
			if spend:
				sector.defences[building][slot] = -1
				sector.free += 1
			return true
	return false


func _annihilate(sector: Sector) -> void:   # 0xCC72
	for team in 4:
		withdraw(sector, team)
	for building in [MINE, LAB, FACTORY]:
		if sector.has(building):
			_demolish(sector, building)
	if sector.closed or (sector.owner != player and close(sector)):
		return
	if sector.has(TOWER):
		_demolish(sector, TOWER)
	sector.destroyed = true
	events.append({"what": "annihilated", "sector": sector, "team": sector.owner, "by": sector.nuke_team})
	sector.owner = NONE


func _eliminate() -> void:   # 0xA8DC
	for team in 4:
		if is_alive(team) and not sectors.any(func(s): return s.owner == team or s.size(team) > 0):
			alive &= ~(1 << team)
			for other in 4:
				allies[other] &= ~(1 << team)
			allies[team] = 0
			events.append({"what": "eliminated", "team": team})
			if groups() == 1:   # si solo quedan aliados, la alianza se rompe (0x6634)
				for other in 4:
					allies[other] = 1 << other if is_alive(other) else 0
	if not is_alive(player):
		state = State.LOST
	elif _loops > 4 and alive == 1 << player and not sectors.any(func(s): return s.nuke > 0):
		state = State.WON


# ---------------------------------------------------------------- alianzas

func break_alliance(team: int) -> void:   # 0x6592
	for other in 4:
		allies[other] &= ~(1 << team)
	allies[team] = 1 << team


func propose(from: int, to: int) -> bool:
	if proposal or from == to or allied(from, to) or groups() <= 2 or not is_alive(to):
		return false
	proposal = {"from": from, "to": to, "pending": (allies[from] | allies[to]) & alive & ~(1 << from)}
	if from == player:
		events.append({"what": "proposed", "team": to})
	return true


func answer(accepted: bool) -> void:
	if proposal and proposal.pending == 1 << player:
		_reply(player, accepted)


func _reply(team: int, accepted: bool) -> void:
	if not accepted:
		if proposal.from == player:
			events.append({"what": "refused", "team": team})
		proposal = {}
		return
	proposal.pending &= ~(1 << team)
	if proposal.pending == 0:
		if groups() > 2:
			var joined: int = allies[proposal.from] | allies[proposal.to]
			for other in 4:
				if joined >> other & 1:
					allies[other] = joined
			_willing &= ~joined
			events.append({"what": "allied", "team": proposal.from, "other": proposal.to})
			for sector in sectors:
				_check_capture(sector)
		proposal = {}


func _diplomacy(team: int) -> void:   # 0x884E
	var profile: Array = _profiles[team]
	if tick - _asked[team] >= profile[P_PERIOD] * 10:
		_asked[team] += profile[P_PERIOD] * 10
		_willing = _willing & ~(1 << team) | int(random(100) < profile[P_WILLING]) << team
		if not proposal and is_alive(team) and (autoplay or team != player):
			var broken := 0
			if random(100) < profile[P_BREAK] and has_allies(team):
				broken = allies[team]
				break_alliance(team)
			if random(100) < profile[P_PROPOSE] and not allied(team, player):
				var others := range(3, -1, -1).filter(func(t): return t != team and is_alive(t) and not allied(team, t) and not has_allies(t))
				if others:
					var other: int = others[random(others.size())]
					if not broken >> other & 1:
						propose(team, other)
		return
	if not proposal:
		return
	if not is_alive(proposal.from) or not is_alive(proposal.to):
		proposal = {}
	elif proposal.pending >> team & 1 and (autoplay or team != player):
		_reply(team, not has_allies(team) and _willing >> team & 1)


# ---------------------------------------------------------------- rivales

func _think(sector: Sector) -> void:   # 0x80E8
	var moved := false
	if _pause_moves:
		_pause_moves -= 1
	else:
		moved = _move_visitors(sector)
	if sector.owner == NONE or sector.closed or (sector.owner == player and not autoplay):
		return
	var profile: Array = _profiles[sector.owner]
	_release(sector)
	_place_defences(sector)
	if not moved:
		if not (_last_stand(sector) or _defend(sector, profile) or _outmatched(sector, profile) or _attack(sector, profile)):
			_return_some(sector, profile)
	_repair(sector, profile)
	_forget_useless(sector)
	_assign_work(sector, profile)


func _is_critical(sector: Sector) -> bool:   # 0x8546: torre por debajo del 15 % con enemigos dentro
	return sector.owner != NONE and not sector.maxed and sector.hp[TOWER] * 100 / max_hp(TOWER, sector.level) < 15 \
			and _enemy_army(sector, sector.owner)


## Fuerza [propia y aliada, enemiga] en un sector (0x8802).
func balance(sector: Sector, team: int) -> Array[int]:
	var sides: Array[int] = [0, 0]
	for other in 4:
		if is_alive(other):
			sides[0 if allied(team, other) else 1] += force(sector, other)
	return sides


func _between(profile: Array, low: int) -> int:
	return profile[low] + random(profile[low + 1] - profile[low] + 1)


## Objetivo al azar entre los sectores que se pueden atacar (0xCA1C); con `home`, también los propios.
func _pick_target(from: Sector, team: int, by_land: bool, home: bool) -> Sector:
	var reached := reachable(from, team)
	var targets := sectors.filter(func(s): return s != from and not s.destroyed and not s.closed and (not by_land or reached.has(s)) \
			and ((home and s.owner == team) or not _is_friendly(s, team) or _enemy_army(s, team)))
	return targets[random(targets.size())] if targets else null


func _move_visitors(sector: Sector) -> bool:   # 0x9048
	var teams := range(3, -1, -1).filter(func(t): return is_alive(t) and sector.size(t) > 0)
	if teams.is_empty():
		return false
	var team: int = teams[random(teams.size())]
	if team == player and not autoplay:
		return false
	var bare := sector.armies[team][UNARMED] == sector.size(team)
	if team == sector.owner:
		if not _is_critical(sector):
			return false
	elif not (sector.owner == NONE or allied(sector.owner, team) \
			or (island.id != MEGALOMANIA and bare and balance(sector, team)[1] == 0)) or _enemy_army(sector, team):
		return false
	var profile: Array = _profiles[team]
	if random(100) >= profile[P_MOVE]:
		return false
	var walks := range(FIRST_FLYER).any(func(w): return sector.armies[team][w] > 0) or sector.armies[team][UNARMED] > 0
	var target := _pick_target(sector, team, walks, true)
	if target == null:
		return false
	var sides := balance(target, team)
	var percent := _between(profile, P_MOVE_MIN)
	if sides[1]:
		var need := percent_up(sides[1], percent)
		if sides[0] >= need or (sides[0] + force(sector, team) < need and target.owner != team):
			return false
	elif bare and island.id != MEGALOMANIA and target.owner != NONE and not allied(target.owner, team):
		return false
	march(sector, target, team)
	_pause_moves = 3
	return true


func _last_stand(sector: Sector) -> bool:   # 0x8DDC, 0x8466
	if not _is_critical(sector):
		return false
	var army := empty_army()
	for weapon in range(top, epoch - 1, -1) + [UNARMED]:
		if weapon == NUKE:
			continue
		var units := mini(sector.free / _army_men[weapon], MAX_ARMY - total(army))
		if weapon != UNARMED:
			units = take(sector, OFFENCE, weapon, units)
		army[weapon] += units
		sector.free -= units * _army_men[weapon]
		sector.people -= units * _army_men[weapon]
	if total(army) == 0:
		return false
	join(sector, sector.owner, army)
	return true


## Reúne un ejército con esa fuerza y esos hombres como mínimo, o ninguno (0x8210). `weakest` es UNARMED si valen desarmados.
func _muster(sector: Sector, strength: int, men: int, weakest: int, nuke: bool) -> PackedInt32Array:
	var army := empty_army()
	var use_nuke := nuke and sector.arms[OFFENCE][9] == 0 and sector.arms[OFFENCE][NUKE] > 0
	if not use_nuke and men <= sector.free:
		var bare := weakest == UNARMED
		var used := 0
		var weapon := 9
		var lowest := 0 if bare else weakest
		var ok := true
		while ok and strength > 0 and weapon >= lowest:
			if weapon != NUKE:
				var units := ceili(float(strength) / _army_force[weapon])
				ok = total(army) + units <= MAX_ARMY
				if ok:
					units = take(sector, OFFENCE, weapon, units)
					army[weapon] += units
					used += units * _army_men[weapon]
					strength -= units * _army_force[weapon]
					ok = used <= sector.free
			if strength > 0:
				weapon -= 1
		if ok and strength > 0:
			ok = bare and total(army) + strength <= MAX_ARMY and used + strength <= sector.free
			if ok:
				army[UNARMED] += strength
				used += strength
		while ok and used < men and weapon >= lowest:
			if weapon != NUKE:
				var units := ceili(float(men - used) / _army_men[weapon])
				if total(army) + units > MAX_ARMY:
					break
				units = take(sector, OFFENCE, weapon, units)
				army[weapon] += units
				used += units * _army_men[weapon]
				ok = used <= sector.free
			weapon -= 1
		if ok and used < men and total(army) + men - used <= MAX_ARMY:
			ok = bare
			if ok:
				army[UNARMED] += men - used
				used = men
		if ok and used <= sector.free and total(army):
			sector.free -= used
			sector.people -= used
			return army
		for w in 10:
			if army[w]:
				give_back(sector, OFFENCE, w, army[w])
		army.fill(0)
	if nuke and take(sector, OFFENCE, NUKE, 1):
		army[NUKE] = 1
	return army


func _defend(sector: Sector, profile: Array) -> bool:   # 0x8E26
	if random(100) >= profile[P_DEFEND]:
		return false
	var sides := balance(sector, sector.owner)
	var need := percent_up(sides[1], _between(profile, P_DEFEND_MIN))
	if sides[0] >= need:
		return false
	var army := _muster(sector, need - sides[0], 0, UNARMED, false)
	if total(army) == 0:
		army = _muster(sector, percent_up(sides[1], profile[P_DEFEND_MIN]) - sides[0], 0, UNARMED, false)
	if total(army) == 0:
		return false
	join(sector, sector.owner, army)
	return true


func _outmatched(sector: Sector, profile: Array) -> bool:   # 0x93C6
	if _is_critical(sector) or sector.size(sector.owner) == 0:
		return false
	var sides := balance(sector, sector.owner)
	if sides[0] >= percent_up(sides[1], profile[P_DEFEND_MIN] * 75 / 100):
		return false
	disarm(sector, withdraw(sector, sector.owner))
	return true


func _attack(sector: Sector, profile: Array) -> bool:   # 0x8ED6: primero a cualquier sector, luego por tierra
	if random(100) >= profile[P_ATTACK]:
		return false
	var team := sector.owner
	for by_land in [false, true]:
		var target := _pick_target(sector, team, by_land, false)
		if target == null:
			continue
		var sides := balance(target, team)
		var need := percent_up(sides[1], _between(profile, P_ATTACK_MIN)) if sides[0] or sides[1] else 1
		if sides[0] >= need:
			continue
		var weakest := FIRST_FLYER
		var men := _between(profile, P_MEN_MIN)
		if reachable(sector, team).has(target):
			weakest = UNARMED if target.owner == NONE or island.id == MEGALOMANIA or sides[1] else 0
			if sector.free >= 100:
				men = men * sector.free / 100
		else:
			men /= 2
		var army := _muster(sector, need - sides[0], men, weakest, not allied(target.owner, team))
		if total(army):
			disarm(sector, join(target, team, army, sector))
			return true
	return false


func _return_some(sector: Sector, profile: Array) -> void:   # 0x92D0
	var size := sector.size(sector.owner)
	if size == 0 or _enemy_army(sector, sector.owner):
		return
	var units := maxi(1, size * profile[P_RETURN] / 100)
	var army := empty_army()
	for weapon in range(UNARMED, -1, -1):
		var some := mini(units, sector.armies[sector.owner][weapon])
		sector.armies[sector.owner][weapon] -= some
		army[weapon] = some
		units -= some
	disarm(sector, army)


func _place_defences(sector: Sector) -> void:   # 0x943E: una por turno, en un hueco al azar
	var standing := range(3, -1, -1).filter(func(b): return sector.has(b))
	if standing.is_empty() or sector.free < 1:
		return
	var building: int = standing[random(standing.size())]
	var slot := random(SLOTS[building])
	var now: int = sector.defences[building][slot]
	if now == NUKE:
		return
	var nukes := 0
	for slots in sector.defences:
		nukes += slots.count(NUKE)
	if nukes < 2 and available(sector, DEFENCE, NUKE):
		place_defence(sector, building, slot, NUKE)
		return
	for level in range(top, epoch - 1, -1):
		if level != NUKE and available(sector, DEFENCE, level):
			if level > now:
				place_defence(sector, building, slot, level)
			return


func _repair(sector: Sector, profile: Array) -> void:   # 0x959E
	var damaged := range(3, -1, -1).filter(func(b): return sector.has(b) \
			and sector.hp[b] < max_hp(b, sector.level) * profile[P_REPAIR + b] / 100)
	if damaged.is_empty():
		return
	var building: int = damaged[random(damaged.size())]
	var goal: int = max_hp(building, sector.level) * profile[P_REPAIR + building] / 100
	for level in range(9, -1, -1):
		while sector.hp[building] < goal and repair(sector, building, level):
			pass


func _forget_useless(sector: Sector) -> void:   # 0x966A: descarta un diseño cuyo material se ha agotado
	var kind := random(3)
	var level := epoch + random(top - epoch + 1)
	if not is_designed(sector, kind, level) or _affordable(sector, kind, level):
		return
	for part in sector.recipes[kind * 10 + level]:
		for deposit in sector.deposits:
			if deposit.element == part[0] and deposit.left == 0:
				forget(sector, kind, level)
				return


## Reparte a la gente según los pesos de la personalidad: mina, laboratorio, fábrica y resto libre (0x9A58-0x9BE6).
func _assign_work(sector: Sector, profile: Array) -> void:
	var men := sector.people
	var pits := sector.deposits.filter(func(d): return needs_men(d) and d.left > 0 and is_accessible(sector, d))
	var active := {
		MINE: can_build(sector, MINE) or not pits.is_empty(),
		LAB: can_build(sector, LAB) or not sector.design.is_empty() or sector.designable.any(func(bits): return bits != 0),
		FACTORY: can_build(sector, FACTORY) or not sector.product.is_empty() or sector.makeable.any(func(bits): return bits != 0)}
	var weights: int = profile[P_IDLE]
	for building in active:
		weights += profile[building] if active[building] else 0
	for building in active:
		if not active[building]:
			continue
		var weight: int = profile[building]
		var share := men * weight / weights
		men -= share
		weights -= weight
		var jobs := []
		if can_build(sector, building):
			jobs.append([sector.works[building], weight / 2])
			weight -= weight / 2
		if building == MINE:
			for deposit in pits:
				jobs.append([deposit.task, weight / 4])
		elif building == LAB and (sector.design or _choose(sector, profile, sector.designable, true)):
			jobs.append([sector.research, weight])
		elif building == FACTORY and (sector.product or _choose(sector, profile, sector.makeable, false)):
			jobs.append([sector.making, weight])
		var rest := 0
		for job in jobs:
			rest += job[1]
		for job in jobs:
			var some: int = share * job[1] / maxi(1, rest)
			share -= some
			rest -= job[1]
			employ(sector, job[0], some)


func _choose(sector: Sector, profile: Array, bits: Array[int], design: bool) -> bool:   # 0x97A0, 0x993E
	var weights := range(3).map(func(k): return profile[P_KINDS + k] + 1 if bits[k] else 0)
	var sum: int = weights[0] + weights[1] + weights[2]
	if sum == 0:
		return false
	var pick := random(sum)
	var kind := 0
	while pick >= weights[kind]:
		pick -= weights[kind]
		kind += 1
	var levels := range(9, -1, -1).filter(func(l): return bits[kind] >> l & 1)
	var level: int = levels[random(levels.size())]
	return start_design(sector, kind, level) if design else start_making(sector, kind, level, 5)
