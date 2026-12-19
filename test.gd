extends Node
## 自動テスト: godot --headless --path . -- --test

const Net := preload("res://net.gd")

var fails := 0
var count := 0

func check(ok: bool, what: String) -> void:
	count += 1
	if not ok:
		fails += 1
		printerr("NG: " + what)

func _ready() -> void:
	_test_dungeon()
	_test_collision()
	_test_combat()
	_test_skills()
	_test_items()
	_test_loot()
	_test_revive_and_floor()
	_test_boss()
	_test_play()
	_test_net()
	_test_lag()
	print("テスト %d 件 / 失敗 %d 件" % [count, fails])
	get_tree().quit(1 if fails > 0 else 0)

func _reach(dg: Dungeon) -> int:
	var start := Vector2i(dg.center(dg.start_room) / Dungeon.T)
	var seen := {start: true}
	var queue: Array = [start]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_back()
		for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var n: Vector2i = c + d
			if dg.is_floor(n.x, n.y) and not seen.has(n):
				seen[n] = true
				queue.append(n)
	return seen.size()

func _test_dungeon() -> void:
	var dg := Dungeon.new()
	var bad := 0
	var few := 0
	for s in range(1, 201):
		for f in [1, 2, 3]:
			dg.generate(s, f)
			var floors := dg.tiles.count(1)
			if _reach(dg) != floors:
				bad += 1
			if f < 3 and dg.rooms.size() < 5:
				few += 1
	check(bad == 0, "行けない場所があるダンジョン: %d" % bad)
	check(few == 0, "部屋が少なすぎるダンジョン: %d" % few)
	var a := Dungeon.new()
	a.generate(77, 2)
	dg.generate(77, 2)
	check(a.tiles == dg.tiles, "同じ seed なら同じ地形")

func _test_collision() -> void:
	var dg := Dungeon.new()
	dg.generate(5, 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var p := dg.center(0)
	var inside := 0
	for i in 5000:
		p = dg.move(p, Vector2.from_angle(rng.randf() * TAU) * rng.randf() * 40.0, Sim.PR)
		if dg.blocked(p, Sim.PR):
			inside += 1
	check(inside == 0, "壁にめり込んだ回数: %d" % inside)

func _arena(classes: Array) -> Sim:
	var sim := Sim.new()
	for i in classes.size():
		sim.add_player(i + 1, "p%d" % (i + 1), classes[i])
	sim.start(3)
	sim.enemies.clear()
	for p in sim.players.values():
		p.inv = 0.0
		p.stats.crit = 0.0 # テストは会心なしで
	return sim

func _run(sim: Sim, seconds: float) -> void:
	for i in int(seconds * 60):
		sim.step(1.0 / 60.0)

func _test_combat() -> void:
	for cls in Sim.CLASSES:
		var sim := _arena([cls])
		var p: Dictionary = sim.players[1]
		p.pos = sim.dg.center(0)
		var e := sim._spawn("slime", p.pos + Vector2(20, 0), 0, 1.0)
		var hp: float = e.hp
		sim.attack(1, Vector2.RIGHT)
		_run(sim, 0.3)
		check(e.hp < hp, cls + " の攻撃が当たる")
	var sim := _arena(["knight"])
	var p: Dictionary = sim.players[1]
	# 壁の向こうには当たらない
	var r: Rect2i = sim.dg.rooms[0]
	var x := r.position.x + 1
	while sim.dg.is_floor(x, r.position.y - 1):
		x += 1
	p.pos = Vector2(x + 0.5, r.position.y) * Dungeon.T + Vector2(0, 5)
	var e := sim._spawn("slime", sim.dg.center(0), 0, 1.0)
	e.pos = p.pos + Vector2(0, -20)
	sim.attack(1, Vector2.UP)
	check(e.hp == e.maxhp, "剣は壁をすり抜けない")
	sim.enemies.clear()
	sim._add_bullet(p.pos, Vector2(0, -2000), "arrow", 9.0, 1.0)
	_run(sim, 0.1)
	check(sim.bullets.is_empty(), "速い矢も壁で止まる")
	p.pos = sim.dg.center(0)
	var chest := sim._spawn("chest", sim.dg.center(0) + Vector2(40, 0), 0, 1.0)
	sim.hit_enemy(chest, 5.0, Vector2.ZERO)
	check(p.prof.bag.size() == 1 and p.prof.gold > 30, "宝箱で装備とお金が手に入る")
	sim.items.clear()
	p.hp = 30
	sim._drop("heart", p.pos)
	_run(sim, 0.1)
	check(p.hp == 30 + roundi(p.maxhp * 0.3), "回復の実で回復する")
	p.inv = 0.0
	p.hp = 100
	sim.hurt(p, 20.0)
	var once: int = p.hp
	sim.hurt(p, 20.0)
	check(once < 100 and once > 80 and p.hp == once, "防御でダメージが減り、直後は無敵")
	sim.set_input(1, Vector2(1, 1), Vector2.RIGHT, true, false, p.warp)
	check(not sim.dg.blocked(p.pos, 4.0), "壁の中への移動は受け付けない")

func _test_skills() -> void:
	for cls in Sim.CLASSES:
		for i in 3:
			var sim := _arena([cls, "knight"])
			var p: Dictionary = sim.players[1]
			var o: Dictionary = sim.players[2]
			p.prof.lv = 10
			sim._refresh(p)
			p.pos = sim.dg.center(0)
			o.pos = p.pos + Vector2(0, 12)
			p.mp = p.maxmp
			o.hp = 20
			var e := sim._spawn("slime", p.pos + Vector2(26, 0), 0, 30.0)
			sim.skill(1, i, Vector2.RIGHT, e.pos)
			var mp_after: float = p.mp
			_run(sim, 2.5)
			var name_: String = Hero.CLASSES[cls].skills[i]
			var support: bool = (cls == "priest" and i < 2) or (cls == "knight" and i == 1)
			check(mp_after < p.maxmp, name_ + " はMPを使う")
			if not support:
				check(e.hp < e.maxhp, name_ + " が当たる")
	var sim := _arena(["priest", "knight"])
	var p: Dictionary = sim.players[1]
	var o: Dictionary = sim.players[2]
	o.pos = p.pos
	o.hp = 10
	sim.skill(1, 0, Vector2.RIGHT, p.pos)
	check(o.hp > 10, "いやしで仲間が回復")
	var mp: float = p.mp
	sim.skill(1, 0, Vector2.RIGHT, p.pos)
	check(p.mp == mp, "待ち時間中は使えない")
	sim.skill(1, 2, Vector2.RIGHT, p.pos)
	check(p.mp == mp, "レベルが足りないと必殺技は使えない")
	# コンボと状態異常
	sim = _arena(["knight"])
	p = sim.players[1]
	p.pos = sim.dg.center(0)
	var e := sim._spawn("spider", p.pos + Vector2(18, 0), 0, 50.0)
	var damage := []
	for i in 3:
		var before: float = e.hp
		e.pos = p.pos + Vector2(18, 0)
		sim.attack(1, Vector2.RIGHT)
		damage.append(before - e.hp)
		p.cd = 0.0
	check(damage[2] > damage[0] * 1.5, "3発目は強い")
	e.pos = p.pos + Vector2(60, 0)
	sim.hit_enemy(e, 1.0, Vector2.ZERO, {"burn": 2.0, "owner": 1})
	var hp: float = e.hp
	p.inv = 99.0
	_run(sim, 1.2)
	check(e.hp < hp, "燃えると体力が減る")
	var a := sim._spawn("ghost", p.pos, 0, 50.0)
	hp = a.hp
	sim.hit_enemy(a, 10.0, Vector2.ZERO, {"elem": "holy"})
	check(is_equal_approx(hp - a.hp, 15.0), "弱点の属性は1.5倍")

func _test_items() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	var p := Hero.new_profile("knight")
	var base: float = Hero.stats(p).atk
	var sword := {"uid": 0, "type": "sword", "rarity": 2, "ilvl": 3, "plus": 0, "fx": "", "gem": ""}
	Hero.give(p, sword)
	Hero.command(p, ["equip", sword.uid], true, rng)
	check(Hero.stats(p).atk > base and p.bag.is_empty(), "装備すると強くなる")
	var bow := sword.duplicate()
	bow.type = "bow"
	Hero.give(p, bow)
	Hero.command(p, ["equip", bow.uid], true, rng)
	check(p.equip.weapon.type == "sword", "ほかの職業の武器は装備できない")
	var shield := sword.duplicate()
	shield.type = "shield"
	Hero.give(p, shield)
	Hero.command(p, ["equip", shield.uid], true, rng)
	var great := sword.duplicate()
	great.type = "greatsword"
	Hero.give(p, great)
	Hero.command(p, ["equip", great.uid], true, rng)
	check(not p.equip.has("shield") and p.equip.weapon.type == "greatsword", "大剣は両手持ち")
	p.gold = 1000
	var before: float = Hero.stats(p).atk
	Hero.command(p, ["enhance", p.equip.weapon.uid], true, rng)
	check(p.equip.weapon.plus == 1 and p.gold < 1000 and Hero.stats(p).atk > before, "強化で強くなる")
	p.gems["ruby"] = 1
	before = Hero.stats(p).atk
	Hero.command(p, ["gem", p.equip.weapon.uid, "ruby"], true, rng)
	check(Hero.stats(p).atk > before and p.gems.ruby == 0, "宝石を付ける")
	var gold: int = p.gold
	var count: int = p.bag.size()
	var uid: int = p.bag[0].uid
	Hero.command(p, ["sell", uid], false, rng)
	check(p.bag.size() == count, "危ない場所では売れない")
	Hero.command(p, ["sell", uid], true, rng)
	check(p.bag.size() == count - 1 and p.gold > gold, "売るとお金が増える")
	uid = p.bag[0].uid
	Hero.command(p, ["store", uid], true, rng)
	check(p.storage.size() == 1, "倉庫にしまう")
	Hero.command(p, ["take", uid], true, rng)
	check(p.storage.is_empty(), "倉庫から出す")
	gold = p.gold
	Hero.command(p, ["buy", "buff"], true, rng)
	check(p.potions.buff == 1 and p.gold == gold - 50, "薬を買う")
	Hero.command(p, ["skill", "power"], true, rng)
	check(p.skills.power == 0, "ポイントがないと上げられない")
	check(Hero.add_exp(p, 10000) > 3, "経験値でレベルが上がる")
	Hero.command(p, ["skill", "power"], true, rng)
	check(p.skills.power == 1, "スキルを上げる")
	for i in Hero.BAG_MAX + 5:
		Hero.give(p, sword.duplicate())
	check(p.bag.size() == Hero.BAG_MAX, "持ち物は上限まで")
	# 保存と、おかしなデータの直し
	var path := "user://test_hero.dat"
	Hero.save_profile(p, path)
	var q := Hero.load_profile("knight", path)
	check(q.lv == p.lv and q.gold == p.gold and q.bag.size() == p.bag.size() and Hero.stats(q).atk == Hero.stats(p).atk, "保存して読み直せる")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(path + ".bak")
	var bad := Hero.sanitize({"lv": 9999, "gold": -5, "bag": [1, {"type": "nuke"}, {"type": "sword", "rarity": 99, "plus": 99}],
		"skills": {"power": 99}, "equip": {"weapon": {"type": "bow"}}, "potions": "x"}, "knight")
	check(bad.lv == Hero.MAX_LV and bad.gold == 0 and bad.bag.size() == 1 and bad.bag[0].rarity == 5 and bad.bag[0].plus == 10, "おかしな値は範囲に直す")
	check(bad.skills.power == 5 and not bad.equip.has("weapon"), "装備できない物は外す")
	check(Hero.sanitize("こわれた", "mage").lv == 1, "こわれたデータは新品にする")

func _test_loot() -> void:
	var sim := _arena(["knight", "thief"])
	var chest := sim._spawn("chest", sim.dg.center(0), 0, 1.0)
	sim.hit_enemy(chest, 5.0, Vector2.ZERO)
	check(sim.players[1].prof.bag.size() == 1 and sim.players[2].prof.bag.size() == 2, "盗賊は宝箱から多くもらえる")
	var lv: int = sim.players[1].prof.lv
	for i in 30:
		var e := sim._spawn("ghost", sim.dg.center(1), 1, 1.0)
		sim.hit_enemy(e, 99999.0, Vector2.ZERO)
	check(sim.players[1].prof.lv > lv and sim.players[2].prof.lv > lv, "経験値は全員がもらえる")
	var p: Dictionary = sim.players[1]
	p.hp = 1
	var potions: int = p.prof.potions.hp
	sim.command(1, ["use", "hp"])
	check(p.hp > 1 and p.prof.potions.hp == potions - 1, "回復薬を使う")

func _test_revive_and_floor() -> void:
	var sim := _arena(["knight", "archer"])
	var a: Dictionary = sim.players[1]
	var b: Dictionary = sim.players[2]
	sim.hurt(b, 9999.0)
	check(b.down and sim.state == "play", "1人倒れても続く")
	a.pos = b.pos
	_run(sim, 2.2)
	check(not b.down and b.hp > 0, "仲間が近くにいると復活")
	var door := sim.dg.center(sim.dg.exit_room)
	a.pos = door
	_run(sim, 0.1)
	check(sim.floor_no == 1, "全員そろわないと次へ行けない")
	b.pos = door
	var warp: int = a.warp
	_run(sim, 0.1)
	check(sim.floor_no == 2 and a.warp == warp + 1, "全員そろうと次の階")
	var old: Vector2 = a.pos
	sim.set_input(1, door, Vector2.RIGHT, false, false, warp)
	check(a.pos == old, "前の階の古い位置は無視する")
	a.inv = 0.0
	b.inv = 0.0
	sim.hurt(a, 9999.0)
	sim.hurt(b, 9999.0)
	_run(sim, 0.1)
	check(sim.state == "over", "全員倒れたら全滅")

func _test_boss() -> void:
	var sim := _arena(["mage"])
	sim.load_floor(Dungeon.LAST_FLOOR)
	var boss = null
	for e in sim.enemies:
		if e.type == "boss":
			boss = e
	check(boss != null, "最後の階に主がいる")
	sim.hit_enemy(boss, 999999.0, Vector2.ZERO)
	check(sim.state == "clear", "主をたおすとクリア")

## 8人で適当に動き回って、壁抜けやエラーが出ないか
func _test_play() -> void:
	var sim := _arena(["knight", "archer", "mage", "thief", "priest", "mage", "thief", "archer"])
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	var bad := 0
	var usec := 0
	var biggest := 0
	for p in sim.players.values():
		p.prof.lv = 10
		sim._refresh(p)
	for f in [1, 2, 3]:
		sim.load_floor(f)
		for e in sim.enemies:
			e.aggro = true
		for i in 900:
			for p in sim.players.values():
				p.hp = p.maxhp # 長く動かすため倒れないようにする
				var dir := Vector2.from_angle(rng.randf() * TAU)
				sim.set_input(p.id, sim.dg.move(p.pos, dir * 6.0, Sim.PR), dir, true, false, p.warp)
				sim.attack(p.id, dir)
				p.mp = p.maxmp
				if rng.randf() < 0.03:
					sim.skill(p.id, rng.randi() % 3, dir, p.pos + dir * 60.0)
			var t := Time.get_ticks_usec()
			sim.step(1.0 / 60.0)
			usec = maxi(usec, Time.get_ticks_usec() - t)
			sim.events.clear()
			for e in sim.enemies:
				if sim.dg.blocked(e.pos, Sim.ENEMIES[e.type].r - 0.6):
					bad += 1
			if i % 60 == 0:
				biggest = maxi(biggest, Net.pack({"snap": sim.snapshot()}).length())
			if sim.state != "play":
				sim.state = "play"
				break
	check(bad == 0, "敵が壁にめり込んだ回数: %d" % bad)
	check(biggest < 12000, "送るデータが大きすぎる: %d" % biggest)
	print("1回の計算の最長 %.1f ms / 送るデータ最大 %d バイト" % [usec / 1000.0, biggest])

func _test_lag() -> void:
	var sim := _arena(["knight"])
	var p: Dictionary = sim.players[1]
	p.cd = 0.0
	for i in 3: # 通信でまとまって届いた3回分
		sim.request_attack(1, Vector2.RIGHT)
	var swings := 0
	for i in 90:
		sim.step(1.0 / 60.0)
		swings += sim.events.filter(func(e): return e.k == "swing").size()
		sim.events.clear()
	check(swings == 3, "まとまって届いた攻撃も順に出る: %d" % swings)
	var hist := [[1.0, Vector2(0, 0)], [2.0, Vector2(10, 0)]]
	var View := load("res://view.gd")
	check(View.sample(hist, 1.5) == Vector2(5, 0) and View.sample(hist, 0.0) == Vector2.ZERO and View.sample(hist, 9.0) == Vector2(10, 0), "届いた位置の間をつなぐ")

func _test_net() -> void:
	var n := Net.new()
	n._role = "host"
	n._members = {n.token: {}, "b": {"id": 2, "seen": 0.0}}
	check(not Net.Direct.supported() and not n.all_direct(), "PC版は中継のまま")
	n.direct.accept("b", {"type": "offer", "sdp": 1, "ice": []})
	check(n.direct.peers.is_empty(), "こわれた打ち合わせは捨てる")
	n.free()
	var h := Net.new()
	h._role = "host"
	h._members = {"a": {"id": 1, "name": "a", "cls": "knight", "ready": true, "seen": 0.0}}
	h._public = false
	check(h._start_rejoin() and h._role == "rejoin" and h._hosting and h._members.size() == 1, "部屋を作った側は参加者を残してつなぎ直す")
	h._resume_room()
	check(h._role == "host" and h._rejoin == 0, "つなぎ直すと同じ部屋に戻る")
	h._role = "list"
	check(not h._start_rejoin(), "部屋の外ではつなぎ直さない")
	h.free()
	var c := Net.room_code()
	check(c.length() == 6 and Net._valid_code(c), "招待コードは6文字")
	check(Net.hash_password(c, "") == "" and Net.hash_password(c, "a") != Net.hash_password(c, "b"), "パスワードは区別される")
	var data := {"snap": {"p": [[1, Vector2(3, 4), "たろう"]]}}
	check(Net.unpack(Net.pack(data)) == data, "圧縮して元に戻る")
	check(Net.unpack("!!!!!!!!!!!!") == null and Net.unpack(12) == null, "こわれたデータは捨てる")
	var body := PackedByteArray()
	body.resize(20000)
	var a := Net.frame(0x30, body)
	var two := a + Net.frame(0xD0, PackedByteArray())
	var r := Net.parse(two.slice(0, 100))
	check(r.packets.is_empty() and r.rest.size() == 100, "途中までのデータは待つ")
	r = Net.parse(two)
	check(r.packets.size() == 2 and r.packets[0][1].size() == 20000 and r.rest.is_empty(), "続けて届いても分けられる")
	check(Net._clean("  a\nb  ", 8, "x") == "ab" and Net._clean(5, 8, "x") == "x", "名前の掃除")
