extends Node
## Música, efectos y voces de la ROM, leídos de out/audio, con las reglas de su driver (0x81C9C):
## un efecto FM corta al anterior, y voces y percusión comparten canal, donde manda la voz.

signal played(id: int)

const TITLE := 0x77
const ISLAND := 0x48
const SUNSET := 0x8B
const SPEECH_VOLUME := 0.255    # respecto a la música, medido en el emulador
const DRUM_VOLUME := 0.78
const FADE := 16 / 60.0         # 0x82EA4
const KINDS := {"songs": "order", "fm_effects": "id", "drum_sequences": "id", "effects": "id"}

var options := {"speech": true, "music": true, "sfx": true}
var paused := false             # la música calla cuando acaba la voz (0x2470)
var wanted := 0                 # canción que debe sonar; 0, ninguna
var waiting := {}               # {id, priority}: una sola voz en espera (0x748C)
var talking := 0                # voz que está sonando
var song := AudioStreamPlayer.new()
var effect := AudioStreamPlayer.new()
var sampled := AudioStreamPlayer.new()
var _root: String
var _files := {"songs": {}, "fm_effects": {}, "drum_sequences": {}, "effects": {}}
var _streams := {}
var _fade: Tween


## `best`: carpeta con los sonidos que sustituyen a los de out/audio, con sus mismos nombres (sistemas/juego.py).
func _init(data: RefCounted, best: String) -> void:
	_root = data.root
	for kind in KINDS:
		for entry in data.json["audio/audio"][kind]:
			var better := best.path_join("audio/" + entry.file)
			_files[kind][int(entry[KINDS[kind]])] = better if FileAccess.file_exists(better + ".wav") else _root.path_join("audio/" + entry.file)
	for player in [song, effect, sampled]:
		add_child(player)
	for id in _files.songs:   # la de la partida tarda un tercio de segundo en leerse
		stream("songs", id)


func _process(_delta: float) -> void:
	if talking and not sampled.playing:
		talking = 0
	if waiting and not talking:
		talking = waiting.id
		waiting = {}
		_play(sampled, "effects", talking, SPEECH_VOLUME)
	song.stream_paused = paused and not talking
	effect.stream_paused = song.stream_paused


## `always`: suena aunque la música esté apagada.
func music(id: int, always := false) -> void:
	if not options.music and not always:
		id = 0
	if id != wanted:
		wanted = id
		_change_song()


func fx(id: int) -> void:
	if not options.sfx:
		return
	if not _files.drum_sequences.has(id):
		_play(effect, "fm_effects", id)
	elif not sampled.playing and waiting.is_empty():
		talking = 0
		_play(sampled, "drum_sequences", id, DRUM_VOLUME)


## Pide una voz. Si ya espera otra, se queda la de número más bajo.
func speak(id: int, priority: int) -> void:
	if options.speech and (waiting.is_empty() or priority < waiting.priority):
		waiting = {"id": id, "priority": priority}


func toggle(option: String) -> void:
	options[option] = not options[option]
	match option:
		"sfx": effect.stop()
		"speech":
			waiting = {}
			if talking:
				sampled.stop()


## La prueba de sonido (0x12A76): se oye aunque esté apagado, y una voz corta a la anterior.
func test(kind: String, id: int) -> void:
	var chosen := options
	options = {"speech": true, "sfx": true}
	if kind == "sfx":
		fx(id)
	else:
		sampled.stop()
		waiting = {}
		speak(id, 0)
	options = chosen


func voices() -> Array:
	var ids: Array = _files.effects.keys()
	ids.sort()
	return ids


func _change_song() -> void:
	if _fade:
		_fade.kill()
	_fade = create_tween()
	_fade.tween_property(song, "volume_db", -60.0, FADE)
	_fade.tween_callback(func():
		song.stop()
		if wanted:
			_play(song, "songs", wanted, 0.001))
	_fade.tween_property(song, "volume_db", 0.0, FADE)


func _play(player: AudioStreamPlayer, kind: String, id: int, volume := 1.0) -> void:
	player.stream = stream(kind, id)
	player.volume_db = linear_to_db(volume)
	player.play()
	played.emit(id)


## null si falta el WAV: sin ffmpeg, audio.py solo deja los VGM de la música y los efectos FM.
func stream(kind: String, id: int) -> AudioStreamWAV:
	var path: String = _files[kind][id]
	if not _streams.has(path):
		var bytes := FileAccess.get_file_as_bytes(path + ".wav") if FileAccess.file_exists(path + ".wav") else PackedByteArray()
		if bytes.size() % 2:   # audio.py no pone el relleno que Godot espera tras un número impar de muestras
			bytes.append(0)
			bytes.encode_u32(4, bytes.size() - 8)
		var wav: AudioStreamWAV = AudioStreamWAV.load_from_buffer(bytes) if bytes else null
		if not path.begins_with(_root + "/"):   # los sustitutos ya traen su repetición
			pass
		elif wav and kind == "songs":   # el punto de repetición exacto está en la cabecera del VGM, en muestras a 44100
			var header := FileAccess.open(path + ".vgm", FileAccess.READ)
			header.seek(0x18)
			var end := header.get_32()
			header.seek(0x20)
			wav.loop_begin = end - header.get_32()
			wav.loop_end = mini(end, wav.data.size() / 4)
			wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		elif wav and kind == "drum_sequences":   # audio.py añade un segundo de silencio, que tendría ocupado el canal
			wav.data = wav.data.slice(0, -44100 * 4)
		_streams[path] = wav
	return _streams[path]
