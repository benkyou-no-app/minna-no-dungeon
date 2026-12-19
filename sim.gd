class_name Sim
extends RefCounted
## ゲームの進行。部屋を作った人のパソコンだけで動かす。

const PR := 5.0 # プレイヤーの当たり半径
const CLASSES := Hero.CLASSES
## weak は弱点の属性(1.5倍)
const ENEMIES := {
	"slime": {"hp": 40.0, "speed": 30.0, "r": 6.0, "dmg": 10, "tile": 108, "exp": 6, "weak": "fire"},
	"bat": {"hp": 22.0, "speed": 55.0, "r": 5.0, "dmg": 9, "tile": 120, "exp": 5, "weak": "ice"},
	"spider": {"hp": 52.0, "speed": 46.0, "r": 6.0, "dmg": 12, "tile": 122, "exp": 9, "weak": "fire"},
	"ghost": {"hp": 58.0, "speed": 34.0, "r": 5.0, "dmg": 11, "tile": 121, "exp": 10, "weak": "holy"},
	"boss": {"hp": 1600.0, "speed": 26.0, "r": 13.0, "dmg": 20, "tile": 109, "exp": 150, "weak": "holy"},
	"chest": {"hp": 1.0, "speed": 0.0, "r": 7.0, "dmg": 0, "tile": 89, "exp": 0, "weak": ""},
}

var dg := Dungeon.new()
var rng := RandomNumberGenerator.new()
var seed_value := 0
var floor_no := 1
var players := {} # id -> Dictionary
var enemies: Array = []
var bullets: Array = []
var items: Array = []
var zones: Array = [] # 少し後に効く範囲攻撃
var events: Array = [] # 全員に伝える出来事(音・演出・お知らせ)
var state := "play" # play / clear / over
var next_id := 1

func start(seed_v: int) -> void:
	seed_value = seed_v
	rng.seed = seed_v
	state = "play"
	events.clear()
	for p in players.values():
		p.down = false
		p.buff_atk = 0.0
		p.buff_def = 0.0
		p.cds = [0.0, 0.0, 0.0]
		_refresh(p)
		p.hp = p.maxhp
		p.mp = p.maxmp
	load_floor(1)

func add_player(id: int, pname: String, cls: String, profile: Variant = null) -> void:
	if not CLASSES.has(cls):
		cls = "knight"
	var p := {"id": id, "name": pname.left(8), "cls": cls, "pos": Vector2.ZERO, "face": Vector2.RIGHT,
		"prof": Hero.new_profile(cls), "loaded": false, "dirty": false,
		"hp": 1, "maxhp": 1, "mp": 0.0, "maxmp": 0, "stats": {}, "down": false, "cd": 0.0, "inv": 2.0, "swing": 0.0, "revive": 0.0,
		"moving": false, "warp": randi() % 1000000, # warp は位置を決め直すたびに変わる番号
		"cds": [0.0, 0.0, 0.0], "combo": 0, "combo_time": 0.0, "buff_atk": 0.0, "buff_def": 0.0, "potion_cd": 0.0}
	players[id] = p
	_refresh(p)
	p.hp = p.maxhp
	p.mp = p.maxmp
	if profile != null:
		set_hero(id, profile)
	if dg.rooms.size() > 0:
		p.pos = spawn_point(players.size() - 1)

## 本人の保存データを読み込む(1回だけ)
func set_hero(id: int, profile: Variant) -> void:
	if not players.has(id) or players[id].loaded:
		return
	var p: Dictionary = players[id]
	p.prof = Hero.sanitize(profile, p.cls)
	p.loaded = true
	p.dirty = true
	_refresh(p)
	p.hp = 0 if p.down else p.maxhp
	p.mp = p.maxmp

func _refresh(p: Dictionary) -> void:
	p.stats = Hero.stats(p.prof)
	p.maxhp = p.stats.hp
	p.maxmp = p.stats.mp
	p.hp = mini(p.hp, p.maxhp)
	p.mp = minf(p.mp, p.maxmp)

func spawn_point(i: int) -> Vector2:
	return dg.center(dg.start_room) + Vector2((i % 3) * 16 - 16, (i / 3) * 16 - 16)

func _party_level() -> float:
	var total := 0.0
	for p in players.values():
		total += p.prof.lv
	return total / maxi(1, players.size())

func load_floor(n: int) -> void:
	floor_no = n
	dg.generate(seed_value, n)
	enemies.clear()
	bullets.clear()
	items.clear()
	zones.clear()
	var i := 0
	for p in players.values():
		p.pos = spawn_point(i)
		p.warp += 1
		p.inv = 2.0
		if p.down:
			p.down = false
			p.hp = ceili(p.maxhp * 0.5)
		i += 1
	var scale := 1.0 + 0.35 * maxi(0, players.size() - 1)
	if n >= Dungeon.LAST_FLOOR:
		_spawn("boss", dg.center(1) + Vector2(70, 0), 1, scale)
		for side in [-1, 1]:
			_spawn("chest", dg.center(0) + Vector2(side * 40, -32), 0, 1.0)
	else:
		var others := range(dg.rooms.size()).filter(func(r): return r != dg.start_room and r != dg.exit_room)
		var chest_rooms := []
		while chest_rooms.size() < mini(2, others.size()):
			var pick: int = others[rng.randi() % others.size()]
			if not pick in chest_rooms:
				chest_rooms.append(pick)
		for r in dg.rooms.size():
			if r == dg.start_room:
				continue
			var count := rng.randi_range(2, 3) + n - 1 + mini(players.size() / 2, 3)
			if r == dg.exit_room:
				count += 2
			for k in count:
				var roll := rng.randf()
				var type := "slime"
				if roll > 0.82 - 0.08 * n:
					type = "ghost"
				elif roll > 0.6 - 0.08 * n:
					type = "spider"
				elif roll > 0.35:
					type = "bat"
				_spawn(type, dg.random_point(r, rng), r, scale)
			if r in chest_rooms:
				_spawn("chest", dg.center(r), r, 1.0)
	events.append({"k": "floor", "n": n})

## scale は人数による強さ。階が深いほど、パーティーのレベルが高いほど敵も強い。
func _spawn(type: String, pos: Vector2, room: int, scale: float) -> Dictionary:
	var d: Dictionary = ENEMIES[type]
	if dg.blocked(pos, d.r):
		pos = dg.center(room)
	var hp: float = d.hp
	var power := 1.0
	if type != "chest":
		var lv := _party_level() - 1.0
		hp *= scale * (1.0 + 0.35 * (floor_no - 1) if type != "boss" else 1.0) * (1.0 + 0.09 * lv)
		power = (1.0 + 0.2 * (floor_no - 1)) * (1.0 + 0.05 * lv)
	var e := {"id": next_id, "type": type, "pos": pos, "hp": hp, "maxhp": hp, "power": power, "room": room,
		"aggro": false, "cd": rng.randf_range(1.0, 2.5), "flash": 0.0, "knock": Vector2.ZERO, "t": rng.randf() * 6.0, "summon": 6.0,
		"burn": 0.0, "poison": 0.0, "freeze": 0.0, "stun": 0.0, "dot": 0.0, "dot_tick": 0.0}
	next_id += 1
	enemies.append(e)
	return e

## 次の階への扉(扉の部屋の敵を全部たおしたら開く)
func exit_open() -> bool:
	if floor_no >= Dungeon.LAST_FLOOR:
		return false
	for e in enemies:
		if e.room == dg.exit_room and e.type != "chest":
			return false
	return true

func set_input(id: int, pos: Vector2, face: Vector2, moving: bool, dash: bool, warp: int) -> void:
	if not players.has(id):
		return
	var p: Dictionary = players[id]
	if p.down or state != "play" or warp != p.warp: # 階を移る前の古い位置は使わない
		return
	if pos.is_finite() and not dg.blocked(pos, PR - 0.5):
		p.pos = pos
	if face.is_finite() and face.length() > 0.1:
		p.face = face.normalized()
	p.moving = moving
	if dash:
		p.inv = maxf(p.inv, 0.3)

## まわりに敵がいないか(売買や強化ができる)
func is_safe(p: Dictionary) -> bool:
	if state != "play":
		return true
	for e in enemies:
		if e.type != "chest" and e.pos.distance_to(p.pos) < 130.0 and (e.aggro or dg.line_clear(p.pos, e.pos)):
			return false
	return true

func command(id: int, cmd: Array) -> void:
	if not players.has(id) or cmd.is_empty():
		return
	var p: Dictionary = players[id]
	if cmd[0] is String and cmd[0] == "use":
		if cmd.size() > 1 and cmd[1] is String:
			_use_potion(p, cmd[1])
		return
	var msg := Hero.command(p.prof, cmd, is_safe(p), rng)
	_refresh(p)
	p.dirty = true
	if msg != "":
		events.append({"k": "note", "id": id, "text": msg})

func _use_potion(p: Dictionary, kind: String) -> void:
	if p.down or state != "play" or p.potion_cd > 0.0 or p.prof.potions.get(kind, 0) <= 0:
		return
	if (kind == "hp" and p.hp >= p.maxhp) or (kind == "mp" and p.mp >= p.maxmp):
		return
	p.prof.potions[kind] -= 1
	p.potion_cd = 0.8
	p.dirty = true
	match kind:
		"hp":
			_heal(p, p.maxhp * 0.5)
		"mp":
			p.mp = minf(p.maxmp, p.mp + p.maxmp * 0.6)
			events.append({"k": "mana", "p": p.pos})
		"buff":
			p.buff_atk = 30.0
			events.append({"k": "buff", "p": p.pos})

func _heal(p: Dictionary, amount: float) -> void:
	if p.down:
		return
	var before: int = p.hp
	p.hp = mini(p.maxhp, p.hp + roundi(amount))
	if p.hp > before:
		events.append({"k": "heal", "p": p.pos, "n": p.hp - before})

# ---------- 攻撃とスキル ----------

func _atk(p: Dictionary) -> float:
	return p.stats.atk * (1.3 if p.buff_atk > 0.0 else 1.0)

func attack(id: int, dir: Vector2) -> void:
	if not players.has(id) or state != "play":
		return
	var p: Dictionary = players[id]
	if p.down or p.cd > 0.0 or not dir.is_finite() or dir.length() < 0.1:
		return
	dir = dir.normalized()
	p.face = dir
	p.cd = CLASSES[p.cls].cd
	p.swing = 0.18
	# 続けて攻撃すると3発目が強くなる
	p.combo = p.combo % 3 + 1 if p.combo_time > 0.0 else 1
	p.combo_time = p.cd + 0.45
	var dmg := _atk(p) * (1.7 if p.combo == 3 else 1.0)
	match p.cls:
		"archer":
			_add_bullet(p.pos, dir * 220.0, "arrow", dmg, 1.1, {"owner": id})
			events.append({"k": "shoot", "p": p.pos, "o": id})
		"mage":
			_add_bullet(p.pos, dir * 140.0, "fire", dmg, 1.3, {"owner": id, "elem": "fire"})
			events.append({"k": "cast", "p": p.pos, "o": id})
		"priest":
			_add_bullet(p.pos, dir * 170.0, "holy", dmg, 1.0, {"owner": id, "elem": "holy"})
			events.append({"k": "cast", "p": p.pos, "o": id})
		_:
			events.append({"k": "swing", "p": p.pos, "d": dir, "big": p.combo == 3, "o": id})
			var reach := 24.0 if p.cls == "knight" else 18.0
			_cone(p, dir, reach + (6.0 if p.combo == 3 else 0.0), 0.3, dmg, 150.0, {})
			# 剣は敵の弾も打ち落とす
			for b in bullets.duplicate():
				if b.kind == "orb" and b.pos.distance_to(p.pos + dir * 14.0) < 16.0:
					bullets.erase(b)

## 通信で届いた攻撃。まとまって届いても捨てないように、次に振れるまで取っておく
func request_attack(id: int, dir: Vector2) -> void:
	if not players.has(id) or state != "play":
		return
	var p: Dictionary = players[id]
	var wants: Array = p.get("wants", [])
	if p.down:
		return
	if p.cd > 0.0 or not wants.is_empty():
		if wants.size() < 2:
			wants.append(dir)
		p.wants = wants
	else:
		attack(id, dir)

## スキル(0,1)と必殺技(2)
func skill(id: int, index: int, dir: Vector2, target: Vector2) -> void:
	if not players.has(id) or state != "play" or index < 0 or index > 2:
		return
	var p: Dictionary = players[id]
	var rule: Array = Hero.SKILL_RULES[index]
	if p.down or p.cds[index] > 0.0 or not dir.is_finite() or not target.is_finite():
		return
	if p.prof.lv < rule[0]:
		events.append({"k": "note", "id": id, "text": "レベル%dで使えるようになります" % rule[0]})
		p.cds[index] = 1.0
		return
	if p.mp < rule[1]:
		events.append({"k": "note", "id": id, "text": "MPが足りません"})
		p.cds[index] = 0.6
		return
	dir = dir.normalized() if dir.length() > 0.1 else p.face
	p.face = dir
	p.mp -= rule[1]
	p.cds[index] = rule[2]
	p.swing = 0.25
	# ねらう場所は近くて見える所まで
	var aim: Vector2 = p.pos + (target - p.pos).limit_length(130.0)
	if not dg.line_clear(p.pos, aim):
		var step_dir: Vector2 = (aim - p.pos).normalized()
		aim = p.pos
		while not dg.solid_at(aim + step_dir * 6.0):
			aim += step_dir * 6.0
	var atk: float = _atk(p) * p.stats.power
	events.append({"k": "skill", "p": p.pos, "text": CLASSES[p.cls].skills[index]})
	match p.cls + str(index):
		"knight0":
			events.append({"k": "swing", "p": p.pos, "d": dir, "big": true})
			_cone(p, dir, 34.0, 0.2, atk * 1.4, 220.0, {"stun": 1.6})
		"knight1":
			for o in _near(p.pos, 90.0):
				o.buff_atk = 12.0
				o.buff_def = 12.0
			events.append({"k": "ring", "p": p.pos, "r": 90.0, "c": "gold"})
		"knight2":
			events.append({"k": "ring", "p": p.pos, "r": 52.0, "c": "white"})
			_area(p, p.pos, 52.0, atk * 3.2, {"knock": 200.0})
		"mage0":
			events.append({"k": "ring", "p": aim, "r": 42.0, "c": "ice"})
			_area(p, aim, 42.0, atk * 1.2, {"elem": "ice", "freeze": 3.5})
		"mage1":
			_add_bullet(p.pos, dir * 360.0, "bolt", atk * 1.8, 0.6, {"owner": id, "pierce": true, "elem": "holy"})
		"mage2":
			zones.append({"owner": id, "pos": aim, "r": 62.0, "delay": 0.7, "hits": 1, "gap": 0.0, "dmg": atk * 4.0, "opt": {"elem": "fire", "burn": 4.0}})
			events.append({"k": "warn", "p": aim, "r": 62.0, "time": 0.7})
		"thief0":
			var from: Vector2 = p.pos
			p.pos = dg.move(p.pos, dir * 75.0, PR)
			p.warp += 1
			p.inv = maxf(p.inv, 0.5)
			events.append({"k": "trail", "p": from, "to": p.pos})
			for e in enemies.duplicate():
				if Geometry2D.get_closest_point_to_segment(e.pos, from, p.pos).distance_to(e.pos) < ENEMIES[e.type].r + 9.0:
					hit_enemy(e, atk * 2.0, dir * 90.0, {"owner": id})
		"thief1":
			events.append({"k": "swing", "p": p.pos, "d": dir, "big": true})
			_cone(p, dir, 30.0, 0.0, atk * 1.6, 80.0, {"poison": 6.0})
		"thief2":
			for i in 20:
				_add_bullet(p.pos, dir.rotated(TAU * i / 20) * 190.0, "knife", atk * 1.6, 0.6, {"owner": id})
		"priest0":
			for o in _near(p.pos, 80.0):
				_heal(o, o.maxhp * 0.2 + atk * 0.8)
			events.append({"k": "ring", "p": p.pos, "r": 80.0, "c": "green"})
		"priest1":
			for o in _near(p.pos, 90.0):
				o.buff_def = 15.0
			events.append({"k": "ring", "p": p.pos, "r": 90.0, "c": "gold"})
		"priest2":
			for o in players.values():
				if o.down:
					o.down = false
					o.hp = 1
					events.append({"k": "revive", "p": o.pos})
				_heal(o, o.maxhp * 0.6)
				o.inv = maxf(o.inv, 2.0)
			events.append({"k": "ring", "p": p.pos, "r": 110.0, "c": "gold"})
			_area(p, p.pos, 110.0, atk * 2.2, {"elem": "holy", "stun": 1.5})
		"archer0":
			for a in [-0.22, 0.0, 0.22]:
				_add_bullet(p.pos, dir.rotated(a) * 230.0, "arrow", atk * 1.3, 1.1, {"owner": id})
		"archer1":
			_add_bullet(p.pos, dir * 300.0, "bolt", atk * 2.4, 0.9, {"owner": id, "pierce": true})
		"archer2":
			zones.append({"owner": id, "pos": aim, "r": 55.0, "delay": 0.4, "hits": 6, "gap": 0.25, "dmg": atk * 0.9, "opt": {}})
			events.append({"k": "warn", "p": aim, "r": 55.0, "time": 1.8})

func _near(pos: Vector2, r: float) -> Array:
	return players.values().filter(func(o): return not o.down and o.pos.distance_to(pos) <= r and dg.line_clear(pos, o.pos))

func _cone(p: Dictionary, dir: Vector2, reach: float, width: float, dmg: float, knock: float, opt: Dictionary) -> void:
	for e in enemies.duplicate():
		var to: Vector2 = e.pos - p.pos
		var far: float = reach + ENEMIES[e.type].r
		if to.length() <= far and (to.length() < 10.0 or dir.dot(to.normalized()) > width) and dg.line_clear(p.pos, e.pos):
			var o := opt.duplicate()
			o.owner = p.id
			hit_enemy(e, dmg, to.normalized() * knock, o)

func _area(p: Variant, at: Vector2, r: float, dmg: float, opt: Dictionary) -> void:
	for e in enemies.duplicate():
		if e.pos.distance_to(at) < r + ENEMIES[e.type].r and dg.line_clear(at, e.pos):
			var o := opt.duplicate()
			if p != null:
				o.owner = p.id
			hit_enemy(e, dmg, (e.pos - at).normalized() * opt.get("knock", 100.0), o)

func _add_bullet(pos: Vector2, vel: Vector2, kind: String, dmg: float, life: float, extra := {}) -> void:
	var b := {"id": next_id, "pos": pos, "vel": vel, "kind": kind, "dmg": dmg, "life": life, "owner": 0, "pierce": false, "elem": "", "seen": {}}
	b.merge(extra, true)
	bullets.append(b)
	next_id += 1

## opt: owner(攻撃した人), elem(属性), stun/freeze/burn/poison(秒)
func hit_enemy(e: Dictionary, dmg: float, knock: Vector2, opt := {}) -> void:
	if not e in enemies:
		return
	var d: Dictionary = ENEMIES[e.type]
	var owner: Variant = players.get(opt.get("owner", 0))
	var crit := false
	var weak: bool = opt.get("elem", "") != "" and opt.get("elem", "") == d.weak
	if weak:
		dmg *= 1.5
	if owner != null and e.type != "chest":
		if rng.randf() * 100.0 < owner.stats.crit:
			dmg *= 1.6
			crit = true
		var fx: Dictionary = owner.stats.fx
		if fx.has("burn") and rng.randf() < 0.25:
			e.burn = maxf(e.burn, 3.0)
			e.dot = maxf(e.dot, owner.stats.atk * 0.25)
		if fx.has("poison") and rng.randf() < 0.25:
			e.poison = maxf(e.poison, 4.0)
			e.dot = maxf(e.dot, owner.stats.atk * 0.2)
		if fx.has("freeze") and rng.randf() < 0.2:
			e.freeze = maxf(e.freeze, 2.0)
		if fx.has("lifesteal") and not owner.down:
			owner.hp = mini(owner.maxhp, owner.hp + maxi(1, roundi(minf(dmg, e.hp) * 0.06)))
	for k in ["stun", "freeze", "burn", "poison"]:
		if opt.has(k):
			# 主は動きを止められにくい
			e[k] = maxf(e[k], opt[k] * (0.35 if e.type == "boss" and (k == "stun" or k == "freeze") else 1.0))
	if (opt.has("burn") or opt.has("poison")) and owner != null:
		e.dot = maxf(e.dot, owner.stats.atk * 0.3)
	e.hp -= dmg
	e.flash = 0.12
	e.aggro = true
	if e.type != "boss" and e.type != "chest":
		e.knock = knock
	events.append({"k": "hit", "p": e.pos, "n": roundi(dmg), "c": crit or weak})
	if e.hp <= 0.0:
		_kill(e, opt)

func _kill(e: Dictionary, opt: Dictionary) -> void:
	enemies.erase(e)
	events.append({"k": "die", "p": e.pos, "t": e.type})
	if e.type == "chest":
		_open_chest(e, opt)
		return
	# 経験値は全員がもらえる
	for p in players.values():
		var gain := roundi(ENEMIES[e.type].exp * (1.0 + 0.35 * (floor_no - 1)) * (1.1 if p.stats.fx.has("wisdom") else 1.0))
		_give_exp(p, gain)
	if e.type == "boss":
		for p in players.values():
			Hero.give(p.prof, Hero.make_item(rng, floor_no * 3 + p.prof.lv, p.cls, 3, 0.12))
			p.prof.gold += 200
			p.dirty = true
		state = "clear"
		events.append({"k": "clear"})
		return
	var roll := rng.randf()
	if roll < 0.12:
		_drop("heart", e.pos)
	elif roll < 0.58:
		_drop("coin", e.pos)
	if rng.randf() < 0.13:
		var finder: Variant = players.get(opt.get("owner", 0))
		var cls: String = finder.cls if finder != null else "knight"
		_drop("gear", e.pos + Vector2(rng.randf_range(-5, 5), rng.randf_range(-5, 5)),
			Hero.make_item(rng, floor_no * 2 + roundi(_party_level()) - 1, cls, 0, 0.03 * (floor_no - 1)))
	if e.room == dg.exit_room and exit_open():
		events.append({"k": "msg", "text": "扉が開いた！ 全員で扉の前に集まろう"})
		events.append({"k": "open"})

func _give_exp(p: Dictionary, n: int) -> void:
	var ups := Hero.add_exp(p.prof, n)
	p.dirty = true
	if ups > 0:
		_refresh(p)
		if not p.down:
			p.hp = p.maxhp
			p.mp = p.maxmp
		events.append({"k": "level", "p": p.pos, "id": p.id, "n": p.prof.lv, "name": p.name})

## 宝箱は全員が自分の分をもらえる
func _open_chest(e: Dictionary, opt: Dictionary) -> void:
	for p in players.values():
		var count := 2 if p.cls == "thief" else 1
		for i in count:
			var it := Hero.make_item(rng, floor_no * 2 + p.prof.lv, p.cls, 1, 0.05 * floor_no)
			var text := Hero.item_name(it) + " を手に入れた" if Hero.give(p.prof, it) else "持ち物がいっぱいで装備を拾えなかった"
			events.append({"k": "note", "id": p.id, "text": text})
		var gem: String = Hero.GEMS.keys()[rng.randi() % Hero.GEMS.size()]
		if rng.randf() < 0.5:
			p.prof.gems[gem] = p.prof.gems.get(gem, 0) + 1
			events.append({"k": "note", "id": p.id, "text": "宝石の%sを手に入れた" % Hero.GEMS[gem].name})
		var potion: String = ["hp", "mp", "buff"][rng.randi() % 3]
		p.prof.potions[potion] = mini(Hero.POTION_MAX, p.prof.potions[potion] + 1)
		p.prof.gold += 15 * floor_no
		p.dirty = true
	_drop("heart", e.pos)
	events.append({"k": "msg", "text": "宝箱が開いた！"})

func _drop(kind: String, pos: Vector2, gear: Variant = null) -> void:
	items.append({"id": next_id, "kind": kind, "pos": pos, "gear": gear})
	next_id += 1

## dmg は防御で小さくなる
func hurt(p: Dictionary, dmg: float, from: Variant = null) -> void:
	if p.down or p.inv > 0.0 or state != "play":
		return
	var defense: float = p.stats.def * (1.6 if p.buff_def > 0.0 else 1.0)
	var taken := maxi(1, roundi(dmg * 50.0 / (50.0 + defense)))
	p.hp -= taken
	p.inv = 0.9
	events.append({"k": "hurt", "p": p.pos, "id": p.id, "n": taken})
	if from != null and p.stats.fx.has("thorns"):
		hit_enemy(from, taken * 0.8, Vector2.ZERO, {})
	if p.hp <= 0:
		p.hp = 0
		p.down = true
		p.revive = 0.0
		events.append({"k": "msg", "text": p.name + " がたおれた！ 近くに立つと助けられる"})

# ---------- 毎フレーム ----------

func step(dt: float) -> void:
	if state != "play":
		return
	for p in players.values():
		p.cd = maxf(0.0, p.cd - dt)
		if p.down:
			p.erase("wants")
		elif p.cd <= 0.0 and not p.get("wants", []).is_empty():
			attack(p.id, p.wants.pop_front())
		p.inv = maxf(0.0, p.inv - dt)
		p.swing = maxf(0.0, p.swing - dt)
		p.combo_time = maxf(0.0, p.combo_time - dt)
		p.potion_cd = maxf(0.0, p.potion_cd - dt)
		p.buff_atk = maxf(0.0, p.buff_atk - dt)
		p.buff_def = maxf(0.0, p.buff_def - dt)
		for i in 3:
			p.cds[i] = maxf(0.0, p.cds[i] - dt)
		if not p.down:
			p.mp = minf(p.maxmp, p.mp + (4.5 if p.stats.fx.has("mana") else 2.5) * dt)
	_step_status(dt)
	_step_enemies(dt)
	_step_zones(dt)
	_step_bullets(dt)
	_step_items()
	_step_revive(dt)
	var alive := players.values().filter(func(p): return not p.down)
	if players.size() > 0 and alive.is_empty():
		state = "over"
		events.append({"k": "over"})
		return
	if exit_open() and not alive.is_empty() and state == "play":
		var door := dg.center(dg.exit_room)
		if alive.all(func(p): return p.pos.distance_to(door) < 34.0):
			load_floor(floor_no + 1)

## 燃焼と毒は時間で傷を与える
func _step_status(dt: float) -> void:
	for e in enemies.duplicate():
		e.stun = maxf(0.0, e.stun - dt)
		e.freeze = maxf(0.0, e.freeze - dt)
		if e.burn <= 0.0 and e.poison <= 0.0:
			e.dot = 0.0
			continue
		e.burn = maxf(0.0, e.burn - dt)
		e.poison = maxf(0.0, e.poison - dt)
		e.dot_tick += dt
		if e.dot_tick >= 0.5:
			e.dot_tick = 0.0
			hit_enemy(e, maxf(1.0, e.dot * 0.5), Vector2.ZERO, {})

func _step_zones(dt: float) -> void:
	for z in zones.duplicate():
		z.delay -= dt
		if z.delay > 0.0:
			continue
		events.append({"k": "blast", "p": z.pos})
		for i in 3:
			events.append({"k": "spark", "p": z.pos + Vector2.from_angle(rng.randf() * TAU) * rng.randf() * z.r * 0.8})
		_area(players.get(z.owner), z.pos, z.r, z.dmg, z.opt)
		z.hits -= 1
		z.delay = z.gap
		if z.hits <= 0:
			zones.erase(z)

func _step_enemies(dt: float) -> void:
	for e in enemies.duplicate():
		e.flash = maxf(0.0, e.flash - dt)
		e.t += dt
		if e.type == "chest":
			continue
		var d: Dictionary = ENEMIES[e.type]
		var target = null
		var best := INF
		for p in players.values():
			if p.down:
				continue
			var dist: float = p.pos.distance_to(e.pos)
			if dist < best:
				best = dist
				target = p
		if e.knock.length() > 4.0:
			e.pos = dg.move(e.pos, e.knock * dt, d.r)
			e.knock = e.knock.move_toward(Vector2.ZERO, 700.0 * dt)
		if target == null or e.stun > 0.0:
			continue
		if not e.aggro and best < 120.0 and dg.line_clear(e.pos, target.pos):
			e.aggro = true
		if not e.aggro:
			continue
		var slow := 0.45 if e.freeze > 0.0 else 1.0
		var dir: Vector2 = (target.pos - e.pos).normalized()
		var vel: Vector2 = dir * d.speed * slow
		if e.type == "bat":
			vel = vel.rotated(sin(e.t * 5.0) * 0.9)
		elif e.type == "slime":
			vel *= 0.4 + absf(sin(e.t * 3.5)) * 1.3
		elif e.type == "spider":
			vel *= 1.9 if fmod(e.t, 1.6) < 0.6 else 0.15
		elif e.type == "ghost" and best < 70.0 and dg.line_clear(e.pos, target.pos):
			vel = -vel * 0.5
		if best > d.r + 2.0:
			e.pos = dg.move(e.pos, vel * dt, d.r)
		e.cd -= dt * slow
		if e.type == "ghost" and e.cd <= 0.0 and best < 150.0 and dg.line_clear(e.pos, target.pos):
			e.cd = rng.randf_range(2.0, 3.0)
			_add_bullet(e.pos, dir * 95.0, "orb", d.dmg * e.power, 3.5)
		elif e.type == "boss":
			_step_boss(e, dt, dir)
		for p in players.values():
			if p.pos.distance_to(e.pos) < d.r + PR:
				hurt(p, d.dmg * e.power, e)
	# 敵どうしが重ならないようにする
	for i in enemies.size():
		var a: Dictionary = enemies[i]
		var ar: float = ENEMIES[a.type].r
		for j in range(i + 1, enemies.size()):
			var b: Dictionary = enemies[j]
			var br: float = ENEMIES[b.type].r
			var diff: Vector2 = a.pos - b.pos
			var need := ar + br
			if absf(diff.x) < need and absf(diff.y) < need and diff.length() < need:
				var push := (diff.normalized() if diff.length() > 0.01 else Vector2.RIGHT) * (need - diff.length()) * 0.5
				if a.type != "chest" and a.type != "boss":
					a.pos = dg.move(a.pos, push, ar)
				if b.type != "chest" and b.type != "boss":
					b.pos = dg.move(b.pos, -push, br)

func _step_boss(e: Dictionary, dt: float, dir: Vector2) -> void:
	var angry: bool = e.hp < e.maxhp * 0.5
	if e.cd <= 0.0:
		e.cd = 2.0 if angry else 2.8
		var n := 16 if angry else 11
		for i in n:
			_add_bullet(e.pos, dir.rotated(TAU * i / n + e.t) * 70.0, "orb", 12.0 * e.power, 3.5)
		events.append({"k": "boom", "p": e.pos})
	e.summon -= dt
	if e.summon <= 0.0:
		e.summon = 8.0
		if enemies.size() < 6 + players.size() * 2:
			for side in [-1, 1]:
				_spawn("bat", e.pos + Vector2(side * 24, 0), e.room, 1.0).aggro = true

func _explode(b: Dictionary, at: Vector2) -> void:
	events.append({"k": "blast", "p": at})
	_area(players.get(b.owner), at, 26.0, b.dmg, {"elem": b.elem, "knock": 120.0})

func _step_bullets(dt: float) -> void:
	for b in bullets.duplicate():
		b.life -= dt
		var gone: bool = b.life <= 0.0
		# 速い弾がすり抜けないように分けて進める
		var steps := maxi(1, ceili(b.vel.length() * dt / 3.0))
		var last: Vector2 = b.pos
		for s in steps:
			if gone:
				break
			last = b.pos
			b.pos += b.vel * dt / steps
			if dg.solid_at(b.pos):
				gone = true
				if b.kind == "fire":
					_explode(b, last)
			elif b.kind == "orb":
				for p in players.values():
					if not p.down and b.pos.distance_to(p.pos) < PR + 2.0:
						hurt(p, b.dmg)
						gone = true
						break
			else:
				for e in enemies.duplicate():
					if not b.seen.has(e.id) and b.pos.distance_to(e.pos) < ENEMIES[e.type].r + 2.0:
						if b.kind == "fire":
							_explode(b, b.pos)
						else:
							hit_enemy(e, b.dmg, b.vel.normalized() * 90.0, {"owner": b.owner, "elem": b.elem})
						b.seen[e.id] = true
						if not b.pierce:
							gone = true
							break
		if gone:
			bullets.erase(b)

func _step_items() -> void:
	for it in items.duplicate():
		for p in players.values():
			if p.down or p.pos.distance_to(it.pos) > 11.0:
				continue
			if it.kind == "heart":
				if p.hp >= p.maxhp:
					continue
				_heal(p, p.maxhp * 0.3)
				events.append({"k": "heart", "p": it.pos})
			elif it.kind == "gear":
				if not Hero.give(p.prof, it.gear):
					continue
				p.dirty = true
				events.append({"k": "coin", "p": it.pos})
				events.append({"k": "note", "id": p.id, "text": Hero.item_name(it.gear) + " を拾った"})
			else:
				# お金は全員がもらえる
				for o in players.values():
					o.prof.gold += roundi((3 + floor_no * 2) * (1.15 if o.stats.fx.has("greed") else 1.0))
					o.dirty = true
				events.append({"k": "coin", "p": it.pos})
			items.erase(it)
			break

func _step_revive(dt: float) -> void:
	for p in players.values():
		if not p.down:
			continue
		var helped := players.values().any(func(o): return not o.down and o.pos.distance_to(p.pos) < 22.0)
		p.revive = p.revive + dt if helped else 0.0
		if p.revive >= 2.0:
			p.down = false
			p.hp = ceili(p.maxhp * 0.4)
			p.inv = 2.0
			events.append({"k": "revive", "p": p.pos})

## 画面に出すための情報をまとめる(これを全員に送る)
func snapshot() -> Dictionary:
	var ps := []
	for p in players.values():
		ps.append([p.id, p.pos, p.face, p.hp, p.maxhp, p.down, p.swing, p.cls, p.name, p.revive / 2.0, p.inv > 0.0, p.moving, p.warp,
			int(p.mp), p.maxmp, p.prof.lv, [p.cds[0], p.cds[1], p.cds[2]], p.buff_atk > 0.0 or p.buff_def > 0.0, p.stats.spd])
	var es := []
	for e in enemies:
		var status := (1 if e.burn > 0.0 else 0) | (2 if e.poison > 0.0 else 0) | (4 if e.freeze > 0.0 else 0) | (8 if e.stun > 0.0 else 0)
		es.append([e.id, e.type, e.pos, e.hp / e.maxhp, e.flash > 0.0, status])
	var bs := []
	for b in bullets:
		bs.append([b.id, b.kind, b.pos, b.vel])
	var its := []
	for it in items:
		its.append([it.id, it.kind, it.pos, it.gear.rarity if it.gear != null else 0])
	return {"seed": seed_value, "floor": floor_no, "p": ps, "e": es, "b": bs, "i": its, "state": state, "open": exit_open()}
