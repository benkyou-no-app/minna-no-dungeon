extends Node2D
## ゲーム画面の描画。届いた状況(snapshot)を表示するだけで、進行は決めない。

const T := Dungeon.T
const DELAY := 0.2 # 参加者は少しだけ前の様子を映して、届く間隔のむらを隠す
const DIRECT_DELAY := 0.09

class Actor extends Node2D:
	var tex: Texture2D
	var kind := ""
	var target := Vector2.ZERO
	var d: Array = []
	var t := 0.0
	var moving := false
	var hist: Array = [] # [ホストの時刻, 位置]

	func _draw() -> void:
		var bob := 0.0
		var sc := Vector2.ONE
		if kind == "player":
			var down: bool = d[5]
			draw_set_transform(Vector2(0, 5), 0, Vector2(1, 0.45))
			draw_circle(Vector2.ZERO, 6, Color(0, 0, 0, 0.35))
			if down:
				draw_set_transform(Vector2(0, 2), PI / 2)
				draw_texture(tex, Vector2(-8, -8), Color(0.55, 0.5, 0.6))
				draw_set_transform(Vector2.ZERO)
				if d[9] > 0.0:
					draw_arc(Vector2.ZERO, 11, -PI / 2, -PI / 2 + TAU * minf(1.0, d[9]), 24, Color(0.4, 1, 0.5), 2)
				return
			if moving:
				bob = -absf(sin(t * 12.0)) * 2.0
			var face: Vector2 = d[2]
			draw_set_transform(Vector2(0, bob), sin(t * 12.0) * 0.08 if moving else 0.0, Vector2(-1 if face.x < 0 else 1, 1))
			var blink: bool = d[10] and fmod(t, 0.2) < 0.08
			draw_texture(tex, Vector2(-8, -10), Color(1, 1, 1, 0.45 if blink else 1.0))
			draw_set_transform(Vector2.ZERO)
			return
		var flash: bool = d[4]
		var big := 2.2 if kind == "boss" else 1.0
		draw_set_transform(Vector2(0, 6 * big), 0, Vector2(big, 0.45 * big))
		draw_circle(Vector2.ZERO, 6, Color(0, 0, 0, 0.35))
		match kind:
			"slime":
				sc = Vector2(1.0 + sin(t * 7.0) * 0.12, 1.0 - sin(t * 7.0) * 0.12)
			"bat":
				bob = sin(t * 9.0) * 2.0 - 3.0
				sc.x = 1.0 + sin(t * 18.0) * 0.15
			"ghost":
				bob = sin(t * 3.0) * 2.0 - 2.0
			"spider":
				sc.x = 1.0 + sin(t * 20.0) * 0.07
			"boss":
				sc = Vector2.ONE * (2.2 + sin(t * 3.0) * 0.08)
		draw_set_transform(Vector2(0, bob), 0, sc)
		var col := Color(1, 1, 1, 0.85 if kind == "ghost" else 1.0)
		var status: int = d[5]
		if status & 4:
			col = Color(0.55, 0.8, 1.4, col.a)
		elif status & 2:
			col = Color(0.6, 1.2, 0.5, col.a)
		elif status & 1:
			col = Color(1.3, 0.7, 0.4, col.a)
		if flash:
			col = Color(4, 4, 4)
		draw_texture(tex, Vector2(-8, -9 if kind == "boss" else -8), col)
		draw_set_transform(Vector2.ZERO)
		if status & 8:
			for i in 3:
				var at := Vector2.from_angle(t * 6.0 + TAU * i / 3.0) * Vector2(7, 2.5) + Vector2(0, -12)
				draw_rect(Rect2(at - Vector2.ONE, Vector2(2, 2)), Color(1, 0.95, 0.4))
		var ratio: float = d[3]
		if ratio < 0.999 and kind != "chest" and kind != "boss":
			draw_rect(Rect2(-7, -13, 14, 2), Color(0, 0, 0, 0.7))
			draw_rect(Rect2(-7, -13, 14 * ratio, 2), Color(1, 0.3, 0.3))

## 名前・弾・アイテム・演出(暗くならないように別の層に描く)
class Glow extends Node2D:
	var view

	func _draw() -> void:
		view._draw_glow(self)

var dg := Dungeon.new()
var map_root := Node2D.new()
var actor_root := Node2D.new()
var light_root := Node2D.new()
var glow := Glow.new()
var camera := Camera2D.new()
var actors := {}
var particles: Array = []
var numbers: Array = []
var slashes: Array = []
var rings: Array = [] # [位置, 半径, 色, 残り, 全体, 予告か]
var snap: Dictionary = {}
var my_id := 1
var my_pos := Vector2.ZERO
var built := ""
var time := 0.0
var delay := 0.0 # 0 なら(部屋を作った人)そのまま映す
var offset := INF # 自分の時計とホストの時計の差
var shake := 0.0
var torch_lights: Array = []
var player_lights := {}
var light_tex: GradientTexture2D
var tile_images := {}
var font: Font

func _ready() -> void:
	# ブラウザ版には PC の日本語フォントがないので、同梱のフォントを使う
	var bold := FontVariation.new()
	bold.base_font = load("res://assets/font/NotoSansJP.ttf")
	bold.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 650}
	font = bold
	var dark := CanvasModulate.new()
	dark.color = Color(0.56, 0.53, 0.68)
	add_child(dark)
	add_child(map_root)
	actor_root.y_sort_enabled = true
	add_child(actor_root)
	add_child(light_root)
	# 別の CanvasLayer に置くと暗さの影響を受けない
	var layer := CanvasLayer.new()
	layer.layer = 1
	layer.follow_viewport_enabled = true
	add_child(layer)
	glow.view = self
	layer.add_child(glow)
	camera.zoom = Vector2(3.5, 3.5)
	add_child(camera)
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0)])
	light_tex = GradientTexture2D.new()
	light_tex.gradient = g
	light_tex.width = 128
	light_tex.height = 128
	light_tex.fill = GradientTexture2D.FILL_RADIAL
	light_tex.fill_from = Vector2(0.5, 0.5)
	light_tex.fill_to = Vector2(0.5, 0.0)

static var textures := {} # 持ち続けないと、描く前に消えて白い四角になる

static func tile_texture(i: int) -> Texture2D:
	if not textures.has(i):
		textures[i] = load("res://assets/tiny-dungeon/Tiles/tile_%04d.png" % i)
	return textures[i]

func _image(i: int) -> Image:
	if not tile_images.has(i):
		var img := tile_texture(i).get_image()
		img.convert(Image.FORMAT_RGBA8)
		tile_images[i] = img
	return tile_images[i]

func clear() -> void:
	built = ""
	snap = {}
	offset = INF
	for n in actors.values():
		n.queue_free()
	actors.clear()
	for n in player_lights.values():
		n.queue_free()
	player_lights.clear()
	for n in map_root.get_children():
		n.queue_free()
	for n in light_root.get_children():
		n.queue_free()
	torch_lights.clear()
	particles.clear()
	numbers.clear()
	slashes.clear()
	rings.clear()

func _light(pos: Vector2, color: Color, size: float, energy: float, parent: Node) -> PointLight2D:
	var l := PointLight2D.new()
	l.texture = light_tex
	l.position = pos
	l.color = color
	l.texture_scale = size / 64.0
	l.energy = energy
	parent.add_child(l)
	return l

## 地形を1枚ずつの画像に焼き込む(描く手間を減らして軽くする)
func _build_map(seed_value: int, floor_no: int) -> void:
	clear()
	dg.generate(seed_value, floor_no)
	built = "%d/%d" % [seed_value, floor_no]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + floor_no
	var img := Image.create_empty(Dungeon.W * T, Dungeon.H * T, false, Image.FORMAT_RGBA8)
	img.fill(Color8(36, 24, 34))
	var full := Rect2i(0, 0, T, T)
	for y in Dungeon.H:
		for x in Dungeon.W:
			var at := Vector2i(x * T, y * T)
			if dg.is_floor(x, y):
				var roll := rng.randf()
				img.blit_rect(_image(48 if roll < 0.9 else (49 if roll < 0.97 else 42)), full, at)
				if not dg.is_floor(x, y - 1): # 壁の下の影
					img.blend_rect(_shade(5, 0.35), Rect2i(0, 0, T, 5), at)
			elif dg.is_floor(x, y + 1):
				img.blit_rect(_image(40), full, at)
			else:
				var near := false
				for dy in [-1, 0, 1]:
					for dx in [-1, 0, 1]:
						near = near or dg.is_floor(x + dx, y + dy)
				if near: # 床を囲む石の縁
					img.blit_rect(_image(0), full, at)
					var rim := Color8(150, 160, 184)
					var edge := Color8(63, 38, 49)
					if dg.is_floor(x, y - 1):
						img.fill_rect(Rect2i(at, Vector2i(T, 4)), rim)
						img.fill_rect(Rect2i(at + Vector2i(0, 4), Vector2i(T, 1)), edge)
					if dg.is_floor(x - 1, y) or (dg.is_floor(x - 1, y + 1) and not dg.is_floor(x, y + 1)):
						img.fill_rect(Rect2i(at, Vector2i(4, T)), rim)
						img.fill_rect(Rect2i(at + Vector2i(4, 0), Vector2i(1, T)), edge)
					if dg.is_floor(x + 1, y) or (dg.is_floor(x + 1, y + 1) and not dg.is_floor(x, y + 1)):
						img.fill_rect(Rect2i(at + Vector2i(T - 4, 0), Vector2i(4, T)), rim)
						img.fill_rect(Rect2i(at + Vector2i(T - 5, 0), Vector2i(1, T)), edge)
	for p in dg.torches():
		img.blend_rect(_image(29), full, Vector2i(p) - Vector2i(8, 8))
	var chunk := 8 * T
	for cy in range(0, Dungeon.H * T, chunk):
		for cx in range(0, Dungeon.W * T, chunk):
			var s := Sprite2D.new()
			s.texture = ImageTexture.create_from_image(img.get_region(Rect2i(cx, cy, mini(chunk, Dungeon.W * T - cx), mini(chunk, Dungeon.H * T - cy))))
			s.centered = false
			s.position = Vector2(cx, cy)
			map_root.add_child(s)
	for p in dg.torches():
		torch_lights.append(_light(p + Vector2(0, 14), Color(1.0, 0.62, 0.3), 64, 0.7, light_root))
	camera.limit_left = 0
	camera.limit_top = 0
	camera.limit_right = Dungeon.W * T
	camera.limit_bottom = Dungeon.H * T

func _shade(h: int, a: float) -> Image:
	var img := Image.create_empty(T, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, a))
	return img

func apply(s: Dictionary) -> void:
	if delay > 0.0 and s.has("t"):
		var off: float = _now() - s.t
		# 早く届いたものに合わせる。大きくずれたら合わせ直す
		var keep := offset
		if keep == INF or off < keep or off - keep > 1.0:
			keep = off
		else:
			keep += (off - keep) * 0.02
		if built != "%d/%d" % [s.seed, s.floor]:
			_build_map(s.seed, s.floor)
		offset = keep
	snap = s
	if built != "%d/%d" % [s.seed, s.floor]:
		_build_map(s.seed, s.floor)
	var seen := {}
	for p in s.p:
		var key := "p%d" % p[0]
		seen[key] = true
		var a := _actor(key, "player", Sim.CLASSES[p[7]].tile, p[1])
		a.d = p
		a.target = p[1]
		_remember(a, p[1])
		if not player_lights.has(key):
			var mine: bool = p[0] == my_id
			player_lights[key] = _light(p[1], Color(1.0, 0.93, 0.8), 95 if mine else 60, 0.5 if mine else 0.15, light_root)
	for e in s.e:
		var key := "e%d" % e[0]
		seen[key] = true
		var a := _actor(key, e[1], Sim.ENEMIES[e[1]].tile, e[2])
		a.d = e
		a.target = e[2]
		_remember(a, e[2])
	for key in actors.keys():
		if not seen.has(key):
			actors[key].queue_free()
			actors.erase(key)
			if player_lights.has(key):
				player_lights[key].queue_free()
				player_lights.erase(key)

func _now() -> float:
	return Time.get_ticks_usec() / 1000000.0

func _remember(a: Actor, pos: Vector2) -> void:
	if delay <= 0.0 or not snap.has("t"):
		return
	if not a.hist.is_empty() and a.hist[-1][1].distance_to(pos) > 60.0: # 瞬間移動
		a.hist.clear()
	a.hist.append([snap.t, pos])
	if a.hist.size() > 12:
		a.hist.pop_front()

## hist の中の時刻 t の位置
static func sample(hist: Array, t: float) -> Vector2:
	for i in range(hist.size() - 1, 0, -1):
		var a: Array = hist[i - 1]
		var b: Array = hist[i]
		if t >= a[0]:
			return a[1].lerp(b[1], clampf((t - a[0]) / maxf(0.001, b[0] - a[0]), 0.0, 1.0))
	return hist[0][1]

func _actor(key: String, kind: String, tile: int, pos: Vector2) -> Actor:
	if not actors.has(key):
		var a := Actor.new()
		a.kind = kind
		a.tex = tile_texture(tile)
		a.position = pos
		a.t = randf() * 5.0
		actor_root.add_child(a)
		actors[key] = a
	return actors[key]

func burst(pos: Vector2, color: Color, n: int, speed: float) -> void:
	for i in n:
		var v := Vector2.from_angle(randf() * TAU) * randf_range(speed * 0.3, speed)
		particles.append([pos, v, randf_range(0.2, 0.55), color])

func fx(e: Dictionary) -> void:
	match e.k:
		"hit":
			numbers.append([e.p + Vector2(randf_range(-4, 4), -8), str(e.n), 0.7, Color(1, 0.55, 0.2) if e.c else Color(1, 0.95, 0.6)])
			burst(e.p, Color(1, 0.9, 0.5), 4, 60)
		"die":
			burst(e.p, Color(0.5, 1, 0.7) if e.t == "slime" else Color(0.9, 0.6, 0.4), 60 if e.t == "boss" else 14, 140 if e.t == "boss" else 80)
		"hurt":
			numbers.append([e.p + Vector2(0, -14), str(e.n), 0.8, Color(1, 0.35, 0.35)])
			burst(e.p, Color(1, 0.25, 0.25), 10, 70)
			if int(e.id) == my_id:
				shake = 0.25
		"swing":
			slashes.append([e.p, e.d.angle(), 0.14, 26.0 if e.big else 18.0])
		"ring":
			var colors := {"gold": Color(1, 0.85, 0.35), "white": Color(1, 1, 1), "ice": Color(0.55, 0.85, 1), "green": Color(0.45, 1, 0.55)}
			rings.append([e.p, e.r, colors.get(e.c, Color.WHITE), 0.45, 0.45, false])
		"warn":
			rings.append([e.p, e.r, Color(1, 0.4, 0.2), e.time, e.time, true])
		"trail":
			for i in 8:
				burst(e.p.lerp(e.to, i / 7.0), Color(0.6, 0.5, 0.9), 4, 25)
		"spark":
			burst(e.p, Color(1, 0.8, 0.3), 6, 60)
		"skill":
			numbers.append([e.p + Vector2(0, -20), e.text, 1.0, Color(0.75, 0.9, 1)])
		"heal":
			numbers.append([e.p + Vector2(0, -12), "+%d" % e.n, 0.9, Color(0.45, 1, 0.55)])
			burst(e.p, Color(0.45, 1, 0.55), 8, 35)
		"mana":
			burst(e.p, Color(0.4, 0.6, 1), 14, 40)
		"buff":
			burst(e.p, Color(1, 0.85, 0.35), 14, 40)
		"level":
			numbers.append([e.p + Vector2(0, -24), "レベルアップ！ Lv%d" % e.n, 1.6, Color(1, 0.9, 0.3)])
			burst(e.p, Color(1, 0.9, 0.3), 30, 80)
		"blast":
			burst(e.p, Color(1, 0.55, 0.15), 26, 110)
			shake = maxf(shake, 0.08)
		"boom":
			shake = maxf(shake, 0.15)
		"heart":
			burst(e.p, Color(1, 0.4, 0.5), 8, 40)
		"coin":
			burst(e.p, Color(1, 0.85, 0.2), 6, 40)
		"revive":
			burst(e.p, Color(0.4, 1, 0.6), 24, 60)
		"cast":
			burst(e.p, Color(1, 0.6, 0.3), 5, 40)

func update(delta: float) -> void:
	time += delta
	if snap.is_empty():
		return
	var k := 1.0 - exp(-delta * 18.0)
	for key in actors:
		var a: Actor = actors[key]
		a.t += delta
		var goal := a.target
		var mine: bool = key == "p%d" % my_id and not a.d[5]
		if mine:
			goal = my_pos
		a.moving = a.kind == "player" and (a.d[11] or a.position.distance_to(goal) > 1.0)
		if mine or a.position.distance_to(goal) > 60.0 and a.hist.is_empty():
			a.position = goal
		elif not a.hist.is_empty():
			var before := a.position
			a.position = sample(a.hist, _now() - offset - delay)
			a.moving = a.kind == "player" and (a.d[11] or before.distance_to(a.position) > 0.1)
		else:
			a.position = a.position.lerp(goal, k)
		a.queue_redraw()
		if player_lights.has(key):
			player_lights[key].position = a.position
	for i in torch_lights.size():
		torch_lights[i].energy = 0.7 + sin(time * 9.0 + i * 1.7) * 0.08 + sin(time * 23.0 + i) * 0.05
	for p in particles:
		p[0] += p[1] * delta
		p[1] *= 0.9
		p[2] -= delta
	particles = particles.filter(func(p): return p[2] > 0.0)
	for n in numbers:
		n[0] += Vector2(0, -18) * delta
		n[2] -= delta
	numbers = numbers.filter(func(n): return n[2] > 0.0)
	for s in slashes:
		s[2] -= delta
	slashes = slashes.filter(func(s): return s[2] > 0.0)
	for r in rings:
		r[3] -= delta
	rings = rings.filter(func(r): return r[3] > 0.0)
	# 自分が倒れていたら、そのまま倒れた場所を映す
	var me = actors.get("p%d" % my_id)
	if me:
		camera.position = me.position
	shake = maxf(0.0, shake - delta)
	camera.offset = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * shake * 14.0
	glow.queue_redraw()

func _text(c: CanvasItem, pos: Vector2, text: String, size: float, color: Color) -> void:
	# 拡大してもぼやけないように大きく描いて縮める
	var s := 0.25
	c.draw_set_transform(pos, 0, Vector2(s, s))
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(size / s)).x
	c.draw_string_outline(font, Vector2(-w / 2, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(size / s), 10, Color(0, 0, 0, color.a))
	c.draw_string(font, Vector2(-w / 2, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(size / s), color)
	c.draw_set_transform(Vector2.ZERO)

func _draw_glow(c: CanvasItem) -> void:
	if snap.is_empty():
		return
	for p in dg.torches():
		var f := sin(time * 11.0 + p.x) * 0.8
		c.draw_circle(p + Vector2(0, 7), 2.6 + f * 0.4, Color(1, 0.45, 0.1, 0.9))
		c.draw_circle(p + Vector2(0, 6 + f * 0.3), 1.3, Color(1, 0.9, 0.4))
	# 次の階への扉
	if dg.floor_no < Dungeon.LAST_FLOOR:
		var door := dg.center(dg.exit_room)
		if snap.open:
			var pulse := 0.5 + sin(time * 4.0) * 0.5
			c.draw_arc(door, 20 + pulse * 3, 0, TAU, 32, Color(0.4, 1, 0.9, 0.5 + pulse * 0.4), 1.5)
			c.draw_texture(tile_texture(21), door - Vector2(8, 8))
			_text(c, door + Vector2(0, -13), "次の階へ", 6, Color(0.6, 1, 0.9))
		else:
			c.draw_texture(tile_texture(45), door - Vector2(8, 8), Color(0.75, 0.75, 0.8))
	for r in rings:
		var left: float = r[3] / r[4]
		if r[5]: # これから落ちる場所の予告
			c.draw_circle(r[0], r[1], Color(r[2], 0.12))
			c.draw_arc(r[0], r[1], 0, TAU, 40, Color(r[2], 0.8), 1.0)
		else:
			c.draw_arc(r[0], r[1] * (1.0 - left * left), 0, TAU, 40, Color(r[2], left), 3.0 * left + 1.0)
	for it in snap.i:
		var pos: Vector2 = it[2] + Vector2(0, sin(time * 4.0 + it[0]) * 1.5)
		if it[1] == "gear":
			var rc: Color = Hero.RARITY_COLOR[it[3]]
			c.draw_circle(pos, 6.0, Color(rc, 0.3))
			c.draw_colored_polygon(PackedVector2Array([pos + Vector2(0, -5), pos + Vector2(4, 0), pos + Vector2(0, 5), pos + Vector2(-4, 0)]), rc)
		elif it[1] == "heart":
			c.draw_texture_rect(tile_texture(115), Rect2(pos - Vector2(6, 6), Vector2(12, 12)), false)
		else:
			var w := absf(sin(time * 4.0 + it[0])) * 2.6 + 0.5
			c.draw_set_transform(pos, 0, Vector2(w / 3.1, 1))
			c.draw_circle(Vector2.ZERO, 3.4, Color(0.5, 0.3, 0.05))
			c.draw_circle(Vector2.ZERO, 2.5, Color(1, 0.82, 0.2))
			c.draw_set_transform(Vector2.ZERO)
	for b in snap.b:
		var pos: Vector2 = b[2]
		var vel: Vector2 = b[3]
		if delay > 0.0 and snap.has("t"): # 次が届くまで、弾は飛ばし続ける
			pos += vel * clampf(_now() - offset - delay - snap.t, -0.1, 0.1)
		match b[1]:
			"arrow":
				var d := vel.normalized()
				c.draw_line(pos - d * 8, pos, Color(0.75, 0.55, 0.35), 1.5)
				c.draw_circle(pos, 1.6, Color(0.85, 0.9, 1))
			"holy":
				c.draw_circle(pos, 4.0, Color(1, 0.9, 0.4, 0.55))
				c.draw_circle(pos, 2.2, Color(1, 1, 0.9))
			"knife":
				var d := vel.normalized()
				c.draw_line(pos - d * 4, pos + d * 2, Color(0.85, 0.9, 1), 1.5)
			"bolt":
				var d := vel.normalized()
				c.draw_line(pos - d * 18, pos, Color(0.55, 0.85, 1, 0.6), 4.0)
				c.draw_line(pos - d * 14, pos, Color.WHITE, 1.5)
			"fire":
				c.draw_circle(pos - vel.normalized() * 4, 2.5, Color(1, 0.3, 0.05, 0.6))
				c.draw_circle(pos, 4.0, Color(1, 0.5, 0.1))
				c.draw_circle(pos, 2.0, Color(1, 0.95, 0.6))
			_:
				c.draw_circle(pos, 3.6, Color(0.55, 0.1, 0.7))
				c.draw_circle(pos, 1.8, Color(1, 0.75, 1))
	for s in slashes:
		var a: float = s[1]
		var t: float = s[2] / 0.14
		c.draw_arc(s[0], s[3], a - 1.2, a - 1.2 + 2.4 * (1.0 - t * 0.5), 16, Color(1, 1, 1, t), 4.0 * t)
	for p in particles:
		c.draw_rect(Rect2(p[0] - Vector2.ONE, Vector2(2, 2)), Color(p[3], minf(1.0, p[2] * 4.0)))
	for p in snap.p:
		var a = actors.get("p%d" % p[0])
		if a == null:
			continue
		var col := Color(1, 0.95, 0.55) if p[0] == my_id else Color.WHITE
		_text(c, a.position + Vector2(0, -13), "%s Lv%d" % [p[8], p[15]], 6, col)
		if p[17] and not p[5]: # 支援効果中
			c.draw_arc(a.position + Vector2(0, 5), 8, 0, TAU, 20, Color(1, 0.85, 0.35, 0.7), 1.0)
		if not p[5] and p[0] != my_id:
			c.draw_rect(Rect2(a.position + Vector2(-7, -11), Vector2(14, 1.5)), Color(0, 0, 0, 0.7))
			c.draw_rect(Rect2(a.position + Vector2(-7, -11), Vector2(14.0 * p[3] / p[4], 1.5)), Color(0.35, 0.95, 0.4))
		if p[5]:
			_text(c, a.position + Vector2(0, 16), "たすけて！", 5.5, Color(1, 0.6, 0.6))
	for n in numbers:
		_text(c, n[0], n[1], 6, Color(n[3], minf(1.0, n[2] * 3.0)))
