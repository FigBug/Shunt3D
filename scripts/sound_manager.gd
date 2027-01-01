class_name SoundManager
extends Node3D
## Audio for Shunt: positional one-shot cues, a looping synthesised diesel
## drone per engine whose pitch and level follow its speed, and a held horn
## that loops while boosting and plays out its tail on release.
## Positioning comes for free from AudioStreamPlayer3D + the camera listener.

const MAX_ENGINES := 4
const UNIT_SIZE := 22.0
## One horn model per player slot so engines can be told apart by ear:
## single-chime, two-chime, three-chime and five-chime (see assets/sfx/CREDITS.md).
const HORN_PATHS: Array[String] = [
	"res://assets/sfx/horn_1.ogg",
	"res://assets/sfx/horn_2.ogg",
	"res://assets/sfx/horn_3.ogg",
	"res://assets/sfx/horn_4.ogg",
]

var _streams: Dictionary = {}
var _oneshots: Array[AudioStreamPlayer3D] = []
var _engines: Array[AudioStreamPlayer3D] = []
var _horns: Array[AudioStreamPlayer3D] = []
var _horn_tails: Array[AudioStreamPlayer3D] = []
var _horn_held: Array[bool] = []
var _engine_target_db: Array[float] = []
var _engine_target_pitch: Array[float] = []
var _master: float = 0.8


func _ready() -> void:
	_streams = {
		GameState.SoundType.COUPLE: load("res://assets/sfx/couple.ogg"),
		GameState.SoundType.UNCOUPLE: load("res://assets/sfx/uncouple.ogg"),
		GameState.SoundType.COLLISION: load("res://assets/sfx/collision.ogg"),
		GameState.SoundType.SCORE: load("res://assets/sfx/score.ogg"),
		GameState.SoundType.POINTS: load("res://assets/sfx/points.ogg"),
	}
	for i in range(12):
		var p := _make_player()
		_oneshots.append(p)

	var drone := _make_engine_loop()
	for i in range(MAX_ENGINES):
		var e := _make_player()
		e.stream = drone
		e.volume_db = -80.0
		e.max_distance = 0.0
		_engines.append(e)
		_engine_target_db.append(-80.0)
		_engine_target_pitch.append(0.8)

		var h := _make_player()
		var horn_tail: AudioStreamOggVorbis = load(HORN_PATHS[i % HORN_PATHS.size()])
		var horn_stream: AudioStreamOggVorbis = horn_tail.duplicate()
		horn_stream.loop = true
		horn_stream.loop_offset = horn_stream.get_length() * 0.3
		h.stream = horn_stream
		h.volume_db = -4.0
		_horns.append(h)
		var t := _make_player()
		t.stream = horn_tail
		t.volume_db = -4.0
		_horn_tails.append(t)
		_horn_held.append(false)


func _make_player() -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.unit_size = UNIT_SIZE
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.max_db = 3.0
	p.panning_strength = 1.4
	p.bus = "Master"
	add_child(p)
	return p


func set_volume(v: float) -> void:
	_master = clampf(v, 0.0, 1.0)
	var db := linear_to_db(maxf(_master, 0.0001))
	AudioServer.set_bus_volume_db(0, db)
	AudioServer.set_bus_mute(0, _master <= 0.0005)


## Procedurally bake a one-second diesel idle loop: a pulse train with a few
## harmonics and a rumble of low-passed noise.
func _make_engine_loop() -> AudioStreamWAV:
	var rate := 22050
	var frames := rate
	var data := PackedByteArray()
	data.resize(frames * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	var lp := 0.0
	var f0 := 27.0   # cylinder firing rate at idle
	for i in range(frames):
		var t := float(i) / float(rate)
		var ph := fmod(t * f0, 1.0)
		# Sharp exhaust pulse per cycle, softened
		var pulse := exp(-ph * 9.0) * 0.9
		var harm := sin(TAU * t * f0 * 2.0) * 0.18 + sin(TAU * t * f0 * 3.0) * 0.12 + sin(TAU * t * f0 * 5.0) * 0.06
		var noise := rng.randf_range(-1.0, 1.0)
		lp += (noise - lp) * 0.08
		var s := (pulse - 0.45) * 0.55 + harm + lp * 0.5
		s = clampf(s * 0.6, -1.0, 1.0)
		var v := int(s * 32000.0)
		data.encode_s16(i * 2, v)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = frames
	return wav


func play(type: int, world_pos: Vector2, gain: float = 1.0) -> void:
	var stream: AudioStream = _streams.get(type, null)
	if stream == null:
		return
	for p in _oneshots:
		if not p.playing:
			p.stream = stream
			p.position = Vector3(world_pos.x, 0.5, world_pos.y)
			p.volume_db = linear_to_db(maxf(gain, 0.001))
			p.play()
			return


## Drive engine `index`: speed01 in [0,1], boosting darkens/raises the drone.
func set_engine(index: int, active: bool, speed01: float, world_pos: Vector2, boosting: bool) -> void:
	if index < 0 or index >= MAX_ENGINES:
		return
	var e := _engines[index]
	if active:
		e.position = Vector3(world_pos.x, 0.5, world_pos.y)
		if not e.playing:
			e.play(randf() * 0.9)
		_engine_target_pitch[index] = 0.85 + speed01 * 0.9 + (0.25 if boosting else 0.0)
		_engine_target_db[index] = lerpf(-20.0, -7.0, speed01) + (2.0 if boosting else 0.0)
	else:
		_engine_target_db[index] = -80.0


func set_horn(index: int, held: bool, world_pos: Vector2) -> void:
	if index < 0 or index >= MAX_ENGINES:
		return
	var h := _horns[index]
	h.position = Vector3(world_pos.x, 0.8, world_pos.y)
	if held and not _horn_held[index]:
		h.play()
	elif not held and _horn_held[index]:
		var pos := h.get_playback_position()
		h.stop()
		var t := _horn_tails[index]
		t.position = h.position
		var len: float = t.stream.get_length()
		t.play(maxf(pos, len * 0.72))
	_horn_held[index] = held


func stop_all_engines() -> void:
	for i in range(MAX_ENGINES):
		_engines[i].stop()
		_engine_target_db[i] = -80.0
		if _horn_held[i]:
			_horns[i].stop()
			_horn_held[i] = false


func _process(dt: float) -> void:
	for i in range(MAX_ENGINES):
		var e := _engines[i]
		if not e.playing:
			continue
		e.volume_db = move_toward(e.volume_db, _engine_target_db[i], 60.0 * dt)
		e.pitch_scale = lerpf(e.pitch_scale, _engine_target_pitch[i], minf(1.0, 4.0 * dt))
		if e.volume_db <= -70.0 and _engine_target_db[i] <= -70.0:
			e.stop()
