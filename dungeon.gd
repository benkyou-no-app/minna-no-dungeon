class_name Dungeon
extends RefCounted
## 同じ seed と階からは、どのパソコンでも同じ地形ができる。

const T := 16
const W := 52
const H := 38
const LAST_FLOOR := 3

var tiles := PackedByteArray() # 0=壁 1=床
var rooms: Array[Rect2i] = []
var floor_no := 1
var start_room := 0
var exit_room := 0

func generate(seed_value: int, floor_number: int) -> void:
	floor_no = floor_number
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value * 31 + floor_number * 7919
	tiles.resize(W * H)
	tiles.fill(0)
	rooms.clear()
	if floor_number >= LAST_FLOOR:
		rooms.append(Rect2i(4, 15, 9, 8))
		rooms.append(Rect2i(20, 8, 24, 21))
	else:
		var tries := 0
		while rooms.size() < 9 and tries < 600:
			tries += 1
			var r := Rect2i(0, 0, rng.randi_range(7, 11), rng.randi_range(6, 9))
			r.position = Vector2i(rng.randi_range(2, W - r.size.x - 3), rng.randi_range(3, H - r.size.y - 3))
			var ok := true
			for o in rooms:
				if o.grow(2).intersects(r):
					ok = false
					break
			if ok:
				rooms.append(r)
	for r in rooms:
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				_dig(x, y)
	# 近い部屋どうしを順につなぐ(すべての部屋に行ける)
	var linked := [0]
	while linked.size() < rooms.size():
		var best := Vector2i(-1, -1)
		var best_d := INF
		for a in linked:
			for b in rooms.size():
				if b in linked:
					continue
				var d := Vector2(rooms[a].get_center()).distance_to(Vector2(rooms[b].get_center()))
				if d < best_d:
					best_d = d
					best = Vector2i(a, b)
		_corridor(rooms[best.x].get_center(), rooms[best.y].get_center())
		linked.append(best.y)
	start_room = 0
	exit_room = 0
	var far := -1.0
	for i in rooms.size():
		var d := Vector2(rooms[0].get_center()).distance_to(Vector2(rooms[i].get_center()))
		if d > far:
			far = d
			exit_room = i

func _dig(x: int, y: int) -> void:
	if x > 0 and y > 1 and x < W - 1 and y < H - 1:
		tiles[y * W + x] = 1

func _corridor(a: Vector2i, b: Vector2i) -> void:
	for x in range(mini(a.x, b.x), maxi(a.x, b.x) + 2):
		_dig(x, a.y)
		_dig(x, a.y + 1)
	for y in range(mini(a.y, b.y), maxi(a.y, b.y) + 2):
		_dig(b.x, y)
		_dig(b.x + 1, y)

func is_floor(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < W and y < H and tiles[y * W + x] == 1

func solid_at(p: Vector2) -> bool:
	return not is_floor(floori(p.x / T), floori(p.y / T))

func blocked(p: Vector2, r: float) -> bool:
	for y in range(floori((p.y - r) / T), floori((p.y + r - 0.001) / T) + 1):
		for x in range(floori((p.x - r) / T), floori((p.x + r - 0.001) / T) + 1):
			if not is_floor(x, y):
				return true
	return false

## 壁にめり込まないように少しずつ動かす
func move(p: Vector2, delta: Vector2, r: float) -> Vector2:
	var steps := maxi(1, ceili(delta.length() / 3.0))
	var s := delta / steps
	for i in steps:
		if not blocked(p + Vector2(s.x, 0), r):
			p.x += s.x
		if not blocked(p + Vector2(0, s.y), r):
			p.y += s.y
	return p

func line_clear(a: Vector2, b: Vector2) -> bool:
	var n := maxi(1, ceili(a.distance_to(b) / 4.0))
	for i in n + 1:
		if solid_at(a.lerp(b, float(i) / n)):
			return false
	return true

func center(i: int) -> Vector2:
	var r := rooms[i]
	return (Vector2(r.position) + Vector2(r.size) * 0.5) * T

func random_point(i: int, rng: RandomNumberGenerator) -> Vector2:
	var r := rooms[i]
	return Vector2(rng.randi_range(r.position.x + 1, r.end.x - 2) + 0.5, rng.randi_range(r.position.y + 1, r.end.y - 2) + 0.5) * T

## たいまつ(部屋の上の壁)
func torches() -> Array[Vector2]:
	var out: Array[Vector2] = []
	for r in rooms:
		for x in range(r.position.x + 1, r.end.x - 1, 5):
			if not is_floor(x, r.position.y - 1):
				out.append(Vector2(x + 0.5, r.position.y - 0.5) * T)
	return out
