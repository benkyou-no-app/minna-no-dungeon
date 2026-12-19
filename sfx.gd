extends Node
## 効果音はその場で合成する。

const RATE := 22050
var sounds := {}
var players: Array = []
var next := 0

func _ready() -> void:
	sounds = {
		"swing": _make(0.12, 900, 300, 0.7, 0.25),
		"shoot": _make(0.1, 700, 1100, 0.2, 0.25),
		"cast": _make(0.22, 300, 700, 0.4, 0.3),
		"hit": _make(0.07, 260, 120, 0.5, 0.35),
		"die": _make(0.2, 340, 60, 0.3, 0.35),
		"hurt": _make(0.22, 180, 70, 0.2, 0.5),
		"blast": _make(0.3, 120, 40, 0.85, 0.45),
		"boom": _make(0.35, 90, 45, 0.6, 0.4),
		"coin": _make(0.12, 1200, 1700, 0.0, 0.2),
		"heart": _make(0.25, 500, 900, 0.0, 0.3),
		"revive": _make(0.5, 400, 1200, 0.0, 0.3),
		"open": _make(0.6, 300, 900, 0.1, 0.35),
		"floor": _make(0.5, 600, 200, 0.1, 0.3),
		"clear": _make(1.0, 500, 1400, 0.0, 0.35),
		"over": _make(1.0, 300, 60, 0.15, 0.4),
	}
	for i in 8:
		var p := AudioStreamPlayer.new()
		add_child(p)
		players.append(p)

func _make(dur: float, f0: float, f1: float, noise: float, vol: float) -> AudioStreamWAV:
	var n := int(dur * RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	var phase := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = int(f0 + f1)
	for i in n:
		var t := float(i) / n
		phase += TAU * lerpf(f0, f1, t) / RATE
		var v := signf(sin(phase)) * 0.4 + sin(phase) * 0.6
		v = lerpf(v, rng.randf_range(-1, 1), noise) * vol * (1.0 - t) * minf(1.0, i / 100.0)
		data.encode_s16(i * 2, int(clampf(v, -1, 1) * 32000))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = data
	return w

func play(name_: String) -> void:
	if not sounds.has(name_):
		return
	var p: AudioStreamPlayer = players[next]
	next = (next + 1) % players.size()
	p.stream = sounds[name_]
	p.play()
